# SRS — Database & Persistence Design (`acr`)

> **Document ID:** `ACR-SRS-DB-002`  
> **Version:** `2.0`  
> **Parent Reference:** [02-srs-architecture.md](./02-srs-architecture.md)

---

## 1. Persistence Domains (Zero External DB Required for v0.1–v1.0)

| Domain | Location | Engine (`v0.1–v1.0`) | Scale-Out (`v1.5+`) | Purpose |
| :--- | :--- | :--- | :--- | :--- |
| **1. Hub Control-Plane Store** | `acr hub` (`acr_store`) | **Blood `pkg/bsqlite` + `pkg/sql.sqlite` (SQLite 3 WAL, `synchronous=FULL`)** | `pkg/sql.pg` (PostgreSQL 16+) | Event-sourced FSM WAL, periodic snapshots, Spoke registry, Jobs, Leases, PKI registry, hash-chained audit logs. |
| **2. Spoke Crash Ledger** | `acr spoke` | **Local SQLite WAL (`bsqlite`)** | Node-local only | Crash-safe registry of live VMM PIDs, socket paths, CoW disk paths, and netns/TAP handles for `sweep_orphans()`. |
| **3. L1 Local Cache** | `acr spoke` / `acr cache` (`v0.5`) | **NVMe `zstd` CAS chunks (`std.compress.zstd`) + SQLite/KV index** | Node-local only | Sub-millisecond Bazel REAPI v2 & `ACTIONS_CACHE_URL` cache lookups. |
| **4. L2 Shared Cache** | LAN Object Store (`v0.5`) | **S3-compatible (`pkg/s3`, MinIO / Ceph / RustFS)** | Multi-region S3 | AES-256-GCM encrypted cross-spoke build artifact sharing. |

---

## 2. Hub Database Schema (`packages/acr_store`)

### 2.1. Mandatory SQLite Startup Pragmas
```sql
PRAGMA journal_mode = WAL;
PRAGMA synchronous = FULL;
PRAGMA foreign_keys = ON;
PRAGMA busy_timeout = 5000;
```

### 2.2. Core Tables
```sql
CREATE TABLE IF NOT EXISTS spokes (
    spoke_id              TEXT PRIMARY KEY,
    host_os               TEXT NOT NULL CHECK (host_os IN ('linux', 'darwin')),
    arch                  TEXT NOT NULL CHECK (arch IN ('x86_64', 'aarch64')),
    driver_id             TEXT NOT NULL,
    supports_strict_vm    INTEGER NOT NULL DEFAULT 1,
    labels_json           TEXT NOT NULL,
    total_cpu_milli       INTEGER NOT NULL CHECK (total_cpu_milli >= 0),
    total_mem_mb          INTEGER NOT NULL CHECK (total_mem_mb >= 0),
    total_disk_mb         INTEGER NOT NULL CHECK (total_disk_mb >= 0),
    free_cpu_milli        INTEGER NOT NULL CHECK (free_cpu_milli >= 0 AND free_cpu_milli <= total_cpu_milli),
    free_mem_mb           INTEGER NOT NULL CHECK (free_mem_mb >= 0 AND free_mem_mb <= total_mem_mb),
    free_disk_mb          INTEGER NOT NULL CHECK (free_disk_mb >= 0 AND free_disk_mb <= total_disk_mb),
    max_darwin_vms        INTEGER NOT NULL CHECK (max_darwin_vms BETWEEN 0 AND 2),
    pubkey_fp_hex         TEXT NOT NULL UNIQUE,
    online                INTEGER NOT NULL DEFAULT 0,
    draining              INTEGER NOT NULL DEFAULT 0,
    fenced                INTEGER NOT NULL DEFAULT 0,
    last_heartbeat_ms     INTEGER NOT NULL DEFAULT 0,
    registered_at_ms      INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS jobs (
    job_id                TEXT PRIMARY KEY,
    forge_id              TEXT NOT NULL,
    external_job_id       TEXT NOT NULL,
    repo_full_name        TEXT NOT NULL,
    required_os           TEXT NOT NULL CHECK (required_os IN ('linux', 'darwin')),
    required_arch         TEXT NOT NULL CHECK (required_arch IN ('x86_64', 'aarch64', 'any')),
    required_labels_json  TEXT NOT NULL,
    req_cpu_milli         INTEGER NOT NULL CHECK (req_cpu_milli > 0),
    req_mem_mb            INTEGER NOT NULL CHECK (req_mem_mb > 0),
    req_disk_mb           INTEGER NOT NULL CHECK (req_disk_mb >= 0),
    is_untrusted_fork     INTEGER NOT NULL DEFAULT 0,
    base_branch           TEXT NOT NULL,
    head_scope            TEXT NOT NULL,
    status                TEXT NOT NULL CHECK (status IN ('queued', 'leased', 'running', 'done', 'cancelled', 'failed')),
    retry_count           INTEGER NOT NULL DEFAULT 0,
    queued_at_ms          INTEGER NOT NULL,
    started_at_ms         INTEGER,
    finished_at_ms        INTEGER,
    UNIQUE (forge_id, external_job_id)
);

CREATE TABLE IF NOT EXISTS leases (
    job_id                TEXT PRIMARY KEY REFERENCES jobs(job_id),
    spoke_id              TEXT NOT NULL REFERENCES spokes(spoke_id),
    generation            INTEGER NOT NULL UNIQUE,
    guest_os              TEXT NOT NULL CHECK (guest_os IN ('linux', 'darwin')),
    phase                 TEXT NOT NULL CHECK (phase IN ('minting', 'pending_ack', 'active', 'reclaiming')),
    alloc_cpu_milli       INTEGER NOT NULL CHECK (alloc_cpu_milli > 0),
    alloc_mem_mb          INTEGER NOT NULL CHECK (alloc_mem_mb > 0),
    alloc_disk_mb         INTEGER NOT NULL CHECK (alloc_disk_mb >= 0),
    strict_vm_isolation   INTEGER NOT NULL DEFAULT 1,
    cache_read_ns_json    TEXT NOT NULL,
    cache_write_ns        TEXT NOT NULL,
    leased_at_ms          INTEGER NOT NULL,
    expires_at_ms         INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS fsm_events (
    seq_no                INTEGER PRIMARY KEY AUTOINCREMENT,
    logical_tick          INTEGER NOT NULL,
    event_kind            TEXT NOT NULL,
    payload_json          TEXT NOT NULL,
    recorded_at_ms        INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS fsm_snapshots (
    snapshot_seq_no       INTEGER PRIMARY KEY,
    schema_version        INTEGER NOT NULL DEFAULT 2,
    state_json            TEXT NOT NULL,
    created_at_ms         INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS audit_logs (
    audit_id              INTEGER PRIMARY KEY AUTOINCREMENT,
    occurred_at_ms        INTEGER NOT NULL,
    actor                 TEXT NOT NULL,
    action                TEXT NOT NULL,
    resource_id           TEXT NOT NULL,
    details_json          TEXT NOT NULL
);
```

---

## 3. Crash Recovery Protocol

1. **Hub Startup:**
   - Loads latest `fsm_snapshots` row and replays `fsm_events` where `seq_no > snapshot_seq_no` through `ClusterState.step_one()`.
   - Verifies `ClusterState.check_invariants()` on startup (fails closed if state is corrupt).
   - Marks all recovered Spokes `online = false` and transitions all recovered leases to `Reclaiming` so reconnecting Spokes reconcile cleanly with zero split-brain.
2. **Spoke Startup (Write-Before-Boot Ledger):**
   - Before invoking `SandboxDriver.create_and_start()`, Spoke writes `(job_id, generation, driver_id, instance_id, disk_path, net_id)` durably to its local ledger.
   - On startup, Spoke runs `sweep_orphans()` to terminate and delete every stale sandbox handle recorded before an unexpected reboot or `SIGKILL`.
