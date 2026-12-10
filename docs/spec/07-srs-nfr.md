# SRS — Non-Functional Requirements (`acr`)

> **Document ID:** `ACR-SRS-NFR-001`  
> **Version:** `1.0-draft`  
> **Parent Reference:** [PRD](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/01-prd.md), [System Architecture](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/02-srs-architecture.md)

---

## 1. Performance & Resource Efficiency (`NFR-PERF`)

| ID | Metric / Requirement | Target SLA | Verification Method |
| :--- | :--- | :--- | :--- |
| `NFR-PERF-01` | **Linux MicroVM Cold Boot Latency** (Spoke receives `LaunchLease` -> runner binary executes inside Cloud Hypervisor / Firecracker microVM) | **<= 200 ms median**, **<= 250 ms p95** | Automated micro-benchmark on bare-metal KVM host with EROFS `virtiofs` + OverlayFS. |
| `NFR-PERF-02` | **macOS APFS Disk Clone Latency** (`clonefile(2)` of 50–80 GB Xcode base `.raw` image) | **<= 50 ms p99**, **0 bytes** initial copy overhead | Benchmark on Apple Silicon M-series APFS volume (`darwin_vz` test suite). |
| `NFR-PERF-03` | **Linux VMM Memory Overhead** (host RSS per microVM excluding guest RAM) | **5–15 MB RAM** | `/proc/<pid>/smaps_rollup` measurement under 50 concurrent microVMs. |
| `NFR-PERF-04` | **Spoke Daemon Idle Memory Footprint** (`acr spoke` RSS with 0 active jobs, cache idle) | **< 20 MB RSS** | Heap profiling (`dhat` / `jemalloc`) + Linux `ps`/`smem` & macOS `footprint`. |
| `NFR-PERF-05` | **Hub Scheduler Core Throughput** (`acr-fsm::ClusterState::step`) | **>= 100,000 transitions/sec** on single CPU core | `criterion` benchmark crate in `acr-fsm`. |
| `NFR-PERF-06` | **Hub Dispatch Latency** (Event queued -> WAL commit -> ML-DSA-65 lease signed & written to socket, excluding external Forge API RTT) | **<= 5 ms p99** | End-to-end synthetic Spoke harness with SQLite WAL on NVMe. |
| `NFR-PERF-07` | **ML-DSA-65 Sign/Verify Latency** (Lease & Cache capability tokens) | Sign **< 1.0 ms**, Verify **< 0.5 ms** | `criterion` benchmark in `acr-crypto`. |
| `NFR-PERF-08` | **L1 NVMe Remote Cache Throughput** (Guest -> `acr-cache` via `vsock` / `169.254.1.1`) | **>= 1.5 GB/s** sequential read, **< 1 ms p99** `FindMissingBlobs` (100 digests) | Bazel REAPI load generator + `actions/cache` benchmark. |
| `NFR-PERF-09` | **Deterministic Teardown Speed** (`destroy_fenced` VMM kill + CoW discard) | **<= 500 ms p95** | Integration chaos tests across all drivers. |

---

## 2. Reliability, Availability & Fault Tolerance (`NFR-REL`)

| ID | Requirement | Target SLA | Verification Method |
| :--- | :--- | :--- | :--- |
| `NFR-REL-01` | **Zero Split-Brain Guarantee:** No `JobId` shall ever have two simultaneously executing sandboxes across the cluster under any combination of packet loss, Spoke crash, or Hub crash. | **0 occurrences** (mathematically proven under fencing assumptions) | `everystate` TLA+ verification (`AtMostOneLeasePerJob`) + network-partition chaos tests. |
| `NFR-REL-02` | **Zero Resource Budget Leak:** Allocated + free CPU/RAM/Disk shall always equal total declared capacity on every Spoke; zero leaked zombie VMs after crashes. | **0% drift**, 100% orphan sweep on Spoke startup | `BudgetConservation` TLA+ invariant + `proptest` (500+ chaos sequences) + `SIGKILL` integration test. |
| `NFR-REL-03` | **Hub Crash Recovery (RPO / RTO):** Single-node Hub with SQLite WAL `synchronous=FULL` shall recover with zero lost committed leases. | **RPO = 0 events**, **RTO <= 5 seconds** (replay <= 1,000 WAL events from snapshot) | Automated `SIGKILL` + restart + Spoke reconciliation harness. |
| `NFR-REL-04` | **Spoke Resilience to Hub Downtime:** Spokes shall cleanly self-fence after `T_spoke_self_fence` (30s) and automatically rejoin without manual intervention when Hub returns. | **100% auto-rejoin** with jittered backoff | Fault-injection test stopping Hub for 60s and restarting. |
| `NFR-REL-05` | **L2 Cache Degradation Gracefulness:** If L2 S3 storage is unreachable, `acr-cache` shall continue serving L1 NVMe reads/writes seamlessly and buffer write-behind sync retries without failing CI jobs. | **0 job failures** caused by L2 S3 outage | Fault-injection test blocking S3 endpoint during build. |

---

## 3. Scalability Targets (`NFR-SCAL`)

| Dimension | Phase 1–2 Target (Single-Node SQLite Hub) | Phase 3 Target (HA / Postgres Hub) |
| :--- | :--- | :--- |
| **Connected Spokes per Hub** | Up to **500** physical/K8s Spokes | **5,000+** Spokes |
| **Concurrent Running Jobs** | Up to **5,000** active leases | **50,000+** active leases |
| **Job Churn Rate** | **200 jobs/sec** sustained enqueue/complete | **2,000+ jobs/sec** |
| **Simultaneous Configured Forges** | Up to **50** GitHub/Forgejo/Gitea orgs/instances | **500+** Forge instances |
| **L1 Local NVMe CAS Capacity (per Spoke)** | Up to **4 TB** (millions of chunks in `redb`) | Hardware-bound |
| **L2 Shared S3 CAS Capacity** | **100 TB+** | Object-store bound |

---

## 4. Security & Compliance (`NFR-SEC` / `NFR-COMP`)

| ID | Requirement | Standard / Verification |
| :--- | :--- | :--- |
| `NFR-SEC-01` | **Post-Quantum Transport Mandatory:** 100% of inter-node TLS connections use TLS 1.3 + Hybrid ML-KEM (`X25519MLKEM768` / `SECP256R1MLKEM768`) via `rustls >= 0.23.48` + `aws-lc-rs`. | `scripts/verify-pqc.sh` + packet capture/TLS exporter test in CI. |
| `NFR-SEC-02` | **Zero Legacy Crypto Crates:** Zero `ring`, zero `native-tls`, zero `openssl-sys < 0.9.110` anywhere in `Cargo.lock`. | `cargo tree` audit + `cargo deny` CI gate. |
| `NFR-SEC-03` | **Memory Safety & Zeroization:** Zero `unsafe` code inside `acr-fsm` and `acr-crypto` (except audited FFI boundaries in `acr-drivers` e.g. `objc2`/syscalls); all secret key/JIT buffers implement `zeroize::ZeroizeOnDrop`. | `#![forbid(unsafe_code)]` on `acr-fsm` and `acr-crypto`. |
| `NFR-SEC-04` | **Tamper-Evident Audit Trail:** All PKI enrollments, revocations, force-evictions, and cache permission denials are recorded in hash-chained BLAKE3 `audit_logs`. | Automated audit-chain integrity verification command (`acr ctl audit verify`). |
| `NFR-COMP-01` | **Apple macOS Virtualization SLA:** Never exceed 2 concurrent macOS guest VMs on any physical Apple Silicon host under any scheduling, warm-pool, or crash-recovery scenario. | Formally proven in `AcrScheduler.tla` (`AppleDarwinSlaLimit`) + hard runtime check in `acr-fsm` + hard local semaphore in `DarwinVzDriver`. |

---

## 5. Observability & Diagnostics (`NFR-OBS`)

| Pillar | Specification |
| :--- | :--- |
| **Metrics (OpenTelemetry + Prometheus)** | Exposed on `/metrics` and pushed via OTLP: `acr_jobs_queued_total`, `acr_jobs_active`, `acr_job_queue_wait_seconds` (histogram), `acr_sandbox_boot_seconds` (histogram by driver/OS), `acr_spoke_cpu_allocated_ratio`, `acr_spoke_mem_allocated_ratio`, `acr_spoke_darwin_slots_used`, `acr_spoke_psi_pressure`, `acr_leases_reclaiming_total`, `acr_cache_hits_total{tier="l1|l2",protocol="reapi|actions"}`, `acr_cache_bytes_transferred_total`, `acr_pqc_handshakes_total{kx_group}`, `acr_security_denials_total{reason}`. |
| **Distributed Tracing (OTel)** | End-to-end trace context spanning `ForgeIngest -> HubSchedule -> JitMint -> PqcSign -> SpokeReceive -> VmmBoot -> RunnerRun -> FencedTeardown -> HubComplete`. |
| **Structured Logging** | `tracing` crate emitting JSON (production) or compact human-readable (dev) logs; strict redaction filter guaranteeing JIT payloads, PATs, PEMs, and raw cache tokens are NEVER logged. |
| **Formal Trace Export** | Optional ring-buffer or WAL exporter producing `everystate conform`-compatible JSON traces directly from live/staging Hub runs for post-mortem formal validation. |

---

## 6. Portability, Packaging & Build Requirements (`NFR-PORT`)

| Target Platform | Architecture | Build Artifact | Supported Modes |
| :--- | :--- | :--- | :--- |
| **Linux** (Kernel >= 5.15, KVM + cgroups v2 + EROFS) | `x86_64`, `aarch64` | Static binary (`musl` or minimal glibc) | `hub`, `spoke` (Cloud Hypervisor, Firecracker, Incus, OCI, K8s), `cache`, `ctl`, `pki`, `image` |
| **macOS** (>= 14 Sonoma / 15 Sequoia, Apple Silicon) | `aarch64` (`apple-darwin`) | Signed native binary (with `com.apple.security.virtualization` entitlement) | `spoke` (`DarwinVzDriver` for macOS & Linux ARM64 VMs), `cache`, `ctl`, `pki`, `image` |
| **Kubernetes** (v1.28+) | `x86_64`, `aarch64` | Distroless container image containing static `acr` binary | `hub`, `spoke` (`KubeDriver`), `cache` |

- **Rust Toolchain:** Rust **2024 Edition**, Cargo Workspace `resolver = "3"`, reproducible lockfile (`Cargo.lock` committed), SLSA Level 3 provenance + dual PQC release signatures (`ML-DSA-87 + SLH-DSA`) on official release binaries.

---

## 7. Maintainability & Testability (`NFR-MAINT`)

1. **Zero-I/O Testability:** 100% of scheduling logic in `acr-fsm` runs deterministically in sub-second unit tests and 500+ case `proptest` chaos suites with zero external services, Docker, or root privileges required.
2. **Trait-Isolated Mocking:** All Forge APIs (`ForgeAdapter`), hypervisors (`SandboxDriver`), and storage engines (`CasStorageBackend`) are strictly decoupled behind async traits, enabling full Hub-to-Spoke in-memory simulation tests.
3. **Formal Model Sync Discipline:** Any PR modifying `crates/acr-fsm/src/` MUST pass both `everystate` model verification (`specs/*.tla`) and `everystate conform` trace validation against generated Rust traces.
