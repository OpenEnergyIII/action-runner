# Product Requirements Document (PRD) — Action-Runner (`acr`)

> **Document ID:** `ACR-PRD-001`  
> **Version:** `1.0-draft`  
> **Project Name:** `action-runner` (CLI binary: `acr`)  
> **Source References:** [action_runner_acr_architecture_formal_specification.md](file:///home/nhattran/Desktop/Me/action-runner/docs/action_runner_acr_architecture_formal_specification.md), [action_runner_acr_core_abstractions_cargo_blueprint.md](file:///home/nhattran/Desktop/Me/action-runner/docs/action_runner_acr_core_abstractions_cargo_blueprint.md)

---

## 1. Executive Summary & Product Vision

**Action-Runner (`acr`)** is a self-hosted, multi-forge, multi-architecture CI/CD runner orchestrator and distributed remote build cache written in **Rust (2024 Edition)** and packaged as a single static binary (`acr`).

### Vision Statement
Deliver a zero-trust, post-quantum secure, mathematically verified CI/CD orchestration platform that enables engineering teams to run ephemeral, hardware-isolated Linux, macOS Apple Silicon, and Kubernetes build workloads across GitHub, Forgejo, and Gitea with near-instant startup (<200 ms microVMs, <50 ms APFS macOS clones), minimal host overhead (<20 MB Spoke RAM), and integrated LAN-speed remote caching.

---

## 2. Problem Statement & Market Gaps

Organizations running self-hosted CI/CD infrastructure today face five compounding pain points that existing orchestrators (`GARM`, `runner-up`, `actions-runner-controller`) only partially address:

| Pain Point | Status Quo (`GARM` / `runner-up` / `ARC`) | `acr` Solution |
| :--- | :--- | :--- |
| **Forge Lock-In** | `runner-up` and `ARC` are tightly coupled to GitHub Scale Sets and `gh` CLI; `GARM` relies on external plugin binaries and partial Forgejo support. | Native multi-forge `ForgeAdapter` supporting GitHub (Scale Sets + Webhooks), GHES, Forgejo, Gitea, and future GitLab simultaneously on shared physical hosts. |
| **Virtualization Overhead & Poor macOS Support** | `runner-up` invokes full `qemu-system-*` on Linux KVM and wraps external CLIs (`tart`, `container`) on macOS; `GARM` lacks native Darwin virtualization. | Direct Rust VMM control (`Cloud Hypervisor` / `Firecracker`) on Linux + direct FFI (`objc2`) into Apple `Virtualization.framework` with APFS `clonefile(2)` + hybrid macOS/Linux ARM64 scheduling on Mac hosts. |
| **Insecure Inbound Access & Legacy Crypto** | Hub SSHes into worker nodes (`runner-up`) or uses classical TLS/SSH (ECDSA/Ed25519) vulnerable to "Harvest Now, Decrypt Later" attacks; untrusted fork PRs risk container escapes and cache poisoning. | Zero-trust outbound PQC mTLS (`rustls >= 0.23.48` + `aws-lc-rs`, Hybrid ML-KEM, ML-DSA-65/87, SLH-DSA, AES-256-GCM); no open inbound ports on Spokes; ephemeral JIT credentials; strict microVM isolation + namespace-scoped cache policies for fork PRs. |
| **Slow, Capped Cloud Caching** | GitHub Actions Cache is capped at 10 GB/repo and incurs WAN egress/latency; Bazel/sccache/BuildKit require separate caching clusters. | Built-in unified CAS (`acr-cache`) exposing both **Bazel REAPI v2 (gRPC)** and transparent **`ACTIONS_CACHE_URL` HTTP proxy** backed by L1 local NVMe (`zstd`) and L2 encrypted S3. |
| **Distributed Scheduling Bugs** | Traditional orchestrators rely only on ad-hoc unit tests, resulting in RAM/CPU oversubscription, zombie VMs after network partitions, duplicate job execution (split-brain), or Apple SLA breaches (>2 macOS VMs). | Sans-I/O deterministic scheduler (`acr-fsm`) formally verified with **TLA+ (`everystate`)** and continuously validated via property-based fuzzing (`proptest`) + trace conformance (`everystate conform`). |

---

## 3. Target Personas & User Journeys

### P1 — Platform / DevOps Infrastructure Engineer (Primary Operator)
- **Goals:** Consolidate heterogeneous bare-metal Linux servers, Mac mini/Studio Apple Silicon racks, and Kubernetes clusters under one lightweight binary; eliminate inbound firewall rules and SSH keys; operate mixed GitHub + internal Forgejo pipelines.
- **Key Workflows:** Initialize PQC PKI, deploy `acr hub`, enroll Linux/macOS/K8s Spokes with TOML configs, monitor utilization via OpenTelemetry/Prometheus, drain/upgrade nodes with zero job loss.

### P2 — Security & Compliance Architect
- **Goals:** Enforce NSA/CNSA 2.0 & Rust Foundation Post-Quantum readiness across CI transport and artifacts; isolate untrusted public fork Pull Requests in hardware VMs; prevent cache poisoning of protected branches (`main`, `release/*`); ensure zero long-lived Forge PATs/App keys exist on worker nodes; guarantee strict Apple macOS virtualization SLA compliance (<= 2 concurrent Darwin VMs/host).
- **Key Workflows:** Audit PQC dependency gates (`verify-pqc.sh`), inspect ML-DSA image/lease signatures, verify isolated cache policies, review formal verification CI reports.

### P3 — Application / Mobile / Systems Developer (End Consumer)
- **Goals:** Fast CI feedback loops for Rust, C++, Bazel, Docker, and Xcode/iOS builds without modifying existing GitHub/Forgejo workflow YAML files.
- **Key Workflows:** Push commits or open PRs targeting standard labels (e.g., `runs-on: [macos-15, xcode-16]` or `runs-on: [linux-x64, rust]`); automatically benefit from sub-second sandbox boot and LAN-speed `actions/cache@v4` / `sccache` / Bazel remote cache.

### P4 — Core `acr` Maintainer / Distributed Systems Engineer
- **Goals:** Evolve scheduler policies, drivers, and forge integrations without introducing split-brain, budget leaks, or PQC regressions.
- **Key Workflows:** Update TLA+ specs (`specs/*.tla`), run `everystate` model checks, run `proptest` + `everystate conform` trace conformance tests, enforce `verify-pqc.sh` on every PR.

---

## 4. Product Scope & Phased Roadmap

### 4.1. Phase 1 — MVP (`v0.1` — Verified Core & PQC Foundation)
- **Single binary `acr`** with modes: `acr hub`, `acr spoke`, `acr ctl`, `acr pki`.
- **Verified Sans-I/O Core (`acr-fsm`):** Best-fit bin-packing (CPU/RAM/Disk), OS compatibility (including Linux ARM64 guests on Darwin hosts), label matching, Apple <=2 Darwin VM SLA, lease fencing (`PendingAck` / `Active` / `Reclaiming`), drain mode, timeout fencing.
- **Formal Verification Engine:** `everystate` verification of `AcrScheduler.tla`, `proptest` chaos harness, and `everystate conform` CI gate.
- **PQC Security Layer (`acr-crypto`):** `rustls >= 0.23.48` + `aws-lc-rs` (`prefer-post-quantum`, Hybrid ML-KEM), zero `ring`/`native-tls`, ML-DSA-65 Lease & Cache Capability Tokens, AES-256-GCM at-rest secret encryption, `verify-pqc.sh` CI gate.
- **Hub Persistence:** Single-node SQLite WAL event log + state snapshots for crash-safe lease recovery.
- **Forges:** GitHub Actions (Runner Scale Sets + JIT config) & Forgejo/Gitea ephemeral runner registration.
- **Drivers (Initial Pair):** Linux `CloudHypervisorDriver` (with EROFS/virtiofs + OverlayFS) and macOS `DarwinVzDriver` (`objc2` + `Virtualization.framework` + APFS `clonefile`).

### 4.2. Phase 2 — Production Hardening & Integrated Remote Cache (`v0.5` — `v1.0`)
- **Unified Remote Cache (`acr-cache`):** L1 NVMe CAS (`zstd` + W-TinyLFU/LRU) + L2 S3-compatible async write-behind (AES-256-GCM), exposing both **Bazel REAPI v2 gRPC** and transparent **`ACTIONS_CACHE_URL` / `ACTIONS_RESULTS_URL` HTTP proxy**, with ML-DSA branch-scoped anti-poisoning enforcement.
- **Additional Drivers:** `FirecrackerDriver`, `IncusDriver`, `KubeDriver` (`kube-rs` with `kata`/`gvisor` `runtimeClassName` for untrusted fork PRs), and Linux ARM64 VMs on macOS via `VZLinuxBootLoader`.
- **GitHub Webhook Mode:** Support Webhook + Ephemeral JIT Config alongside Scale Sets.
- **Dual-Signature Supply Chain Verification:** `ML-DSA-87 + SLH-DSA` signature verification for base VM images and EROFS toolchain bundles; built-in PQC toolchain downloader for macOS/Windows.
- **Warm Pool & Snapshot CoW:** Pre-warmed microVM snapshots / APFS clones for sub-100 ms cold starts while preserving TLA+ budget & Apple SLA invariants.
- **Observability & Operations:** OpenTelemetry traces/metrics/logs, Prometheus scrape endpoints, live TOML config reload, `acr ctl` cluster inspection & force-evict commands, expanded TLA+ specs (`AcrCrashRecovery`, `AcrCacheIsolation`, `AcrPkiRotation`).

### 4.3. Phase 3 — Enterprise Scale & Ecosystem Expansion (`v1.5+`)
- **Additional Forges:** GitLab Runner adapter.
- **Hub High Availability:** Active-Standby / Raft or PostgreSQL-backed Multi-Hub control plane.
- **Windows Hyper-V / Bare-Metal Spoke Support** (optional, subject to product prioritization).
- **Web Admin Dashboard / Read-Only UI** & RBAC / Multi-tenant organization isolation.
- **Custom External Driver Protocol** (opt-in IPC/gRPC escape hatch for bespoke private clouds).

### 4.4. Explicit Non-Goals (Out of Scope for v1.0)
- Persistent/reusable non-ephemeral runners (all sandboxes are strictly single-job ephemeral and destroyed on completion).
- Hosting Git repositories or replacing GitHub/Forgejo workflow engines (YAML parsing/DAG evaluation remains on the Forge).
- Supporting legacy/weak cryptography (`ring`, `native-tls`, SHA-1, AES-128, TLS < 1.3 on internal links).
- Requiring inbound SSH or public IP addresses on Spoke worker machines.

---

## 5. Core Feature Summary Matrix

| Domain | Feature | Priority | Target Release |
| :--- | :--- | :--- | :--- |
| **Orchestration** | Hub-and-Spoke zero-trust outbound PQC mTLS streaming | P0 | v0.1 |
| **Orchestration** | Dynamic best-fit bin-packing (CPU/RAM/Disk + labels + OS) | P0 | v0.1 |
| **Orchestration** | Hybrid macOS host scheduling (<=2 Darwin VMs + surplus Linux ARM64 VMs) | P0 | v0.1 / v0.5 |
| **Orchestration** | Graceful Spoke draining & fenced teardown on cancel/disconnect | P0 | v0.1 |
| **Orchestration** | Pre-warmed snapshot/clone Warm Pool | P1 | v0.5 |
| **Forges** | GitHub Runner Scale Sets + Ephemeral JIT config | P0 | v0.1 |
| **Forges** | Forgejo / Gitea native ephemeral runner adapter | P0 | v0.1 |
| **Forges** | GitHub Webhook + JIT fallback mode | P1 | v0.5 |
| **Forges** | GitLab CI executor adapter | P2 | v1.5 |
| **Sandboxes** | Linux Cloud Hypervisor / Firecracker + EROFS `virtiofs` + OverlayFS/CoW | P0 | v0.1 |
| **Sandboxes** | macOS Apple `Virtualization.framework` (`objc2`) + APFS `clonefile(2)` | P0 | v0.1 |
| **Sandboxes** | Linux Incus Unix socket & OCI rootless (`cgroups v2`) | P1 | v0.5 |
| **Sandboxes** | Kubernetes (`kube-rs`) with Kata/gVisor runtimeClass for fork PRs | P1 | v0.5 |
| **Security/PQC** | Hybrid ML-KEM TLS 1.3 (`rustls >= 0.23.48` + `aws-lc-rs`), zero `ring` | P0 | v0.1 |
| **Security/PQC** | Internal PKI + ML-DSA-65 signed Lease & Cache Capability Tokens | P0 | v0.1 |
| **Security/PQC** | Dual-signature (`ML-DSA-87 + SLH-DSA`) base image & toolchain verification | P1 | v0.5 |
| **Security/PQC** | Untrusted fork PR strict VM isolation + cache write isolation | P0 | v0.1 |
| **Caching** | Unified CAS L1 NVMe (`zstd`, W-TinyLFU) + L2 S3 (AES-256-GCM) | P1 | v0.5 |
| **Caching** | Bazel REAPI v2 gRPC (`CAS`, `ActionCache`, `ByteStream`) | P1 | v0.5 |
| **Caching** | Transparent `ACTIONS_CACHE_URL` & `ACTIONS_RESULTS_URL` proxy | P1 | v0.5 |
| **Verification** | TLA+ Formal Specification Suite verified by `everystate` | P0 | v0.1 |
| **Verification** | `proptest` chaos suite + `everystate conform` trace verification | P0 | v0.1 |

---

## 6. Success Metrics & KPIs

| Metric Category | KPI | Target |
| :--- | :--- | :--- |
| **Startup Speed** | Linux microVM cold boot time (lease receipt -> runner started) | **< 200 ms** (p95 < 250 ms) |
| **Startup Speed** | macOS APFS `clonefile(2)` disk clone time (50–80 GB Xcode image) | **< 50 ms**, 0 extra initial bytes |
| **Resource Efficiency** | `acr spoke` daemon idle resident memory (RSS) | **< 20 MB** |
| **Resource Efficiency** | Linux VMM process overhead per microVM | **5–15 MB RAM** |
| **Scheduler Throughput** | `acr-fsm` deterministic state transitions | **> 100,000 transitions/sec** (single-core) |
| **Scheduling Latency** | Hub event ingest -> signed lease dispatch | **< 5 ms** (p99, excluding external Forge JIT RTT) |
| **Correctness** | TLA+ Safety Invariants & Liveness Properties passing in CI | **100% (0 violations)** across all PRs |
| **Correctness** | Split-brain duplicate executions, budget leaks, Apple SLA violations in production | **0** |
| **Security Compliance** | PQC dependency audit (`verify-pqc.sh`, zero `ring`/`native-tls`) | **100% pass** on every build |
| **Cache Performance** | L1 NVMe CAS read throughput via `vsock`/link-local | **>= 1.5 GB/s** (hardware-bound) |

---

## 7. Constraints, Compliance & Key Risks

### Constraints
1. **Apple macOS Software License Agreement (SLA):** macOS guest virtual machines running on Apple-branded hardware are strictly capped at **2 concurrent Darwin VM instances per physical Mac host**. `acr` enforces this mathematically in TLA+ (`AppleDarwinSlaLimit`), in Rust (`APPLE_MAX_DARWIN_VMS = 2`), and at the driver layer.
2. **Rust Foundation & NSA Post-Quantum Mandate:** Mandatory `rustls >= 0.23.48` with `aws-lc-rs` and `prefer-post-quantum`; hard prohibition on `ring` and `native-tls`; FIPS 203 (ML-KEM), FIPS 204 (ML-DSA), FIPS 205 (SLH-DSA), and AES-256-GCM / BLAKE3 / SHA-384 for >= 128-bit post-quantum security margin.
3. **macOS Cargo Transport Limitation:** `cargo` does not yet enable PQC by default on macOS/Windows; toolchain downloads for Spoke images must use `acr`'s internal PQC-enforced downloader + dual-signature verification.

### Key Risks & Mitigations
| Risk | Impact | Mitigation |
| :--- | :--- | :--- |
| **X.509 ML-DSA certificate interoperability in `rustls-webpki` / `rcgen`** | High — could block mTLS handshake if OIDs or unstable features shift. | Adopt Crypto-Agile PKI: guarantee PQC key exchange (`X25519MLKEM768`) at TLS 1.3 + ML-DSA-65 mutual node attestation/lease signing at application layer; enable native X.509 ML-DSA certs behind feature flag as `aws-lc-rs`/`webpki` stabilizes. |
| **Permanent Spoke hardware death leaving leases stuck in `Reclaiming`** | High — stalls queued jobs forever (found in initial TLA+ draft). | Add Spoke-side heartbeat watchdog (self-kill VMs after `T_fence`) paired with Hub-side lease fencing timeout + operator `acr ctl spoke evict --force`, modeled in upgraded `AcrScheduler.tla`. |
| **Spec-to-code drift between TLA+ and `acr-fsm`** | Medium-High — invalidates formal proof guarantees. | Enforce atomic 1-to-1 transitions + automated `proptest` + `everystate conform` trace checking on every commit in CI. |
| **Untrusted Fork PR escaping guest network to reach internal LAN/Hub** | Critical — lateral movement into private infrastructure. | Enforce hardware VM isolation (`strict_vm_isolation = true`) + guest egress firewall denying RFC1918/internal subnets (only Forge API & `169.254.1.1:9092` cache proxy allowed). |
