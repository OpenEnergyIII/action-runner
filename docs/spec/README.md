# Action-Runner (`acr`) — Complete Specification Suite Index

> **Project:** `action-runner` (`acr`) — Rust 2024 Multi-Forge, Post-Quantum, Formally Verified CI/CD Runner Orchestrator & Remote Build Cache  
> **Derived From:**
> - [action_runner_acr_architecture_formal_specification.md](file:///home/nhattran/Desktop/Me/action-runner/docs/action_runner_acr_architecture_formal_specification.md)
> - [action_runner_acr_core_abstractions_cargo_blueprint.md](file:///home/nhattran/Desktop/Me/action-runner/docs/action_runner_acr_core_abstractions_cargo_blueprint.md)

---

## 1. Specification Documents

| # | Document | Doc ID | Scope |
| :--- | :--- | :--- | :--- |
| 01 | [Product Requirements Document (PRD)](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/01-prd.md) | `ACR-PRD-001` | Vision, problem statement, competitive matrix (GARM / runner-up / ARC), personas, phased roadmap (v0.1 / v1.0 / v1.5), feature matrix, KPIs, constraints & risks. |
| 02 | [SRS — System & Software Architecture](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/02-srs-architecture.md) | `ACR-SRS-ARCH-001` | Functional Core / Imperative Shell, deployment topology, Cargo workspace DAG, HubReactor, SpokeAgent, Drivers, Forges, Cache, sequence diagrams, hybrid macOS/Linux scheduling & warm pools. |
| 03 | [SRS — Database & Persistence Design](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/03-srs-database.md) | `ACR-SRS-DB-001` | Hub SQLite WAL + Event Sourcing DDL & ER diagram, crash recovery & retention, Spoke local crash ledger (`redb`), L1 NVMe CAS index (`redb`) + L2 encrypted S3 layout. |
| 04 | [SRS — Networking & Transport Design](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/04-srs-networking.md) | `ACR-SRS-NET-001` | Zero-trust outbound PQC mTLS (gRPC/H2 & QUIC), Protobuf control stream, heartbeat/self-fencing timing contract, guest VM egress isolation (`vsock`/netns/nftables/macOS `smoltcp`/K8s NetworkPolicy), port matrix. |
| 05 | [SRS — Security & Post-Quantum Cryptography](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/05-srs-security-pqc.md) | `ACR-SRS-SEC-001` | STRIDE + Quantum/CI threat model, FIPS 203/204/205 & AES-256-GCM matrix, Crypto-Agile PKI & enrollment/rotation, hardened ML-DSA-65 Lease/Cache Token spec, dual-sig image verification, CI PQC gate. |
| 06 | [SRS — Functional Requirements, Use Cases & CLI](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/06-srs-functional-use-cases.md) | `ACR-SRS-FUNC-001` | Complete `FR-*` catalog, 14 structured Use Cases (`UC-01`–`UC-14`), CLI command tree (`acr hub/spoke/cache/pki/image/ctl/verify`), Hub TOML config schema. |
| 07 | [SRS — Non-Functional Requirements](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/07-srs-nfr.md) | `ACR-SRS-NFR-001` | Quantified SLAs for latency, memory (<20 MB Spoke RSS, <200 ms VM boot, <50 ms APFS clone), RPO/RTO, scalability, compliance, OpenTelemetry observability, portability & testability. |
| 08 | [TLA+ Formal Verification Engine & Trace Conformance](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/08-tla-formal-verification-engine.md) | `ACR-SRS-TLA-001` | 5-stage `everystate` verification architecture, audit of 6 critical draft gaps, upgraded 4-module TLA+ suite (`AcrScheduler`, `AcrCacheIsolation`, `AcrCrashRecovery`, `AcrPkiRotation`), atomic step trace conformance & CI pipeline. |
| 09 | [Open Clarifying Questions & Decision Log](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/09-open-questions.md) | `ACR-DEC-001` | 15 targeted product, architecture, HA, virtualization, security/PQC, and formal verification questions awaiting stakeholder decisions. |

---

## 2. End-to-End Traceability Matrix

| PRD Goal / Constraint | Functional Reqs | Architecture / DB / Net / Sec Spec | NFR Target | Formal Verification Proof |
| :--- | :--- | :--- | :--- | :--- |
| **Zero Split-Brain & Safe Reclaim** | `FR-HUB-02/03`, `FR-SCH-06/08`, `FR-SPK-03` | Hub WAL-before-dispatch, monotonic `generation`, Spoke 30s self-fence vs Hub 45s force-reclaim | `NFR-REL-01/03/04` | `AcrScheduler.tla`: `AtMostOneLeasePerJob`, `NoPhysicalSplitBrain`, `AllReclaimingEventuallyCleaned`; `AcrCrashRecovery.tla` |
| **Exact Resource Conservation** | `FR-SCH-01/02/09/10/12` | `ClusterState` best-fit bin-packing, `leases` DB checks, `Minting` failure rollback | `NFR-REL-02`, `NFR-PERF-05` | `AcrScheduler.tla`: `BudgetConservation` + `proptest` + `everystate conform` |
| **Apple macOS SLA (<= 2 VMs)** | `FR-SCH-03/05`, `FR-DRV-02` | `DarwinVzDriver` (`objc2` + APFS `clonefile`), hybrid Linux ARM64 surplus scheduling | `NFR-COMP-01`, `NFR-PERF-02` | `AcrScheduler.tla`: `AppleDarwinSlaLimit` (logical + physical VMs) |
| **Post-Quantum Ready (CNSA 2.0)** | `FR-HUB-04`, `FR-SEC-01/02/03/04` | `rustls >= 0.23.48` + `aws-lc-rs`, Hybrid ML-KEM, ML-DSA-65 tokens, ML-DSA-87+SLH-DSA images, zero `ring` | `NFR-SEC-01/02/03`, `NFR-PERF-07` | `AcrPkiRotation.tla` + `scripts/verify-pqc.sh` + `cargo deny` |
| **Untrusted Fork PR Containment** | `FR-SCH-11`, `FR-DRV-01/04`, `FR-CAC-04` | Mandatory hardware VM (`strict_vm_isolation`), RFC1918/LAN egress firewall, isolated cache namespace | `NFR-SEC-04` | `AcrScheduler.tla`: `UntrustedForkHardwareIsolation`; `AcrCacheIsolation.tla`: `ProtectedBranchNeverPoisoned` |
| **Fast Ephemeral Execution & Cache** | `FR-DRV-01/02`, `FR-CAC-01/02/03` | Cloud Hypervisor EROFS/`virtiofs` + OverlayFS, APFS `clonefile`, L1 NVMe `zstd` + L2 S3 AES-256-GCM | `NFR-PERF-01/02/03/04/08/09` | Performance & chaos benchmark gates |

---

## 3. Critical Engineering Gaps Identified & Resolved from Initial Drafts

1. **`ScheduleTick` Batching vs TLA+ Single-Step Conformance Mismatch:** Fixed by adopting atomic single-step `AssignNextJob` trace emission so `everystate conform` validates multi-job scheduling ticks cleanly.
2. **Permanent Spoke Hardware Failure Deadlock:** Resolved by coupling Spoke autonomous self-fencing (`T_spoke_self_fence = 30s`) with Hub `ForceReclaimFencedLease` (`T_hub_force_reclaim = 45s`) and proving `NoPhysicalSplitBrain` over separate `leases` + `physicalVms` state variables.
3. **Missing Async Forge JIT Minting & Pre-Boot Failure Rollback:** Added `LeasePhase::Minting`, `ForgeJitMintFailed`, and `LeaseBootFailed` to prevent leaked budgets on Forge API outages or corrupt images.
4. **Cache Namespace Prefix Bug & Missing Token Expiry:** Fixed PR cache read/write namespace mismatch (`isolated/<repo>/<head_scope>`), added `jti`, `hub_key_id`, `repo_scope`, `issued_at_s`, and `expires_at_s` to `PqcLeaseClaimsV1`, and proved anti-poisoning in `AcrCacheIsolation.tla`.
5. **Server-Side Classical KEX Fallback & Re-Registration Budget Overwrite:** Removed classical `X25519` fallback when `require_hybrid_kem = true`, introduced Dual-Layer Crypto-Agile ML-DSA channel binding for X.509 transition safety, and protected `UpdateSpokeCapacity` against overwriting active lease allocations.
6. **Guest Network Egress Isolation Gap on Linux & macOS:** Specified per-VM `netns`/`nftables` egress policies on Linux and user-space `VZFileHandleNetworkDeviceAttachment` (`smoltcp`) filtering on macOS for untrusted fork PRs.
