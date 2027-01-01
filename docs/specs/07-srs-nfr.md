# SRS — Non-Functional Requirements (`acr`)

> **Document ID:** `ACR-SRS-NFR-002`  
> **Version:** `2.0`  
> **Parent Reference:** [01-prd.md](./01-prd.md), [02-srs-architecture.md](./02-srs-architecture.md)

---

## 1. Performance & Efficiency (`NFR-PERF`)

| ID | Metric | Target SLA | Verification |
| :--- | :--- | :--- | :--- |
| `NFR-PERF-01` | **Linux MicroVM Cold Boot (`Firecracker` / `BloodVM` / `Cloud Hypervisor`)** | **<= 150 ms median**, **<= 250 ms p95** | Bare-metal KVM micro-benchmark |
| `NFR-PERF-02` | **macOS APFS Disk Clone (`DarwinVzDriver`)** | **<= 50 ms p99**, `0` initial copy bytes | Apple Silicon APFS benchmark |
| `NFR-PERF-03` | **Hub Memory Footprint (`acr hub`)** | **< 30 MB RSS** (fits comfortably on a `1 vCPU / 1 GB` VM) | Linux `/proc/<pid>/smaps_rollup` |
| `NFR-PERF-04` | **Spoke Idle Memory Footprint (`acr spoke`)** | **< 20 MB RSS** | Linux `smem` / macOS `footprint` |
| `NFR-PERF-05` | **Scheduler Transition Throughput (`acr_core`)** | **>= 100,000 steps/sec** single-core | `blood bench` on `acr_core` |
| `NFR-PERF-06` | **Hub -> Spoke LAN Dispatch Latency** | **<= 5 ms p99** (excluding GitHub API RTT) | End-to-end Gigabit LAN synthetic test |
| `NFR-PERF-07` | **Deterministic Sandbox Teardown (`destroy_fenced`)** | **<= 500 ms p95** | Driver integration & chaos tests |

---

## 2. Reliability & Fault Tolerance (`NFR-REL`)

| ID | Requirement | Target SLA |
| :--- | :--- | :--- |
| `NFR-REL-01` | **Zero Physical Split-Brain:** No `JobId` ever runs on two Spokes concurrently under network partitions, Spoke crashes, or Hub restarts. | **0 occurrences** (proven via `pkg/verify`) |
| `NFR-REL-02` | **Zero Resource Budget Leak / Zombie Sandboxes:** Allocated + free always equals declared capacity; startup sweep destroys 100% of crash orphans. | **0% drift**, **100% orphan sweep** |
| `NFR-REL-03` | **Hub Crash Recovery:** Embedded SQLite WAL (`synchronous=FULL`) recovers all committed leases on restart. | **RPO = 0 events**, **RTO <= 5 s** |
| `NFR-REL-04` | **Home Network Resilience:** Survives residential dynamic IP changes, ISP failover (`5–15s`), and Cloudflare Tunnel `100s` idle timeouts via `5s` heartbeats + jittered reconnect. | **100% auto-rejoin** |

---

## 3. Security & Compliance (`NFR-SEC` / `NFR-COMP`)

| ID | Requirement | Enforcement |
| :--- | :--- | :--- |
| `NFR-SEC-01` | **Audited Production TLS/Crypto Only:** Production binaries statically link AWS-LC via `tls.awslc` & `crypto.awslc`; zero `tls.Unaudited` in production entrypoints. | Code review + CI gate checking `main` providers |
| `NFR-SEC-02` | **Zero Third-Party Supply Chain Dependencies:** Only Blood `std` + official first-party `.Blood` packages (pinned in `package.lock`). | `package.lock` verification in CI |
| `NFR-SEC-03` | **Capability Least Privilege:** `acr_core` enforces `caps: []` (zero I/O, zero FFI, zero `std.Unsafe`). | Blood compiler manifest enforcement |
| `NFR-SEC-04` | **LAN Egress Containment:** Ephemeral CI sandboxes drop `100%` of unauthorized RFC1918/LAN/control-VLAN packets. | Automated negative `nftables`/netns probes |
| `NFR-COMP-01` | **Apple macOS Virtualization SLA:** Hard cap of `<= 2` concurrent Darwin VMs per physical Mac host. | Proven in `pkg/verify` + enforced in `acr_core` + `DarwinVzDriver` |

---

## 4. Portability & Build Targets (`NFR-PORT`)

| Target | Blood Triple | Runtime Linkage | Supported Modes |
| :--- | :--- | :--- | :--- |
| **Linux x86-64 Home Server** | `linux-x64` (`x86_64-unknown-linux-gnu`, glibc >= 2.27) | `libc.so.6` only; AWS-LC & `bsqlite` statically linked | `up`, `hub`, `spoke` (`firecracker`, `bloodvm`, `incus`, `systemd_nspawn`, `oci`, `openshell`, `cloud_hypervisor`, `kube`, `plugin`), `ctl`, `pki`, `doctor` |
| **Linux ARM64 (Pi 5 / Graviton / Ampere)** | `linux-arm64` (`aarch64-unknown-linux-gnu`, glibc >= 2.27) | `libc.so.6` only; AWS-LC & `bsqlite` statically linked | Same as `linux-x64` |
| **macOS Apple Silicon (Mac mini / Studio)** | `macos-arm64` (`aarch64-apple-darwin`, macOS 15+) | `/usr/lib/libSystem.B.dylib` + Apple frameworks only | `up`, `spoke` (`darwin_vz`, `oci`, `bloodvm`, `openshell`), `ctl`, `pki`, `doctor` |
| **OCI Container Image** | `gcr.io/distroless/cc-debian12` or `debian:bookworm-slim` | Minimal glibc base + single `acr` binary (`~7–10 MB`) | `up`, `hub`, `spoke` |

> **Day-1 Spike Note on `linux-musl`:** Blood `v0.0.30`'s `tls.awslc` package ships prebuilt static AWS-LC archives for `linux-x64` and `linux-arm64` (glibc >= 2.27) and `macos-arm64`, not `linux-musl`. Because all major Linux server distros (Debian 11+, Ubuntu 20.04+, Proxmox VE 8+, Arch, Fedora, RHEL 8+) ship glibc >= 2.28 and `distroless/cc-debian12` ships minimal glibc, `linux-gnu` satisfies every target deployment cleanly with zero external crypto/TLS shared libraries.
