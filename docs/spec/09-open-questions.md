# Product & Architecture Clarifying Questions (Decision Log) — `acr`

> **Document ID:** `ACR-DEC-001`  
> **Status:** `Awaiting Product Owner / Architect Input`  
> **Purpose:** Resolve product scope, operational trade-offs, HA/database choices, networking defaults, PQC PKI interoperability, and formal verification scope before freezing ADRs and scaffolding the Cargo workspace.

---

## Group A — Product Positioning, Target Users & MVP Scope

### Q1. Primary Deployment Persona & Business Model
Who is the initial v0.1–v1.0 target user, and is `acr` an open-source self-hosted tool, an internal engineering platform, or an enterprise commercial product (open-core)?
- **Option A (Recommended for v0.1):** Open-source self-hosted infrastructure tool (single-org/homelab/engineering team first, zero licensing friction).
- **Option B:** Multi-tenant SaaS / Enterprise platform from day 1 (requires strict tenant RBAC, billing/quotas, multi-tenant Hub DB schemas, and web UI early).

### Q2. MVP Driver & Forge Priority Order
The docs span 4+ Forges (GitHub Scale Sets, GitHub Webhook, Forgejo/Gitea, GitLab) and 5+ Sandbox Drivers (Cloud Hypervisor, Firecracker, Apple VZ, Incus, Rootless OCI, K8s). Which **exact pair** must work end-to-end first in Milestone 1 (`v0.1`)?
- **Option A (Recommended):** `GitHub Scale Sets` + `Forgejo` paired with `CloudHypervisorDriver` (Linux) + `DarwinVzDriver` (macOS Apple Silicon).
- **Option B:** Linux-first (`GitHub Scale Sets` + `CloudHypervisorDriver` / `FirecrackerDriver`), deferring macOS `DarwinVzDriver` to `v0.2`.
- **Option C:** Kubernetes-first (`KubeDriver` + `CloudHypervisorDriver`), deferring bare-metal macOS.

### Q3. Management UX: CLI-Only vs Web Dashboard
Should `v1.0` stay strictly **CLI + OpenTelemetry/Grafana dashboards** (`acr ctl` + Prometheus), or do you also need a built-in **Web Admin UI** (live job logs, Spoke capacity visualization, drain/cancel buttons)?
- **Option A (Recommended for v0.1–v1.0):** Strictly CLI (`acr ctl`) + Prometheus/Grafana templates; add optional embedded Web UI in `v1.5`.
- **Option B:** Build a lightweight embedded read-only Web Dashboard in `v1.0`.

---

## Group B — Hub High Availability, Database & Scale

### Q4. Hub High Availability (HA) Requirement for v1.0
Is a **single-node Hub with SQLite WAL (`synchronous=FULL`)** sufficient for `v1.0` (with Spokes self-fencing and auto-rejoining on Hub restart in <5s), or do you require **Active-Standby / Multi-Hub HA** right away?
- **Option A (Recommended for v1.0):** Single-node SQLite WAL (zero external DB dependencies, <5s crash recovery, simplest deployment); abstract `acr-store` behind a `StateStore` trait so PostgreSQL/Raft HA plugs in cleanly in `v1.5`.
- **Option B:** Require PostgreSQL 16+ with leader election (`pg_advisory_lock`) in `v1.0`.
- **Option C:** Embedded Raft consensus (`openraft`) across 3 Hub nodes in `v1.0` (significantly increases TLA+ & operational complexity).

### Q5. Job Resource Profile Mapping (Forge Labels -> CPU / RAM / Disk)
GitHub Actions and Forgejo workflows specify string labels (`runs-on: [linux-x64, rust-large]`), not explicit CPU/RAM numbers. How should `acr` map Forge jobs to `ResourceSpec { cpu_millicores, memory_mb, disk_mb }`?
- **Option A (Recommended):** Declarative label-to-profile rules in `hub.toml` (e.g., `size:small = 2c/4G/20G`, `size:large = 8c/16G/80G`) with sensible OS defaults when no size label is present.
- **Option B:** Dynamic historical sizing (auto-inferring resource requirements from past runs of the same workflow job).

---

## Group C — Virtualization, Warm Pools & Networking

### Q6. Linux MicroVM Default: Cloud Hypervisor vs Firecracker
Both `CloudHypervisorDriver` and `FirecrackerDriver` are listed. Which should be the **primary reference Linux driver**?
- **Option A (Recommended):** **Cloud Hypervisor** first — native `virtiofs` support (essential for the zero-copy shared RO EROFS/SquashFS toolchain mount design!), better `aarch64` & hotplug support, ~150 ms boot. Add Firecracker later if needed (note: Firecracker lacks upstream `virtiofs` and requires block devices instead).
- **Option B:** **Firecracker** first (using RO block device + sparse RW ext4 instead of `virtiofs`).

### Q7. Untrusted Fork PR Egress & macOS Guest Network Filtering
How strict should guest egress filtering be by default?
- **Option A (Recommended):** Deny RFC1918, ULA, link-local/cloud metadata (`169.254.169.254`), sibling VMs, and Hub IP by default; allow outbound HTTPS/DNS to public Internet + `169.254.1.1:9092` cache proxy; allow optional enterprise domain/CIDR allowlist. For untrusted fork PRs on macOS, enforce user-space `VZFileHandleNetworkDeviceAttachment` (`smoltcp` filter) instead of raw `VZNATNetworkDeviceAttachment`.
- **Option B:** Full default-deny egress except an explicit admin-configured allowlist (air-gapped / regulated enterprise mode).

### Q8. Transport Protocol Default: gRPC/HTTP2 vs QUIC
Should `v0.1` implement **gRPC over HTTP/2 (`tonic` + `rustls`)** first and add **QUIC (`quinn`)** in `v0.5`, or build both simultaneously?
- **Option A (Recommended):** gRPC/HTTP2 first (ubiquitous corporate proxy/firewall traversal, native `tonic` codegen), adding QUIC (`quinn` with `rustls-aws-lc-rs`) as an opt-in transport in `v0.5`.
- **Option B:** QUIC-first as the primary Hub ↔ Spoke transport.

### Q9. Warm Pool Behavior on macOS vs Linux
Since Apple's SLA caps a physical Mac at **2 concurrent Darwin VMs total**, pre-warming 1 idle macOS VM consumes 50% of that host's macOS capacity!
- **Question:** For macOS, should "Warm Pool" mean **(A) Pre-cloned APFS `.raw` disk images + ready metadata (<50 ms boot, 0 active VZ slots consumed)**, or **(B) Suspended/Paused live VZ VM snapshots** (which count against the 2-VM Apple SLA)?
- **Recommended:** **Option A** for macOS (APFS `clonefile` is already <50 ms without burning SLA slots!), and optional paused-memory snapshot warm pools for Linux KVM microVMs.

---

## Group D — Security, PQC & Remote Caching

### Q10. PQC X.509 Certificates vs Dual-Layer ML-DSA Attestation
Since `rustls 0.23.48` + `aws-lc-rs` natively supports Hybrid ML-KEM (`X25519MLKEM768`), while pure ML-DSA X.509 WebPKI support across `rcgen`/`rustls-webpki` is still stabilizing:
- **Question:** Do you approve our **Crypto-Agile Dual-Layer approach** (Hybrid ML-KEM TLS 1.3 + mandatory application-layer ML-DSA-65 mutual attestation bound to TLS exporter secret, with native X.509 ML-DSA enabled as soon as `aws-lc-rs`/`webpki` stabilizes), OR do you require pure ML-DSA X.509 certificates exclusively on day 1 (potentially requiring custom `ClientCertVerifier`/`ServerCertVerifier` in `acr-crypto`)?
- **Recommended:** **Dual-Layer Crypto-Agile** (ships immediately with full quantum-resistant key exchange AND quantum-resistant node auth, zero fragile TLS hacks, seamless upgrade to X.509 ML-DSA).

### Q11. Remote Cache Behavior for External Fork PRs & Cross-Repo Deduplication
1. Should untrusted external Fork PRs have **read-only access to `main` + isolated PR write namespace (`isolated/<repo>/fork/<pr>`)**, OR **strictly read-only (no cache writes at all)** to avoid L1/L2 storage DoS from spam PRs?
2. Should L2 S3 blobs be strictly isolated per-namespace (with AAD binding — maximum security, zero cross-repo oracle leakage) or allow org-wide convergent dedup across trusted repos?
- **Recommended:** (1) Isolated PR write namespace with strict per-PR size quota (e.g., 2 GB cap) + short TTL (24h); (2) Strictly namespace-isolated AAD binding by default.

### Q12. Hub Master Key / Secrets Management Backend
Where should the Hub Master KEK (used to AES-256-GCM encrypt Forge PATs / GitHub App PEMs in SQLite) live in production?
- **Option A (Recommended for v0.1):** Local sealed key file / env var / Linux `systemd-creds` / macOS Keychain, with a clean `KeyProvider` trait for Vault / AWS KMS / TPM 2.0 in `v0.5`.
- **Option B:** Require HashiCorp Vault / KMS integration in `v0.1`.

---

## Group E — TLA+ Formal Verification Engine & Fencing Policy

### Q13. Dead Spoke Auto-Eviction Policy (`ForceReclaimFencedLease`)
When a Spoke loses connectivity for > `T_hub_force_reclaim` (45s, after Spoke's 30s autonomous self-fencing):
- **Option A (Recommended):** **Automatic fenced reclaim** (`auto_force_reclaim_dead_spokes = true`) so CI pipelines recover automatically from hardware failures with zero human paging, backed by the formal `NoPhysicalSplitBrain` proof.
- **Option B:** **Manual operator approval only** (`acr ctl spoke evict <id> --force`) for ultra-conservative environments where hardware clock drift >15s cannot be bounded.

### Q14. Formal Verification Scope & Tooling Depth
We confirmed **"LTA+"** refers to **TLA+** using **`everystate`** (as specified in the source docs).
- **Question:** Should our CI verification engine use **`everystate` exclusively** (native Rust, fast, zero JVM), or also include an optional **TLC / Apalache cross-check** workflow for nightly deep state-space / inductive invariant verification?
- **Recommended:** `everystate` as the mandatory, fast PR gate (model check + `everystate conform` on all 4 modules), with optional nightly TLC cross-check for large-bound validation.

### Q15. Live Production Trace Auditing
Would you like `acr hub` to include an opt-in **continuous trace exporter** (`acr verify export-trace`) that lets operators verify real production WAL windows against `specs/AcrScheduler.tla` via `everystate conform`?
- **Recommended:** **Yes** — minimal overhead (reads existing SQLite WAL) and provides extraordinary operational confidence after incidents or upgrades.
