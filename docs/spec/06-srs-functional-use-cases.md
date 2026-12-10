# SRS — Functional Requirements, Use Cases & CLI Specification (`acr`)

> **Document ID:** `ACR-SRS-FUNC-001`  
> **Version:** `1.0-draft`  
> **Parent Reference:** [PRD](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/01-prd.md), [System Architecture](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/02-srs-architecture.md)

---

## 1. Functional Requirements Catalog

### 1.1. Hub Control Plane & Persistence (`FR-HUB`)
| ID | Priority | Requirement |
| :--- | :--- | :--- |
| `FR-HUB-01` | P0 | The Hub shall execute a single-writer `HubReactor` event loop owning `ClusterState` with zero lock contention across scheduling transitions. |
| `FR-HUB-02` | P0 | The Hub shall durably commit every accepted `SchedulerEvent` to the SQLite WAL (`acr-store`) *prior* to emitting external side-effects (`DispatchSignedPqcLease`, `SendTeardownCommand`). |
| `FR-HUB-03` | P0 | Upon restart after a crash or upgrade, the Hub shall reload the latest snapshot + replay subsequent WAL events, verify `state_hash_blake3` and `check_invariants()`, and transition all previously active leases to `Reclaiming` until reconciled by reconnecting Spokes. |
| `FR-HUB-04` | P0 | The Hub shall accept outbound PQC mTLS bi-directional streams from enrolled Spokes over gRPC/HTTP2 and optionally QUIC (`quinn`). |
| `FR-HUB-05` | P1 | The Hub shall support hot-reloading non-structural TOML configuration (e.g., Forge label mappings, logging levels, drain policies, cache TTLs) via `SIGHUP` or `acr ctl config reload` without dropping active Spoke streams. |
| `FR-HUB-06` | P0 | The Hub shall expose an authenticated local Unix socket / PQC mTLS Admin API for `acr ctl` inspection and lifecycle commands. |

### 1.2. Deterministic Scheduler & Resource Accounting (`FR-SCH`)
| ID | Priority | Requirement |
| :--- | :--- | :--- |
| `FR-SCH-01` | P0 | The scheduler (`acr-fsm`) shall perform atomic best-fit bin-packing selecting an eligible online, non-draining, non-pressure-paused Spoke with the minimum post-allocation free RAM (tie-breaking by preferring non-Darwin hosts for Linux jobs, then lexicographical `SpokeId`). |
| `FR-SCH-02` | P0 | The scheduler shall strictly conserve CPU (`cpu_millicores`), RAM (`memory_mb`), and Disk (`disk_mb`) budgets across all lease transitions (`BudgetConservation`). |
| `FR-SCH-03` | P0 | The scheduler shall enforce OS compatibility: Darwin jobs run ONLY on Darwin hosts; Linux jobs may run on Linux hosts OR surplus capacity of Darwin hosts (`VZLinuxBootLoader`). |
| `FR-SCH-04` | P0 | The scheduler shall enforce exact subset matching between `job.required_labels` and `spoke.labels`. |
| `FR-SCH-05` | P0 | The scheduler shall hard-cap concurrent `OsFamily::Darwin` leases (including `Minting`, `PendingAck`, `Active`, `Reclaiming`, and pre-warmed Darwin slots) to `<= 2` per Darwin host (`AppleDarwinSlaLimit`) and `0` on non-Darwin hosts. |
| `FR-SCH-06` | P0 | The scheduler shall guarantee at most one lease exists per `JobId` across the entire cluster at any instant (`AtMostOneLeasePerJob`) and assign strictly monotonic `generation` numbers to each lease. |
| `FR-SCH-07` | P0 | When a Job is cancelled (`Queued`, `Leased`, or `Running`), the scheduler shall transition it to `Cancelled`, move any associated lease to `Reclaiming`, emit `SendTeardownCommand`, and release Spoke resources ONLY upon confirmed teardown (`SpokeConfirmLeaseReclaimed`) or validated fencing expiry. |
| `FR-SCH-08` | P0 | When a Spoke disconnects, the scheduler shall mark `spoke.online = false` and move all leases on that Spoke to `Reclaiming` WITHOUT releasing resources or re-queuing jobs until confirmed teardown upon reconnect OR `T_hub_force_reclaim` expiry after Spoke self-fencing. |
| `FR-SCH-09` | P0 | If a Spoke is re-registered (e.g., capacity updated or reconnected), the scheduler shall preserve active lease allocations (`free = new_total - sum(active_leases)`) and reject updates where `new_total < sum(active_leases)`. |
| `FR-SCH-10` | P0 | If Forge JIT credential minting fails (`ForgeJitMintFailed`) or a Spoke reports pre-start boot failure (`LeaseBootFailed`), the scheduler shall release reserved resources cleanly and return the job to `Queued` up to `max_retries` (with backoff), or mark it `Failed` if exhausted. |
| `FR-SCH-11` | P0 | For jobs flagged `is_untrusted_fork == true`, the scheduler shall ONLY schedule onto Spokes advertising `supports_strict_vm_isolation == true` and emit `isolate_microvm_strict = true` + isolated cache policies. |
| `FR-SCH-12` | P1 | When `acr-fsm` manages Warm Pool slots, pre-warmed slots shall deduct from available Spoke budgets and Darwin VM limits identically to active leases until reclaimed or claimed by an incoming job. |

### 1.3. Multi-Forge Integration (`FR-FRG`)
| ID | Priority | Requirement |
| :--- | :--- | :--- |
| `FR-FRG-01` | P0 | `GitHubScaleSetAdapter` shall connect outbound to GitHub / GHES Runner Scale Sets API, long-poll job events, map labels/OS/resource profiles, detect fork PRs, and mint single-use JIT configs via `generate-jitconfig`. |
| `FR-FRG-02` | P0 | `ForgejoAdapter` / `GiteaAdapter` shall integrate natively with Forgejo/Gitea runner APIs, ingest queued workflow jobs, and issue short-lived ephemeral registration tokens (`--ephemeral`). |
| `FR-FRG-03` | P0 | A single Hub and shared pool of Spokes shall simultaneously serve jobs from multiple distinct Forge instances (e.g., public GitHub org + private internal Forgejo server). |
| `FR-FRG-04` | P1 | `GitHubWebhookAdapter` shall optionally accept HTTPS webhooks (`workflow_job`), validate `X-Hub-Signature-256`, deduplicate deliveries by `(forge_id, external_job_id)`, and mint JIT credentials via GitHub App installation tokens. |
| `FR-FRG-05` | P2 | `GitLabAdapter` shall support GitLab CI runner job requests through the unified `ForgeAdapter` trait. |

### 1.4. Spoke Daemon & Sandbox Drivers (`FR-SPK` / `FR-DRV`)
| ID | Priority | Requirement |
| :--- | :--- | :--- |
| `FR-SPK-01` | P0 | `acr spoke` shall maintain an outbound PQC mTLS stream to Hub, report periodic telemetry (Linux PSI / macOS memory pressure / disk free / active slots), and auto-reconnect with jittered exponential backoff. |
| `FR-SPK-02` | P0 | Before booting any sandbox, `acr spoke` shall verify the Hub's ML-DSA-65 Lease Token signature, `bound_spoke_pubkey_fp`, `expires_at_s`, and `generation`, and persist the handle to the local crash ledger. |
| `FR-SPK-03` | P0 | `acr spoke` shall run an autonomous local heartbeat watchdog: if Hub heartbeats cease for `> T_spoke_self_fence`, Spoke shall execute `destroy_fenced()` on all live sandboxes to prevent split-brain. |
| `FR-SPK-04` | P0 | Upon startup, `acr spoke` shall invoke `sweep_orphans_on_startup()` to kill and delete any orphaned VMM processes, CoW disks, or TAP interfaces recorded in the local crash ledger. |
| `FR-DRV-01` | P0 | `CloudHypervisorDriver` (and `FirecrackerDriver` in v0.5) shall boot Linux microVMs directly via Unix Domain Socket API (no QEMU, no shell wrappers), mount shared RO EROFS/SquashFS toolchain bundles via `virtiofs`, create ephemeral OverlayFS/ZFS/Btrfs CoW writable workspaces, and inject secrets via `vsock`/MMDS. |
| `FR-DRV-02` | P0 | `DarwinVzDriver` shall call Apple `Virtualization.framework` directly via Rust `objc2` FFI, clone macOS `.raw` base images via APFS `clonefile(2)` (< 50 ms), hard-enforce `<= 2` Darwin VMs locally, and support surplus Linux ARM64 VMs via `VZLinuxBootLoader`. |
| `FR-DRV-03` | P1 | `IncusDriver` shall communicate with Incus over its local Unix socket, provisioning ephemeral VMs (for fork PRs) or unprivileged containers (for trusted builds) using CoW snapshots. |
| `FR-DRV-04` | P1 | `KubeDriver` (`kube-rs`) shall translate leases into ephemeral Kubernetes Pods, enforcing `runtimeClassName` (`kata` or `gvisor`) and strict `NetworkPolicy` whenever `strict_vm_isolation == true`. |
| `FR-DRV-05` | P0 | Every `SandboxDriver::destroy_fenced()` implementation shall be idempotent, forcefully terminating the guest, cleaning up network namespaces/interfaces, and unlinking/discarding all CoW storage before returning `Ok(())`. |

### 1.5. Unified Remote Caching (`FR-CAC`)
| ID | Priority | Requirement |
| :--- | :--- | :--- |
| `FR-CAC-01` | P1 | `acr-cache` shall implement Bazel REAPI v2 gRPC services (`Capabilities`, `ContentAddressableStorage`, `ActionCache`, `ByteStream`) over a unified CAS backend compatible with Bazel, Buck2, `sccache`, Nx, Turbo, and BuildKit. |
| `FR-CAC-02` | P1 | `acr-cache` shall expose a transparent HTTP proxy for `ACTIONS_CACHE_URL` and `ACTIONS_RESULTS_URL`, automatically injected into every sandbox so `actions/cache@v4`, `Swatinem/rust-cache`, and `actions/setup-node` work unmodified at local NVMe speed. |
| `FR-CAC-03` | P1 | `acr-cache` shall store L1 blobs compressed with `zstd` on local NVMe with bounded capacity (`l1_max_size_gb`) using W-TinyLFU/LRU eviction, and asynchronously write-behind AES-256-GCM encrypted blobs to L2 S3 storage (with read-through hydration on L1 miss). |
| `FR-CAC-04` | P1 | Every read and write request to `acr-cache` shall validate a non-expired ML-DSA-65 Cache Capability Token bound to an active lease, strictly enforcing `read_namespaces` and `write_namespace` (blocking fork/feature PRs from writing to protected branches). |

### 1.6. Security, PKI & Supply Chain (`FR-SEC`)
| ID | Priority | Requirement |
| :--- | :--- | :--- |
| `FR-SEC-01` | P0 | `acr pki` shall bootstrap internal PQC Root/Hub CAs, issue time-limited single-use Spoke Join Tokens, rotate certificates/signing keys without downtime, and immediately revoke compromised Spokes. |
| `FR-SEC-02` | P1 | `acr spoke` and `acr image verify` shall validate dual signatures (`ML-DSA-87 + SLH-DSA`) and BLAKE3 digests of all base VM images and EROFS bundles before use. |
| `FR-SEC-03` | P1 | `acr image pull` shall download base images and macOS/Linux toolchains using `acr`'s internal PQC-enforced HTTP client (`reqwest >= 0.13` / `rustls 0.23.48`) rather than OS default transport. |
| `FR-SEC-04` | P0 | Every PR and release pipeline shall pass `scripts/verify-pqc.sh`, `cargo deny`, and `cargo audit` with zero `ring` / `native-tls` dependencies. |

---

## 2. Actors & Detailed Use Cases

### Actors
- **A1 — Platform Operator** (uses `acr hub`, `acr spoke`, `acr ctl`, `acr pki`)
- **A2 — Security Administrator** (audits PQC compliance, revokes nodes, signs base images)
- **A3 — Developer / Git Forge** (triggers/cancels CI jobs via GitHub/Forgejo)
- **A4 — Automated Watchdog / Timer** (drives scheduling ticks, heartbeats, fencing timeouts, cert renewal)

### Core Use Case Summary

| UC ID | Name | Primary Actor | Trigger |
| :--- | :--- | :--- | :--- |
| `UC-01` | Bootstrap PQC PKI & Start Hub | Platform Operator | Initial cluster deployment (`acr pki init`, `acr hub`) |
| `UC-02` | Enroll New Linux / macOS / K8s Spoke | Platform Operator | Provisioning a worker machine (`acr spoke enroll` + `acr spoke`) |
| `UC-03` | Execute Trusted Linux CI Job (MicroVM) | Developer / Forge | Push to `main` targeting `[linux-x64, rust]` |
| `UC-04` | Execute macOS Xcode Build with APFS Clone & SLA Enforcement | Developer / Forge | Push targeting `[macos-15, xcode-16]` |
| `UC-05` | Hybrid Scheduling: Overflow Linux ARM64 Job onto Idle Mac Host | Automated Scheduler | Linux ARM64 job queued while Linux pool full & Mac has spare CPU/RAM |
| `UC-06` | Execute Untrusted External Fork Pull Request | External Contributor / Forge | Fork PR opened on public GitHub/Forgejo repo |
| `UC-07` | Cancel In-Flight CI Job | Developer / Forge | User cancels workflow run or force-pushes new commit |
| `UC-08` | Recover from Transient Spoke Network Disconnect | Automated Watchdog | Network blip > 15s between Spoke and Hub |
| `UC-09` | Recover from Permanent Spoke Hardware Failure | Automated Watchdog / Operator | Bare-metal Spoke loses power permanently |
| `UC-10` | Hub Crash & Zero-Split-Brain WAL Recovery | Platform Operator / Systemd | Hub process OOM/restarts while 50 jobs are running |
| `UC-11` | Graceful Spoke Drain for OS Maintenance | Platform Operator | Operator runs `acr ctl spoke drain <id>` |
| `UC-12` | Serve Transparent `actions/cache@v4` & Bazel REAPI v2 Build | Developer / CI Job | Build step reads/writes compiler/Cargo/Bazel artifacts |
| `UC-13` | Sign & Verify Base VM Image / EROFS Toolchain Bundle | Security Admin / Spoke | New Xcode/Rust base image rolled out |
| `UC-14` | Revoke Compromised Spoke & Rotate Hub PQC Signing Keys | Security Admin | Incident response or scheduled key rotation |

---

### Detailed Use Case Specifications (Key Critical Flows)

#### `UC-02`: Enroll New Linux / macOS Spoke (Zero-Trust Outbound)
- **Preconditions:** `acr hub` is running with initialized PQC PKI; operator has Hub admin access.
- **Main Flow:**
  1. Operator executes `acr pki issue-join-token --spoke mac-mini-m4-01 --ttl 15m` on Hub.
  2. Operator configures `/etc/acr/spoke.toml` on the Mac mini and runs `acr spoke enroll --join-token <tok> --hub https://acr-hub.internal:8443`.
  3. Spoke generates a local **ML-DSA-65** keypair, verifies Hub's Hybrid ML-KEM TLS server cert against the `root_ca_fp` embedded in the join token, submits CSR + join token.
  4. Hub validates join token (signature, single-use nonce, expiry), issues Spoke mTLS certificate, records Spoke public key fingerprint in `pki_certificates`, and marks join token consumed.
  5. Operator starts `acr spoke --config /etc/acr/spoke.toml` (via `systemd` / `launchd`).
  6. Spoke opens persistent outbound PQC mTLS stream, performs ML-DSA-65 channel-bound attestation, sends `SpokeHello` (host OS = Darwin, free capacity minus reserves, `max_darwin_vms = 2`, labels), and enters `online = true`.
- **Exception Flows:**
  - *E1 (Expired/Replayed Join Token):* Hub rejects enrollment with `PERMISSION_DENIED`, logs audit event.
  - *E2 (Classical TLS Downgrade Attempt):* Spoke aborts handshake immediately because `require_hybrid_kem = true`.
- **Postconditions:** Spoke is registered in `spokes` table, visible via `acr ctl spoke ls`, with zero inbound ports opened.

#### `UC-06`: Execute Untrusted External Fork Pull Request
- **Preconditions:** Public repo connected via GitHub Scale Sets; cluster has both rootless OCI Spokes and KVM/VZ Hardware VM Spokes.
- **Main Flow:**
  1. External contributor opens a PR from `attacker/repo:patch-1` targeting `org/repo:main`.
  2. `GitHubScaleSetAdapter` detects `head.repo != base.repo`, sets `is_untrusted_fork = true`, `base_branch = "main"`, `head_scope = "pr-42"`.
  3. `acr-fsm` filters out any Spoke where `supports_strict_vm_isolation == false` (excluding rootless OCI-only hosts).
  4. `acr-fsm` assigns a KVM/VZ Spoke and derives `CacheAccessPolicy { read: ["isolated/org/repo/fork/pr-42", "protected/org/repo/main"], write: "isolated/org/repo/fork/pr-42" }`.
  5. Hub mints ephemeral JIT config, signs ML-DSA-65 Lease Token with `strict_vm_isolation = true`, and dispatches to Spoke.
  6. Spoke boots a hardware-isolated microVM (Cloud Hypervisor/Firecracker/Darwin VZ) with egress firewall blocking RFC1918, Hub IP, sibling VMs, and cloud metadata.
  7. Job reads warm artifacts from `main` cache (read-only), compiles changes, and writes PR artifacts strictly to `isolated/org/repo/fork/pr-42`.
  8. On completion, Spoke kills VMM, discards OverlayFS/APFS CoW blocks, revokes local cache token immediately, and reports `JobCompleted`.
- **Exception Flows:**
  - *E1 (Malicious job attempts `PUT` to `protected/org/repo/main` cache):* `acr-cache` rejects with `403 Forbidden` / `PERMISSION_DENIED` and logs a tamper audit event.
  - *E2 (No hardware-VM Spoke available):* Job stays `Queued` rather than falling back to insecure rootless OCI container.
- **Postconditions:** Protected branch cache untouched; zero residual files/processes on Spoke; full budget restored.

#### `UC-09`: Recover from Permanent Spoke Hardware Failure
- **Preconditions:** Job `J1` is `Running` (gen=1) on Linux Spoke `S1`; `S1` suffers total power supply failure.
- **Main Flow:**
  1. After `T_hub_disconnect` (15s) without heartbeats, Hub invokes `SpokeDisconnected(S1)`: `S1.online = false`, `Lease(J1, gen=1).phase = Reclaiming`. CPU/RAM NOT freed yet; `J1` NOT re-scheduled.
  2. (If `S1` were merely partitioned rather than dead, `S1`'s self-fencing watchdog kills all local VMs at `T_spoke_self_fence = 30s`.)
  3. At `T_hub_force_reclaim` (45s), Hub watchdog triggers `ForceReclaimFencedLease(J1, S1, gen=1)` (or operator invokes `acr ctl spoke evict S1 --force`).
  4. `acr-fsm` deletes `Lease(J1, gen=1)`, restores `S1`'s accounting budget (keeping `S1.online = false`), and transitions `J1` back to `Queued`.
  5. Next `AssignOne` schedules `J1` on healthy Spoke `S2` with `generation = 2`.
- **Postconditions:** `J1` completes safely on `S2` with zero duplicate execution; if `S1` is repaired hours later, `sweep_orphans_on_startup()` cleans disk/VMs and Hub rejects any stale `gen=1` reports.

#### `UC-11`: Graceful Spoke Drain for Maintenance
- **Preconditions:** Spoke `S1` has 3 active jobs (`Running`) and 1 free slot.
- **Main Flow:**
  1. Operator runs `acr ctl spoke drain S1`.
  2. Hub executes `SetSpokeDrain { spoke_id: S1, draining: true }`, commits to WAL, and sends `DrainNotice` to `S1`.
  3. `acr-fsm` excludes `S1` from all future `can_schedule` checks while allowing the 3 in-flight jobs to finish normally.
  4. Once `active_leases(S1) == 0`, `acr ctl spoke status S1` reports `drained (idle)`.
  5. Operator stops `acr spoke`, performs kernel/macOS update, reboots, and runs `acr ctl spoke undrain S1`.
- **Postconditions:** Zero aborted CI jobs during planned maintenance.

---

## 3. CLI Surface & Configuration Specification (`acr`)

### 3.1. CLI Command Tree
```text
acr
├── hub      --config /etc/acr/hub.toml         # Run Hub Control Plane (Reactor + Forges + WAL + gRPC/QUIC)
├── spoke    --config /etc/acr/spoke.toml       # Run Spoke Daemon (Drivers + Telemetry + Embedded Cache)
│   └── enroll --join-token <tok> --hub <url>   # Zero-trust PQC enrollment
├── cache    --config /etc/acr/cache.toml       # Run standalone LAN REAPI v2 + L2 S3 Cache Node
├── pki
│   ├── init --out-dir /var/lib/acr/pki         # Generate ML-DSA-87 Root CA + ML-DSA-65 Hub keys
│   ├── issue-join-token --spoke <id> [--ttl]   # Mint single-use signed enrollment token
│   ├── rotate-keys [--grace-period 24h]        # Overlap-rotate Hub signing keys / certs
│   └── revoke --spoke <id> [--reason <txt>]    # Immediately disconnect & revoke Spoke
├── image
│   ├── sign   --in <img.raw> --out <img.acr-sig.json>  # Dual-sign with ML-DSA-87 + SLH-DSA
│   ├── verify --in <img.raw> --sig <img.acr-sig.json>  # Verify dual PQC signatures + BLAKE3
│   └── pull   --url <https://...> --sig <url>          # Download via PQC-enforced client & verify
├── ctl                                         # Operator Management CLI (talks to Hub Admin API)
│   ├── status                                  # Cluster summary (forges, spokes, queued/running jobs)
│   ├── spoke  {ls | inspect <id> | drain <id> | undrain <id> | evict <id> --force}
│   ├── job    {ls | inspect <id> | cancel <id> | trace <id>}
│   ├── cache  {stats | gc | purge-namespace <ns>}
│   └── config reload
└── verify
    ├── pqc                                     # Runtime self-test of Hybrid ML-KEM + ML-DSA + AES-256
    └── export-trace --out <file.json>          # Export WAL segment in `everystate conform` TLA+ format
```

### 3.2. Hub Configuration Schema (`/etc/acr/hub.toml`)
```toml
[hub]
cluster_id = "prod-ci-01"
listen_grpc = "0.0.0.0:8443"
listen_quic = "0.0.0.0:8443"             # Optional UDP QUIC endpoint
admin_socket = "/run/acr/hub.sock"
db_path = "/var/lib/acr/hub-state.db"
snapshot_interval_events = 1000
job_retention_days = 90

[fencing]
heartbeat_interval_secs = 5
hub_disconnect_timeout_secs = 15
spoke_self_fence_timeout_secs = 30
hub_force_reclaim_timeout_secs = 45
auto_force_reclaim_dead_spokes = true

[security.pqc]
require_hybrid_kem = true                # Drops classical X25519 fallback on server
pki_dir = "/var/lib/acr/pki"
lease_token_max_ttl_secs = 21600         # 6h hard job ceiling

[[forges]]
id = "github-org-prod"
type = "github_scale_set"
url = "https://github.com/my-org"
app_id = 123456
installation_id = 987654
credentials_secret_ref = "env:ACR_GH_APP_PEM"  # Encrypted into SQLite on import

[[forges]]
id = "forgejo-internal"
type = "forgejo"
url = "https://git.internal.example"
credentials_secret_ref = "file:/run/secrets/forgejo_token"

[observability]
otlp_endpoint = "https://otel.internal:4317"
prometheus_listen = "127.0.0.1:9100"
log_format = "json"
```
