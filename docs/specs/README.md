# Action-Runner (`acr`) — Specification Suite Index (`v2.0`)

> **Project:** `action-runner` (`acr`) — Blood-Native, Zero-Third-Party-Dependency, Formally Verified CI/CD Runner Orchestrator for Home Servers, Mac minis, Bare Metal & Kubernetes  
> **Version:** `2.0` (Re-architected from User Needs Backwards: GitHub as Console, N-Node Home Clusters, Blood `v0.0.30` + Audited AWS-LC, Unified `SandboxDriver`, Built-in `verify` Model Checking, Multi-IaC Distribution)

---

## 1. Specification Documents

| # | Document | Doc ID | Scope |
| :--- | :--- | :--- | :--- |
| 01 | [Product Requirements Document (PRD)](./01-prd.md) | `ACR-PRD-002` | User-first vision (1..N home servers + Mac mini), GitHub-as-console, LAN/Tailscale/Cloudflare One UX, multi-IaC packaging (Container/Ansible/OpenTofu/Terraform/Pulumi/K8s), roadmap & KPIs. |
| 02 | [SRS — System & Software Architecture](./02-srs-architecture.md) | `ACR-SRS-ARCH-002` | Blood workspace DAG & capability boundaries (`caps: []` Sans-I/O core), Solo vs Mesh Hub/Spoke topology, Unified `SandboxDriver` trait + Unix-socket plugin protocol, Mac mini & Linux driver matrix, Rust contingency gate. |
| 03 | [SRS — Database & Persistence Design](./03-srs-database.md) | `ACR-SRS-DB-002` | Hub SQLite WAL (`pkg/bsqlite` + `pkg/sql`) event log & materialized state DDL, Spoke local crash ledger, L1 NVMe CAS + L2 encrypted S3 cache layout. |
| 04 | [SRS — Networking & Transport Design](./04-srs-networking.md) | `ACR-SRS-NET-002` | Zero-inbound outbound HTTP/2 over TLS 1.3 (`pkg/tls/awslc`) with `5s` heartbeats across Local LAN, Tailscale, and Cloudflare One (WARP / `cloudflared`), self-fencing timing contract, strict `nftables`/user-space guest egress isolation. |
| 05 | [SRS — Security, Crypto & PQC Evolution](./05-srs-security-pqc.md) | `ACR-SRS-SEC-002` | Threat model, audited AWS-LC static linkage (`tls.awslc` / `crypto.awslc`), Dual-Layer channel-bound node auth & signed capability tokens, PQC (`X25519MLKEM768` + `ML-DSA`) upgrade path, untrusted fork isolation, supply-chain signing. |
| 06 | [SRS — Functional Requirements, Use Cases & CLI](./06-srs-functional-use-cases.md) | `ACR-SRS-FUNC-002` | Full `FR-*` catalog, 14 structured Use Cases (`UC-01`–`UC-14`), CLI command tree (`acr up/hub/spoke/ctl/pki/doctor/verify`), canonical `acr.toml` schema, IaC parity contract. |
| 07 | [SRS — Non-Functional Requirements](./07-srs-nfr.md) | `ACR-SRS-NFR-002` | Quantified SLAs (`<20 MB` Spoke RSS, `<30 MB` Hub RSS on `1c/1G` VM, `<150 ms` Firecracker boot, `<50 ms` APFS clone, `0` split-brain), portability (`linux-x64`, `linux-arm64`, `macos-arm64`), observability & testability. |
| 08 | [Formal Verification Engine (`pkg/verify` + TLA+ Cross-Check)](./08-tla-formal-verification-engine.md) | `ACR-SRS-VER-002` | Native in-language model checking via Blood `pkg/verify` (`Spec.explore`, `Spec.liveness`, `Spec.conform`, `verify.property`, `std.tasks.Tasks.Deterministic`) eliminating spec-to-code drift, plus optional TLA+ cross-check. |
| 09 | [Architecture Decision Log (`ADR-001`..`ADR-008`)](./09-open-questions.md) | `ACR-DEC-002` | Resolved foundational decisions (Blood vs Assembly, Day-1 TLS/musl spike findings, Mac mini + Linux driver pair, Virtax license boundary, OpenShell integration, IaC matrix) and remaining v0.2+ open questions. |
| 10 | [SRS — AI-Agent Policy Mediation & OpenShell Layer](./10-srs-agent-policy-openshell.md) | `ACR-SRS-POL-002` | Two-mode AI-agent isolation (`packages/acr_policy` `caps: []` L7 secret mediation + live host proxy, `proxy_only` nftables egress fence, and first-class `OpenShellDriver` policy compilation) with formal TLA+/fuzz/sim/E2E proofs. |

---

## 2. End-to-End Traceability Matrix

| User Need / Invariant | Functional Reqs | Architecture / Net / Sec / IaC | NFR Target | Formal Proof (`pkg/verify`) |
| :--- | :--- | :--- | :--- | :--- |
| **5-Min Home-Server / Mac mini Setup** | `FR-UX-01/02/03`, `FR-IAC-01..05` | Single binary (`acr up` Solo / `acr hub` + `acr spoke` Mesh), GitHub Scale Sets (0 inbound ports), Container / Ansible / OpenTofu / Terraform / Pulumi / K8s | `NFR-PORT-01`, `NFR-PERF-04` | Deterministic config & startup tests |
| **Works on LAN / Tailscale / Cloudflare One** | `FR-NET-01/02`, `FR-HUB-04` | Outbound HTTP/2 + TLS 1.3 (`tls.awslc`) + `5s` heartbeat (`<100s` CF timeout), 0 VPN SDK bloat | `NFR-REL-04`, `NFR-PERF-06` | `std.tasks.Tasks.Deterministic` partition sim |
| **Zero Split-Brain & Safe Reclaim** | `FR-HUB-02/03`, `FR-SCH-06/08`, `FR-SPK-03` | Hub SQLite WAL-before-dispatch, monotonic `generation`, Spoke `30s` self-fence vs Hub `45s` force-reclaim | `NFR-REL-01/03/04` | `AtMostOneLeasePerJob`, `NoPhysicalSplitBrain` |
| **Exact Resource Conservation & Apple SLA** | `FR-SCH-01/02/03/05/09/10` | `acr_core` (`caps: []`), best-fit bin-packing, `DarwinVzDriver` APFS `clonefile`, `<= 2` Darwin VMs + surplus Linux ARM64 | `NFR-REL-02`, `NFR-COMP-01`, `NFR-PERF-02` | `BudgetConservation`, `AppleDarwinSlaLimit` |
| **Pluggable Sandbox Layer & Fork Safety** | `FR-DRV-01..07`, `FR-SCH-11` | Unified `SandboxDriver` trait (`firecracker`/`bloodvm`, `darwin_vz`, `oci`, `incus`, `systemd_nspawn`, `openshell`, `cloud_hypervisor`, `kube`, plugin) + `nftables` RFC1918 egress drop | `NFR-SEC-04`, `NFR-PERF-01` | `UntrustedForkHardwareIsolation`, `ProtectedBranchNeverPoisoned` |
| **Zero 3rd-Party Deps & Audited Crypto** | `FR-SEC-01..04`, `FR-HUB-04` | Blood `std` + first-party `pkg` only; statically linked audited AWS-LC (`tls.awslc` + `crypto.awslc`); PQC upgrade path | `NFR-SEC-01/02/03` | Capability manifest (`caps: []`) + CI audit |
| **AI-Agent L7 Policy & Zero-Secret Sandbox** | `ACR-SRS-POL-002` (`P1`–`P7`) | `acr_policy` (`caps: []`), host-side `PolicyProxyHandler`, `nftables --proxy-only`, `OpenShellDriver` YAML compiler | `0` raw secret in guest, `<5 MB` proxy overhead | `AcrAgentPolicy.tla` (4 mutants) + `pkg/verify` behavioral proof |
