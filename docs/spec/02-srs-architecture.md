# SRS — System & Software Architecture Design (`acr`)

> **Document ID:** `ACR-SRS-ARCH-001`  
> **Version:** `1.0-draft`  
> **Parent Reference:** [PRD](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/01-prd.md)  
> **Source References:** [Architecture & Formal Spec](file:///home/nhattran/Desktop/Me/action-runner/docs/action_runner_acr_architecture_formal_specification.md), [Core Abstractions & Cargo Blueprint](file:///home/nhattran/Desktop/Me/action-runner/docs/action_runner_acr_core_abstractions_cargo_blueprint.md)

---

## 1. Architectural Philosophy & Invariants

`action-runner` (`acr`) follows four foundational software engineering principles:

1. **Functional Core, Imperative Shell (Sans-I/O Determinism):**
   - All scheduling, resource accounting, Apple SLA enforcement, lease fencing, and cache capability derivation live inside `acr-fsm`, which has **zero async runtime, zero network/filesystem I/O, zero locks, and zero implicit wall-clock reads**.
   - Time is injected deterministically as `LogicalTick(u64)` events; side-effects are returned as explicit `Vec<SchedulerEffect>` values executed by the imperative shell.
2. **Single-Writer Actor Reactor (Zero Lock Contention):**
   - On the Hub, `ClusterState` is owned exclusively by a single `HubReactor` task fed by bounded MPSC channels, enabling >100k state transitions/sec with L1/L2 CPU cache locality and eliminating `Arc<Mutex<_>>` deadlock classes.
3. **Single Static Binary, Multi-Persona Execution:**
   - One statically linked Rust binary (`acr`) operates in distinct modes: `acr hub`, `acr spoke`, `acr cache`, `acr ctl`, and `acr pki`.
   - OS-specific virtualization drivers are statically compiled using `#[cfg(target_os = "...")]` feature flags, avoiding external plugin IPC overhead.
4. **Zero-Trust Outbound Topology & Crypto-Agility:**
   - Spokes initiate persistent outbound PQC mTLS streams to the Hub. No inbound ports or SSH access are ever required on Spokes.
   - Spokes never hold long-lived Forge credentials (GitHub App Private Keys, PATs); only single-job ephemeral JIT payloads bound to ML-DSA-65 signed Lease Tokens traverse the wire.

---

## 2. System Context & Deployment Topology

```mermaid
flowchart TB
    subgraph Forges["External / Internal Git Forges"]
        GH["GitHub / GHES (Scale Sets + Webhooks)"]
        FJ["Forgejo / Gitea (Runner API)"]
    end

    subgraph ControlPlane["Hub Control Plane (acr hub)"]
        FA["Forge Adapters (Poller / Webhook)"]
        HR["HubReactor (Single-Writer)"]
        FSM["acr-fsm (Sans-I/O Core)"]
        WAL["SQLite WAL / State Store"]
        PKI["acr-crypto (PQC Signer & PKI)"]
        API["Admin / Control API (acr ctl)"]
    end

    subgraph LinuxSpoke["Linux Bare-Metal Spoke (acr spoke)"]
        SA_L["SpokeAgent + PSI Telemetry"]
        VMM_L["Cloud Hypervisor / Firecracker / Incus"]
        CAS_L["acr-cache (L1 NVMe + REAPI + Actions Proxy)"]
        VM_L["Ephemeral MicroVM (EROFS RO + OverlayFS RW)"]
    end

    subgraph MacSpoke["macOS Apple Silicon Spoke (acr spoke)"]
        SA_M["SpokeAgent + Telemetry"]
        VMM_M["Apple Virtualization.framework (objc2)"]
        CAS_M["acr-cache (L1 NVMe)"]
        VM_M1["macOS Guest <= 2 (APFS clonefile)"]
        VM_M2["Linux ARM64 Guest (VZLinuxBootLoader)"]
    end

    subgraph K8sSpoke["Kubernetes Gateway Spoke (acr spoke)"]
        SA_K["SpokeAgent (kube-rs)"]
        POD["Ephemeral Pods (Kata / gVisor)"]
    end

    subgraph SharedStorage["LAN Shared L2 Storage"]
        S3["S3-Compatible Object Store (MinIO / Ceph / RustFS)"]
    end

    GH <-->|"HTTPS PQC TLS (Long-Poll / JIT)"| FA
    FJ <-->|"HTTPS PQC TLS (Runner API)"| FA
    FA -->|"ForgeJobEvent"| HR
    HR <-->|"step(Event) -> Effects"| FSM
    HR <-->|"Atomic Append / Snapshot"| WAL
    HR -->|"Sign Lease & Cache Token"| PKI
    API <-->|"PQC mTLS / Unix Socket"| HR

    SA_L -->|"Outbound PQC mTLS gRPC/QUIC"| HR
    SA_M -->|"Outbound PQC mTLS gRPC/QUIC"| HR
    SA_K -->|"Outbound PQC mTLS gRPC/QUIC"| HR

    SA_L --> VMM_L --> VM_L
    VM_L <-->|"vsock / 169.254.1.1:9092"| CAS_L
    SA_M --> VMM_M --> VM_M1
    VMM_M --> VM_M2
    VM_M1 <-->|"Link-Local / vsock"| CAS_M
    SA_K --> POD

    CAS_L -->|"Async AES-256-GCM Write-Behind"| S3
    CAS_M -->|"Async AES-256-GCM Write-Behind"| S3
```

---

## 3. Layered Software Architecture & Crate Dependency DAG

### 3.1. Four-Layer Architecture

| Layer | Crates | Responsibilities | Forbidden Dependencies |
| :--- | :--- | :--- | :--- |
| **Layer 1: Deterministic Core** | `acr-fsm` | Pure state machine (`ClusterState`), resource bin-packing, Apple SLA enforcement, fencing transitions, cache policy derivation, runtime invariant checker (`check_invariants()`), TLA+ trace projection. | `tokio`, `std::net`, `std::time::Instant/SystemTime`, `rand`, `acr-crypto`, `acr-proto` |
| **Layer 2A: Crypto & Wire Protocol** | `acr-crypto`, `acr-proto` | PQC TLS 1.3 configs (`rustls >= 0.23.48` + `aws-lc-rs`), Internal PKI (`rcgen`), ML-DSA-65 Lease/Cache tokens, ML-DSA-87+SLH-DSA image verification, AES-256-GCM, BLAKE3/SHA-384; Protobuf/Tonic service definitions (Control Plane + Bazel REAPI v2). | `ring`, `native-tls`, `openssl < 3.5` |
| **Layer 2B: Domain Adapters** | `acr-forges`, `acr-drivers`, `acr-cache`, `acr-store` | `ForgeAdapter` implementations; OS-specific `SandboxDriver` implementations; unified L1/L2 `CasStorageBackend` + REAPI/Actions proxy; SQLite WAL / Snapshot persistence engine. | Cross-adapter coupling (e.g., `acr-drivers` never imports `acr-forges`) |
| **Layer 3: Imperative Shells** | `acr-hub`, `acr-spoke` (or modules in `acr-cli`) | `HubReactor`, Forge stream supervisors, gRPC/QUIC servers, WAL persistence hooks; `SpokeAgent`, host telemetry (Linux PSI / macOS `mach` stats), heartbeat watchdog, local sandbox supervisor. | Direct mutation of `ClusterState` fields outside `step()` |
| **Layer 4: CLI & Runtime Entrypoint** | `acr-cli` | `clap` CLI subcommands (`hub`, `spoke`, `cache`, `ctl`, `pki`, `verify`), TOML config parsing & hot-reload, OS signal handling, OpenTelemetry initialization. | N/A (top-level composition root) |

### 3.2. Strict Acyclic Crate Dependency Graph (DAG)

```mermaid
graph TD
    CLI["acr-cli (Binary: acr)"]
    STORE["acr-store (SQLite WAL / Snapshots)"]
    FORGES["acr-forges (GitHub / Forgejo / Gitea)"]
    DRIVERS["acr-drivers (CH / FC / DarwinVZ / Incus / K8s)"]
    CACHE["acr-cache (CAS L1/L2 + REAPI v2 + Actions Proxy)"]
    PROTO["acr-proto (gRPC Control + REAPI Protobufs)"]
    CRYPTO["acr-crypto (PQC mTLS + ML-DSA + SLH-DSA + AES-256)"]
    FSM["acr-fsm (Zero-I/O Deterministic Core)"]

    CLI --> STORE
    CLI --> FORGES
    CLI --> DRIVERS
    CLI --> CACHE
    CLI --> PROTO
    CLI --> CRYPTO
    CLI --> FSM

    STORE --> FSM
    STORE --> CRYPTO
    FORGES --> FSM
    FORGES --> CRYPTO
    DRIVERS --> FSM
    DRIVERS --> CRYPTO
    CACHE --> PROTO
    CACHE --> CRYPTO
    PROTO --> CRYPTO
```

> **Note:** `acr-store` is explicitly introduced as a dedicated crate (expanding the 1-line "WAL / SQLite State Snapshotter" from the initial blueprint) to isolate persistence schemas, WAL replay, and future PostgreSQL/HA backends cleanly from `acr-cli`.

---

## 4. Core Component Design

### 4.1. Hub Control Plane (`HubReactor`)
- **Single-Writer Loop:** Processes events from `inbound_rx` (Forge events, Spoke stream messages, Admin commands, Minting results, Logical timers).
- **WAL-Before-Effect Rule (Critical Reliability Upgrade):**
  - Before executing any external `SchedulerEffect` (e.g., dispatching a signed Lease to a Spoke), `HubReactor` MUST durably commit the accepted `SchedulerEvent` (and resulting generation/lease mutation) to the local SQLite WAL (`acr-store`).
  - This guarantees that if the Hub process crashes immediately after dispatching a lease, upon restart it replays the WAL and knows the Spoke holds that active lease, triggering reconciliation instead of double-scheduling the job.
- **Asynchronous Forge JIT Minting Pipeline (Critical Architectural Fix):**
  - The initial blueprint had `ClusterState::step(ScheduleTick)` immediately emit `DispatchSignedPqcLease`, while the architecture flow requires calling external `ForgeAdapter::mint_ephemeral_credentials()` (which incurs network latency and can fail due to rate limits or 5xx errors).
  - **Refined Design:** Introduce an explicit `LeasePhase::Minting` (or `SchedulerEffect::RequestForgeJitCredentials` -> async task -> `SchedulerEvent::ForgeJitMinted` / `SchedulerEvent::ForgeJitMintFailed`).
    - On `AssignLease`, resources are reserved atomically and lease enters `Minting`.
    - An async worker calls `ForgeAdapter::mint_ephemeral_credentials()`.
    - On success -> sends `ForgeJitMinted` -> `HubReactor` signs the PQC Lease Token (binding `job_id`, `spoke_id`, `generation`, `spoke_pubkey_fp`, `expires_at`, `cache_policy`) and transmits `LaunchLease` over the Spoke stream; phase transitions to `PendingAck`.
    - On failure (or timeout) -> sends `ForgeJitMintFailed` -> `acr-fsm` releases reserved CPU/RAM/Disk cleanly and returns the job to `Queued` (with backoff/retry budget) without ever touching the Spoke.
- **Atomic Single-Step Scheduling vs Batch Ticking (Conformance Fix):**
  - To preserve exact 1-to-1 trace conformance with `AcrScheduler.tla` (`AssignLease(j, s)` assigns one job per atomic step), `acr-fsm` exposes `assign_one_queued_job()` (emitting one `EmitConformanceTrace` snapshot per assigned job), while `HubReactor` loops until no more jobs can be assigned on a tick.

### 4.2. Spoke Agent (`SpokeAgent`)
- **Minimal Memory Footprint (< 20 MB RSS):** Single lightweight Tokio runtime (`current_thread` or small worker pool), zero heavy dependencies, streaming I/O for image verification and cache operations.
- **Subsystems:**
  1. **Control Stream Manager:** Maintains persistent outbound PQC mTLS stream to Hub; handles exponential backoff reconnect, sends initial `SpokeHello` (including currently surviving sandbox handles from the local ledger for crash reconciliation).
  2. **Telemetry Collector:** Samples host metrics periodically (Linux `/proc/pressure/{cpu,memory,io}` PSI, free RAM, NVMe IOPS/space; macOS `vm_statistics64`, APFS free space, active VZ slots). Reports pressure signals to Hub (`PressureState::Normal | Elevated | Critical`) without mutating hard allocated resource invariants.
  3. **Self-Fencing Watchdog (Split-Brain Defense):**
     - Tracks `last_hub_heartbeat_monotonic`.
     - If connectivity to the Hub is lost for longer than `T_spoke_self_fence` (e.g., 30s, configurable), `SpokeAgent` **autonomously terminates all active sandboxes** via `destroy_fenced()`.
     - Because the Hub waits `T_hub_force_reclaim >= T_spoke_self_fence + T_clock_skew_margin` (e.g., 45s) before ever force-reclaiming leases of a dead/unreachable Spoke, split-brain duplicate execution is mathematically prevented even during permanent network partitions.
  4. **Sandbox Execution Manager:**
     - Verifies Hub's **ML-DSA-65** signature on every `SignedPqcLeaseToken`, checks `bound_spoke_pubkey_fp == local_fp`, verifies token TTL (`now < expires_at`), and verifies `generation` monotonicity.
     - Persists active sandbox handle to local Spoke Crash Ledger before calling `SandboxDriver::create_and_boot()`.
     - Injects `EphemeralRunnerCredentials`, `ACTIONS_CACHE_URL`, `ACTIONS_RESULTS_URL`, and short-lived PQC Cache Capability Token into the guest via `vsock`/MMDS (never written to plaintext disk images).
     - On startup, invokes `SandboxDriver::sweep_orphans_on_startup()` against the local ledger to eliminate any zombie VMs left from a power outage.

### 4.3. Sandbox Virtualization Layer (`acr-drivers`)

| Driver | Target Host | Guest OS | Disk Strategy | Isolation Boundary | Target Boot Time |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`CloudHypervisorDriver`** | Linux x86_64 / aarch64 (KVM) | Linux | Shared RO EROFS/SquashFS via `virtiofs` + ephemeral OverlayFS/ZFS/Btrfs CoW RW layer | Hardware KVM microVM + seccomp + netns | 120–200 ms |
| **`FirecrackerDriver`** | Linux x86_64 / aarch64 (KVM) | Linux | Shared RO SquashFS/block + sparse CoW ext4/dm-thin RW drive; MMDS secret injection | Hardware KVM microVM + jailer + seccomp | 120–180 ms |
| **`IncusDriver`** | Linux | Linux | Incus ZFS/Btrfs/LVM instant instance/volume snapshot via Unix socket REST API | Incus VM (fork PRs) or unprivileged system container | 250–800 ms |
| **`OciRootlessDriver`** | Linux | Linux | OverlayFS rootless + `cgroups v2` (ONLY for trusted internal jobs when `strict_vm_isolation == false`) | Linux user/mount/net/pid namespaces + seccomp | < 100 ms |
| **`DarwinVzDriver`** | macOS Apple Silicon | macOS (<= 2) & Linux ARM64 | macOS: APFS `clonefile(2)` of pre-built `.raw` Xcode image (<50 ms, 0 initial bytes). Linux: `VZLinuxBootLoader` + RO EROFS/virtiofs + sparse RW disk | Apple `Virtualization.framework` hardware hypervisor (`objc2` FFI) | < 50 ms clone + guest resume/boot |
| **`KubeDriver`** | Kubernetes Cluster | Linux | Ephemeral `emptyDir` / CSI snapshot PVC | Pod with `runtimeClassName: kata` or `gvisor` enforced for `strict_vm_isolation` | 1–5 s (cluster-dependent) |

### 4.4. Multi-Forge Adapter Layer (`acr-forges`)
- **`GitHubScaleSetAdapter`:** Implements GitHub Actions Runner Scale Sets protocol (acquire message session, long-poll `JobAssigned` / `JobCompleted` / `JobCancelled`, mint ephemeral JIT config via `generate-jitconfig`). Requires zero inbound public endpoints on Hub.
- **`GitHubWebhookAdapter`:** Optional HTTP/TLS webhook listener validating `X-Hub-Signature-256`, consuming `workflow_job` (`queued`, `completed`, `in_progress`) events, and minting JIT configs via GitHub App installation tokens.
- **`ForgejoAdapter` / `GiteaAdapter`:** Polls Forgejo/Gitea runner task endpoints or webhook events, mints short-lived ephemeral registration tokens (`--ephemeral`), and maps repo/org/instance labels into `ForgeJobEvent`.
- **Untrusted Fork Detection:** Every `ForgeAdapter` inspects PR metadata (`head.repo.full_name != base.repo.full_name` or `pull_request` from fork / external collaborator) and sets `is_untrusted_fork_pr = true`, triggering both strict hardware VM isolation and isolated cache write scopes.

### 4.5. Unified Remote Cache Layer (`acr-cache`)
- Runs embedded inside `acr spoke` (for lowest-latency L1 NVMe access via `vsock` / `169.254.1.1:9092`) or standalone via `acr cache` (as a shared LAN tier).
- **Dual Protocol Frontends over Single CAS Core:**
  1. **Bazel REAPI v2 gRPC Frontend:** Implements `Capabilities`, `ContentAddressableStorage` (`FindMissingBlobs`, `BatchUpdateBlobs`, `BatchReadBlobs`), `ActionCache` (`GetActionResult`, `UpdateActionResult`), and `ByteStream` (`Read`, `Write`, `QueryWriteStatus`).
  2. **Actions Cache HTTP Proxy:** Implements GitHub Actions Cache API v1/v2 (Twirp/REST endpoints for `ACTIONS_CACHE_URL` and `ACTIONS_RESULTS_URL`) transparently mapping cache keys/versions + tar/zstd chunks onto the underlying CAS blobs and namespace index.
- **Two-Tier Storage:**
  - **L1:** Local NVMe chunks compressed with `zstd`, evicted via W-TinyLFU / LRU up to `l1_max_size_gb`.
  - **L2:** Asynchronous write-behind + read-through fill from S3-compatible LAN storage (MinIO/Ceph/RustFS), encrypted at rest with **AES-256-GCM** using HKDF-derived per-namespace or per-blob keys.

---

## 5. Key End-to-End Sequence Flows

### 5.1. End-to-End Job Execution Lifecycle (Happy Path)

```mermaid
sequenceDiagram
    autonumber
    participant Forge as Forge (GitHub/Forgejo)
    participant Hub as HubReactor + acr-fsm
    participant WAL as SQLite WAL
    participant Spoke as SpokeAgent
    participant VMM as SandboxDriver (KVM/VZ)
    participant Cache as acr-cache (L1/L2)

    Forge->>Hub: JobQueued (labels, OS, fork flag, branches)
    Hub->>WAL: Append EnqueueJob
    Hub->>Hub: fsm.step(EnqueueJob) -> Queued
    Hub->>Hub: fsm.step(AssignOne) -> Best-Fit Spoke selected (Lease: Minting)
    Hub->>WAL: Commit Lease(Minting, gen=N)
    Hub->>Forge: mint_ephemeral_credentials(job_id)
    Forge-->>Hub: EphemeralRunnerCredentials (JIT Config)
    Hub->>Hub: fsm.step(ForgeJitMinted) -> Lease: PendingAck + Sign ML-DSA-65 Token
    Hub->>WAL: Commit Lease(PendingAck, gen=N)
    Hub->>Spoke: LaunchLease(gen=N, JIT, SignedPqcLeaseToken)
    Spoke->>Spoke: Verify ML-DSA-65 sig, pubkey_fp, TTL, gen
    Spoke->>Spoke: Write local crash ledger
    Spoke->>VMM: create_and_boot (APFS clonefile / EROFS+OverlayFS, inject secrets via vsock/MMDS)
    VMM-->>Spoke: SandboxHandle (booted < 200ms)
    Spoke->>Hub: AckLeaseStart(job_id, gen=N)
    Hub->>WAL: Commit Lease(Active)
    Hub->>Hub: fsm.step(AckLeaseStart) -> Job: Running
    VMM->>Forge: Runner connects with JIT config & runs steps
    VMM->>Cache: actions/cache or Bazel REAPI (with PQC Cache Token)
    Cache-->>VMM: Verified namespace-scoped L1/L2 blobs
    VMM-->>Spoke: Runner exits (Succeeded / Failed)
    Spoke->>VMM: destroy_fenced(handle) [kill VMM + discard CoW]
    Spoke->>Spoke: Remove from local crash ledger
    Spoke->>Hub: ReportJobCompleted(job_id, gen=N)
    Hub->>WAL: Commit CompleteJob + Release Budget
    Hub->>Hub: fsm.step(CompleteJob) -> Job: Done, Budget Restored
```

### 5.2. Network Partition, Self-Fencing & Safe Recovery

```mermaid
sequenceDiagram
    autonumber
    participant Hub as HubReactor + acr-fsm
    participant Spoke as SpokeAgent
    participant VMM as SandboxDriver

    Note over Hub,Spoke: Job J1 Running on Spoke S1 (gen=1)
    Hub--xSpoke: PQC mTLS stream drops / Heartbeat timeout
    Hub->>Hub: fsm.step(SpokeDisconnect(S1))
    Note over Hub: S1.online = false; Lease(J1, gen=1) -> Reclaiming<br/>CPU/RAM NOT released yet! J1 NOT re-scheduled!

    alt Case A: Spoke S1 Reconnects before Self-Fence Timeout
        Spoke->>Hub: Reconnect PQC mTLS + SpokeHello(active_handles)
        Hub->>Hub: fsm.step(SpokeReconnect(S1)) -> Emit SendTeardownCommand(J1, gen=1)
        Hub->>Spoke: FencedTeardown(J1, gen=1)
        Spoke->>VMM: destroy_fenced(J1)
        VMM-->>Spoke: Destroyed
        Spoke->>Hub: ConfirmLeaseReclaimed(J1, gen=1)
        Hub->>Hub: fsm.step(ReclaimLease) -> Release S1 budget, J1 -> Queued
        Hub->>Hub: Re-schedule J1 on healthy Spoke (gen=2)
    else Case B: Permanent Spoke Failure / Extended Partition
        Note over Spoke: Local watchdog exceeds T_spoke_self_fence (30s)
        Spoke->>VMM: Autonomous destroy_fenced(all active VMs)
        Note over Hub: Hub timer exceeds T_hub_force_reclaim (45s)
        Hub->>Hub: fsm.step(ForceReclaimFencedLease(J1, S1, gen=1))
        Note over Hub: Budget released (S1 remains offline/fenced); J1 -> Queued (gen=2)
        Note over Hub,Spoke: If S1 ever returns later, S1's old gen=1 reports are rejected as stale
    end
```

---

## 6. Hybrid Scheduling & Warm Pool Architecture

### 6.1. Hybrid Scheduling on macOS Apple Silicon Hosts
- Each Darwin host exposes `max_darwin_vms = 2` (hard invariant) plus total CPU/RAM/Disk minus reserved host capacity (`reserve_cpu_millicores`, `reserve_memory_mb`).
- Once 2 macOS VMs are leased (or when no macOS jobs are queued), surplus CPU/RAM on the same Mac Studio / Mac mini can run **Linux ARM64 microVMs** via `VZLinuxBootLoader` (`OsFamily::Linux` on `host_os == OsFamily::Darwin`), maximizing hardware ROI without violating Apple's SLA.

### 6.2. Best-Fit Bin-Packing & Pressure-Aware Scoring
1. **Hard Eligibility Filter (Inside `acr-fsm` — Formal Invariant Protected):**
   - `spoke.online == true && !spoke.draining && !spoke.pressure_paused`
   - `os_compatible(job.required_os, spoke.host_os)`
   - `job.required_labels.is_subset(&spoke.labels)`
   - `spoke.free >= job.resources` (CPU, RAM, Disk)
   - If `job.required_os == Darwin`: `active_darwin_leases(spoke) < spoke.max_darwin_vms`
   - If `job.is_untrusted_fork`: Spoke advertises hardware VM driver capability (`supports_strict_vm_isolation == true`).
2. **Deterministic Tie-Breaking / Bin-Packing Order (Inside `acr-fsm`):**
   - Primary key: Best-fit remaining RAM (`spoke.free.memory_mb - job.resources.memory_mb`) to pack tightly and leave large hosts unfragmented for heavy jobs.
   - Secondary key: Prefer non-Darwin hosts for Linux jobs (avoid consuming scarce Mac host RAM unless Linux capacity is exhausted).
   - Tertiary key: Lexicographical `SpokeId` for 100% deterministic replayability.

### 6.3. Warm Pool Strategy (v0.5)
- Spokes may maintain `N` pre-cloned APFS disks / pre-booted paused Firecracker/Cloud Hypervisor microVM memory snapshots (with **no Forge credentials injected**).
- Warm Pool slots reserve their memory/CPU footprint in `ClusterState` (or are accounted as a dedicated `WarmSlot` budget term in `BudgetConservation` + `AppleDarwinSlaLimit`) so pre-warmed Darwin VMs NEVER cause total Darwin VMs to exceed 2.
- When a lease arrives, the Spoke binds the JIT credentials via `vsock`/MMDS into the waiting warm slot and resumes execution in < 100 ms.
