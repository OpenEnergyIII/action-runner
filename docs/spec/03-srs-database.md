# SRS — Database & Persistence Design (`acr`)

> **Document ID:** `ACR-SRS-DB-001`  
> **Version:** `1.0-draft`  
> **Parent Reference:** [System Architecture](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/02-srs-architecture.md)

---

## 1. Persistence Architecture Overview

`acr` separates persistence into **four isolated storage domains** tailored to each subsystem's consistency, latency, and durability requirements:

| Storage Domain | Location | Engine (v0.1–v1.0) | Scale-Out Path (v1.5+) | Purpose |
| :--- | :--- | :--- | :--- | :--- |
| **1. Hub Control-Plane Store** | `acr hub` (`acr-store`) | **SQLite 3 (WAL mode, `synchronous=FULL`)** | PostgreSQL 16+ (or Raft-replicated embedded SQLite) | Durable event log, FSM snapshots, Spoke registry, PKI metadata, encrypted Forge configs, audit logs. |
| **2. Spoke Crash Ledger** | `acr spoke` | **Embedded `redb` or atomic JSON/SQLite WAL** | N/A (strictly node-local) | Crash-safe tracking of live VMM PIDs, TAP/vsock devices, CoW mount paths, and active lease generations for startup orphan sweeping. |
| **3. L1 Remote Cache Index & Blobs** | `acr spoke` / `acr cache` | **Content-Addressable File Store (`zstd` chunks) + `redb` / SQLite index** | N/A (local NVMe tier) | Sub-millisecond CAS digest lookup, Actions cache key-to-digest mappings, W-TinyLFU/LRU eviction accounting. |
| **4. L2 Shared Remote Cache** | Shared LAN Object Store | **S3-Compatible API (MinIO / Ceph / RustFS)** | Multi-region S3 / Tiered Object Store | Durable, AES-256-GCM encrypted cross-spoke build artifact sharing and namespace isolation. |

---

## 2. Hub Control-Plane Database Design (`acr-store`)

### 2.1. Consistency Model: Event-Sourced FSM + Materialized Operational Tables
Because `acr-fsm` is a deterministic Sans-I/O state machine, the Hub uses a hybrid **Write-Ahead Event Log + Materialized State** design inside a single ACID SQLite database:
- Every state transition is persisted in a **single SQLite transaction** that:
  1. Appends the serialized `SchedulerEvent` + monotonic `seq_no` to `fsm_events`.
  2. Updates materialized query tables (`jobs`, `leases`, `spokes`) for fast `acr ctl` queries and reporting.
  3. Periodically (e.g., every 1,000 events or 60s) writes a full canonical `ClusterState` checkpoint to `fsm_snapshots` and compacts old WAL frames.
- **SQLite Pragmas (Mandatory at Startup):**
  ```sql
  PRAGMA journal_mode = WAL;
  PRAGMA synchronous = FULL;
  PRAGMA foreign_keys = ON;
  PRAGMA busy_timeout = 5000;
  PRAGMA temp_store = MEMORY;
  PRAGMA wal_autocheckpoint = 1000;
  ```

### 2.2. Entity-Relationship Diagram (Hub Database)

```mermaid
erDiagram
    FORGES ||--o{ JOBS : ingests
    SPOKES ||--o{ LEASES : hosts
    JOBS ||--o| LEASES : assigned_to
    PKI_CERTIFICATES ||--o| SPOKES : authenticates
    FSM_SNAPSHOTS ||--o{ FSM_EVENTS : base_for

    FORGES {
        text forge_id PK
        text forge_type
        text base_url
        blob encrypted_credentials
        blob credentials_nonce
        text status
        integer created_at_ms
        integer updated_at_ms
    }

    SPOKES {
        text spoke_id PK
        text host_os
        text arch
        text labels_json
        integer total_cpu_milli
        integer total_mem_mb
        integer total_disk_mb
        integer free_cpu_milli
        integer free_mem_mb
        integer free_disk_mb
        integer max_darwin_vms
        integer supports_strict_vm
        blob pqc_mldsa65_pubkey
        blob pqc_pubkey_fp
        integer online
        integer draining
        text pressure_state
        integer last_heartbeat_ms
        integer registered_at_ms
    }

    JOBS {
        text job_id PK
        text forge_id FK
        text external_run_id
        text repo_full_name
        text required_os
        text required_labels_json
        integer req_cpu_milli
        integer req_mem_mb
        integer req_disk_mb
        integer is_untrusted_fork
        text base_branch
        text head_scope
        text status
        integer retry_count
        integer queued_at_ms
        integer started_at_ms
        integer finished_at_ms
        text outcome
    }

    LEASES {
        text job_id PK
        text spoke_id FK
        integer generation
        text guest_os
        text phase
        integer alloc_cpu_milli
        integer alloc_mem_mb
        integer alloc_disk_mb
        integer strict_vm_isolation
        text cache_policy_json
        integer leased_at_ms
        integer acked_at_ms
        integer reclaim_started_at_ms
        integer expires_at_ms
    }

    FSM_EVENTS {
        integer seq_no PK
        integer logical_tick
        text event_type
        blob payload_cbor
        blob state_hash_blake3
        integer recorded_at_ms
    }

    FSM_SNAPSHOTS {
        integer snapshot_seq_no PK
        blob state_cbor
        blob state_hash_blake3
        integer created_at_ms
    }

    PKI_CERTIFICATES {
        text serial_hex PK
        text subject_id
        text role
        text sig_algorithm
        blob pubkey_fp
        integer issued_at_ms
        integer expires_at_ms
        integer revoked_at_ms
        text revocation_reason
    }

    AUDIT_LOGS {
        integer audit_id PK
        integer occurred_at_ms
        text actor
        text action
        text resource_type
        text resource_id
        text details_json
        blob prev_hash_blake3
        blob entry_hash_blake3
    }
```

### 2.3. Hub SQL DDL Schema

```sql
-- 1. Configured Forge Integrations (Secrets encrypted with AES-256-GCM)
CREATE TABLE forges (
    forge_id              TEXT PRIMARY KEY,
    forge_type            TEXT NOT NULL CHECK (forge_type IN ('github_scale_set', 'github_webhook', 'forgejo', 'gitea', 'gitlab')),
    base_url              TEXT NOT NULL,
    config_json           TEXT NOT NULL,
    encrypted_credentials BLOB NOT NULL,   -- AES-256-GCM ciphertext (PAT / GitHub App PEM / Webhook Secret)
    credentials_nonce     BLOB NOT NULL,   -- 96-bit random nonce
    key_version           INTEGER NOT NULL DEFAULT 1,
    enabled               INTEGER NOT NULL DEFAULT 1,
    created_at_ms         INTEGER NOT NULL,
    updated_at_ms         INTEGER NOT NULL
);

-- 2. Enrolled Spokes Registry & Live Resource Accounting
CREATE TABLE spokes (
    spoke_id              TEXT PRIMARY KEY,
    host_os               TEXT NOT NULL CHECK (host_os IN ('linux', 'darwin')),
    arch                  TEXT NOT NULL CHECK (arch IN ('x86_64', 'aarch64')),
    driver_capabilities   TEXT NOT NULL,   -- JSON array: ["cloud_hypervisor", "darwin_vz", "linux_vz"]
    supports_strict_vm    INTEGER NOT NULL DEFAULT 1,
    labels_json           TEXT NOT NULL,   -- Canonical sorted JSON array
    total_cpu_milli       INTEGER NOT NULL CHECK (total_cpu_milli >= 0),
    total_mem_mb          INTEGER NOT NULL CHECK (total_mem_mb >= 0),
    total_disk_mb         INTEGER NOT NULL CHECK (total_disk_mb >= 0),
    free_cpu_milli        INTEGER NOT NULL CHECK (free_cpu_milli >= 0 AND free_cpu_milli <= total_cpu_milli),
    free_mem_mb           INTEGER NOT NULL CHECK (free_mem_mb >= 0 AND free_mem_mb <= total_mem_mb),
    free_disk_mb          INTEGER NOT NULL CHECK (free_disk_mb >= 0 AND free_disk_mb <= total_disk_mb),
    max_darwin_vms        INTEGER NOT NULL CHECK (max_darwin_vms BETWEEN 0 AND 2),
    pqc_mldsa65_pubkey    BLOB NOT NULL,
    pqc_pubkey_fp         BLOB NOT NULL UNIQUE CHECK (length(pqc_pubkey_fp) = 32),
    online                INTEGER NOT NULL DEFAULT 0,
    draining              INTEGER NOT NULL DEFAULT 0,
    pressure_state        TEXT NOT NULL DEFAULT 'normal' CHECK (pressure_state IN ('normal', 'elevated', 'critical')),
    last_heartbeat_ms     INTEGER,
    registered_at_ms      INTEGER NOT NULL
);

-- 3. CI/CD Jobs Lifecycle Table
CREATE TABLE jobs (
    job_id                TEXT PRIMARY KEY,
    forge_id              TEXT NOT NULL REFERENCES forges(forge_id),
    external_job_id       TEXT NOT NULL,
    repo_full_name        TEXT NOT NULL,
    required_os           TEXT NOT NULL CHECK (required_os IN ('linux', 'darwin')),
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
    outcome               TEXT,
    UNIQUE (forge_id, external_job_id)
);

CREATE INDEX idx_jobs_status_queued ON jobs(status, queued_at_ms) WHERE status IN ('queued', 'leased', 'running');
CREATE INDEX idx_jobs_repo_finished ON jobs(repo_full_name, finished_at_ms);

-- 4. Active Leases (Primary Key on job_id enforces AtMostOneLeasePerJob at DB layer too!)
CREATE TABLE leases (
    job_id                TEXT PRIMARY KEY REFERENCES jobs(job_id),
    spoke_id              TEXT NOT NULL REFERENCES spokes(spoke_id),
    generation            INTEGER NOT NULL UNIQUE,
    guest_os              TEXT NOT NULL CHECK (guest_os IN ('linux', 'darwin')),
    phase                 TEXT NOT NULL CHECK (phase IN ('minting', 'pending_ack', 'active', 'reclaiming')),
    alloc_cpu_milli       INTEGER NOT NULL CHECK (alloc_cpu_milli > 0),
    alloc_mem_mb          INTEGER NOT NULL CHECK (alloc_mem_mb > 0),
    alloc_disk_mb         INTEGER NOT NULL CHECK (alloc_disk_mb >= 0),
    strict_vm_isolation   INTEGER NOT NULL DEFAULT 1,
    cache_policy_json     TEXT NOT NULL,
    leased_at_ms          INTEGER NOT NULL,
    acked_at_ms           INTEGER,
    reclaim_started_at_ms INTEGER,
    expires_at_ms         INTEGER NOT NULL
);

CREATE INDEX idx_leases_spoke_phase ON leases(spoke_id, phase);

-- 5. Deterministic FSM Event WAL (Source of Truth for Crash Recovery & Conformance Audit)
CREATE TABLE fsm_events (
    seq_no                INTEGER PRIMARY KEY AUTOINCREMENT,
    logical_tick          INTEGER NOT NULL,
    event_type            TEXT NOT NULL,
    payload_cbor          BLOB NOT NULL,
    state_hash_blake3     BLOB NOT NULL CHECK (length(state_hash_blake3) = 32),
    recorded_at_ms        INTEGER NOT NULL
);

-- 6. Periodic Full State Snapshots
CREATE TABLE fsm_snapshots (
    snapshot_seq_no       INTEGER PRIMARY KEY,
    schema_version        INTEGER NOT NULL DEFAULT 1,
    state_cbor            BLOB NOT NULL,
    state_hash_blake3     BLOB NOT NULL CHECK (length(state_hash_blake3) = 32),
    created_at_ms         INTEGER NOT NULL
);

-- 7. Internal PQC PKI Certificate & Key Registry
CREATE TABLE pki_certificates (
    serial_hex            TEXT PRIMARY KEY,
    subject_id            TEXT NOT NULL,
    role                  TEXT NOT NULL CHECK (role IN ('root_ca', 'hub', 'spoke', 'cache', 'admin_ctl')),
    sig_algorithm         TEXT NOT NULL,   -- e.g., 'ml-dsa-65', 'ml-dsa-87', 'hybrid-ecdsa-mldsa65'
    pubkey_fp             BLOB NOT NULL CHECK (length(pubkey_fp) = 32),
    cert_der              BLOB NOT NULL,
    issued_at_ms          INTEGER NOT NULL,
    expires_at_ms         INTEGER NOT NULL,
    revoked_at_ms         INTEGER,
    revocation_reason     TEXT
);

CREATE INDEX idx_pki_subject_active ON pki_certificates(subject_id, revoked_at_ms);

-- 8. Tamper-Evident Security & Operations Audit Log (Hash-Chained BLAKE3)
CREATE TABLE audit_logs (
    audit_id              INTEGER PRIMARY KEY AUTOINCREMENT,
    occurred_at_ms        INTEGER NOT NULL,
    actor                 TEXT NOT NULL,
    action                TEXT NOT NULL,
    resource_type         TEXT NOT NULL,
    resource_id           TEXT NOT NULL,
    details_json          TEXT NOT NULL,
    prev_hash_blake3      BLOB NOT NULL CHECK (length(prev_hash_blake3) = 32),
    entry_hash_blake3     BLOB NOT NULL CHECK (length(entry_hash_blake3) = 32)
);
```

### 2.4. Hub Crash Recovery & Retention Policy
- **Boot Recovery Protocol:**
  1. Load latest row from `fsm_snapshots`.
  2. Replay all `fsm_events` where `seq_no > snapshot_seq_no` through `ClusterState::step()`, verifying `state_hash_blake3` at every step and running `check_invariants()`.
  3. Mark all loaded spokes as `online = false` and transition all loaded leases to `LeasePhase::Reclaiming` (identical to `SpokeDisconnect`) until each Spoke reconnects and reconciles — guaranteeing **zero split-brain after Hub restart**.
- **Compaction & Retention:**
  - `fsm_events` older than `latest_snapshot_seq_no - 10_000` are pruned (optional export to conformance archive first).
  - Completed `jobs` rows retained for 90 days by default (configurable via `retention_days`).
  - `audit_logs` retained for 365 days and exportable to SIEM via OpenTelemetry logs.

---

## 3. Spoke Local Crash Ledger Design

To guarantee `SandboxDriver::sweep_orphans_on_startup()` eliminates every zombie microVM, APFS clone, OverlayFS mount, and TAP network interface after a power loss or `SIGKILL`, each Spoke maintains a tiny, crash-safe embedded store (`/var/lib/acr/spoke-ledger.redb` or SQLite WAL):

| Field | Type | Description |
| :--- | :--- | :--- |
| `job_id` | `String` (PK) | Active job identifier |
| `generation` | `u64` | Hub-assigned monotonic lease generation |
| `driver_name` | `String` | `cloud_hypervisor`, `firecracker`, `darwin_vz`, `incus`, `kube` |
| `driver_instance_id` | `String` | VMM PID / VM UUID / Incus instance name / K8s Pod UID |
| `vmm_socket_path` | `Option<PathBuf>` | Unix control socket path for VMM teardown |
| `ephemeral_disk_path` | `PathBuf` | APFS cloned `.raw` path or OverlayFS upper/work directory |
| `net_interface_id` | `Option<String>` | Linux TAP device / netns name / vsock CID |
| `created_at_ms` | `i64` | Creation timestamp |
| `deadline_monotonic_s` | `u64` | Hard job timeout safety limit |

- **Write-Before-Boot Guarantee:** Record is flushed (`fsync`) to the Spoke ledger *before* launching the VMM/clone, and deleted *only after* `destroy_fenced()` confirms process termination and disk/network cleanup.

---

## 4. Remote Cache Storage Design (`acr-cache`)

### 4.1. L1 Local NVMe Layout (`l1_nvme_dir`)
```text
/var/lib/acr/cas-l1/
├── index.redb                     # Transactional KV index (metadata, ActionCache, Actions Cache keys, W-TinyLFU)
├── blobs/
│   └── <alg>/                     # e.g., "blake3" or "sha256"
│       └── <ab>/<cd>/<digest>.zst # Two-level sharded zstd-compressed content-addressed chunks
└── tmp/                           # Atomic staging directory for in-flight uploads (rename on digest match)
```

### 4.2. L1 Metadata Tables (`index.redb`)

| Table Name | Key | Value | Purpose |
| :--- | :--- | :--- | :--- |
| `cas_blobs` | `(namespace, hash_alg, digest_bytes[32])` | `{ size_raw, size_zstd, created_at, last_access_at, access_freq, l2_synced: bool }` | Fast `FindMissingBlobs`, W-TinyLFU eviction scoring, L2 write-behind queue tracking. |
| `action_cache` | `(namespace, action_digest[32])` | `ActionResult` protobuf bytes + `created_at` | Bazel REAPI v2 `ActionCache` mappings, strictly partitioned by trust namespace. |
| `actions_cache_keys` | `(namespace, repo_scope, cache_key, version_hash)` | `{ manifest_digest[32], total_size, chunk_digests[], compression, created_at, expires_at }` | Transparent GitHub/Forgejo `actions/cache@v4` key/prefix lookup (`restore-keys` prefix scan supported natively via B-tree range scan!). |
| `l2_sync_queue` | `(enqueued_at_ms, namespace, digest_bytes[32])` | `{ retry_count, next_retry_ms }` | Durable async write-behind queue for uploading L1 blobs to L2 S3. |

### 4.3. L2 S3-Compatible Encrypted Storage Layout (`l2_s3_bucket`)
```text
s3://<bucket>/
├── cas/v1/<namespace_hash>/<hash_alg>/<ab>/<cd>/<digest>.enc
├── ac/v1/<namespace_hash>/<action_digest>.enc
└── actions/v1/<namespace_hash>/<key_hash>/<version_hash>.manifest.enc
```
- **Encryption Envelope (Per Object):**
  - Header (`48 bytes`): Magic (`ACRC1`), Key ID (`u32`), HKDF Salt (`16 bytes`), AEAD Nonce (`12 bytes`), Compression Flag (`u8`), Reserved.
  - Ciphertext: **AES-256-GCM** encrypted payload with AAD = `(namespace || hash_alg || digest_bytes || object_type)` — preventing an attacker with S3 storage access from transplanting a blob from an untrusted PR namespace into the `main` namespace!
- **Cross-Namespace Deduplication Decision:** Blobs are explicitly keyed/bound with namespace AAD at the logical lookup layer to prevent cross-tenant oracle probing and cache poisoning. (See [Open Questions](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/09-open-questions.md) regarding optional org-wide convergent dedup vs strict per-namespace isolation.)
