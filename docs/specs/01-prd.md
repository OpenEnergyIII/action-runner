# Product Requirements Document (PRD) — Action-Runner (`acr`)

> **Document ID:** `ACR-PRD-002`  
> **Version:** `2.0`  
> **Project Name:** `action-runner` (CLI binary: `acr`)  
> **Primary Language:** Blood (`anomalyco/blood`, pinned `v0.0.30`; Rust contingency fallback if an upstream target requires static `musl` + immediate CNSA 2.0 before Blood lands native PQC TLS)

---

## 1. Executive Summary & Working Backwards from User Needs

Most teams and solo engineers already use **GitHub** (or Forgejo/Gitea) as their CI/CD UI and workflow console, yet pay steep cloud runner bills or suffer slow shared runners while sitting next to idle **Mac minis, Linux mini-PCs, workstations, or bare-metal servers** at home or in the office.

**Action-Runner (`acr`)** turns **1 to N home servers or Mac minis** behind residential NAT (no static public IP, no open router ports) into fast, ephemeral, hardware-isolated self-hosted CI runners in under 5 minutes.

### Core Product Tenets
1. **GitHub Is the Console Layer:** Zero heavy web UI to deploy or secure. Users keep standard `runs-on: [...]` workflow YAML; `acr hub` connects **outbound-only** via GitHub Runner Scale Sets.
2. **Zero Inbound Ports, Any Private Network:** Spokes always dial **outbound** to the Hub over HTTP/2 + TLS 1.3 (`5s` heartbeat). The exact same binary works effortlessly over **Local Gigabit LAN**, **Tailscale / Headscale**, or **Cloudflare One (Zero Trust WARP / `cloudflared`)**.
3. **One Unified Sandbox Interface, User Chooses the Backend:** Users start with the best native driver for their hardware (**Mac mini Apple Silicon** or **Linux home server**) and can swap or mix drivers (`firecracker`/`bloodvm`, `darwin_vz`, `oci` Docker/Podman, `incus`, `systemd-nspawn`, `openshell`, `cloud-hypervisor`, `kube`, or custom Unix-socket plugins) without changing workflows or control plane.
4. **Native Linux/macOS Performance, Zero External Dependencies, AI-Agent Friendly:** Built in **Blood** (`std` + first-party `pkg` only, statically linking audited AWS-LC), with compiler-enforced Sans-I/O (`caps: []`) and built-in formal model checking (`pkg/verify`).
5. **First-Class Multi-IaC Distribution:** Every deployment path—**Static Binary, OCI Container, Ansible, OpenTofu, Terraform, Pulumi, and Kubernetes**—renders one canonical `acr.toml` schema.

---

## 2. Problem Statement & Competitive Comparison

| Pain Point | Status Quo (`GARM` / `ARC` / `runner-up`) | `acr` v2.0 Solution |
| :--- | :--- | :--- |
| **Inbound Webhooks & Reverse Proxy Plumbing** | `GARM` relies on inbound webhook endpoints and external provider plugin binaries; painful behind home dynamic IPs / CGNAT. | Outbound-only GitHub Scale Sets + outbound Spoke HTTP/2 TLS streams. Zero public DNS, zero inbound ports, zero external plugin binaries. |
| **Mac mini & Mixed Home-Lab Friction** | `ARC` is Kubernetes-only; `GARM` lacks native Apple `Virtualization.framework`; `runner-up` wraps external CLIs (`tart`, QEMU) and SSHes into workers. | Single static binary supporting native **Mac mini** (`DarwinVzDriver` APFS `clonefile` `<= 2` Darwin VMs + surplus Linux ARM64) AND **Linux home servers** (`Firecracker`, `Incus`, `systemd-nspawn`, `OCI`, `OpenShell`). |
| **Home LAN Security Exposure** | Compromised CI jobs or untrusted fork PRs in plain containers can pivot onto home LAN (`192.168.x.0/24`), Proxmox/router admin UIs, or production VLANs. | Mandatory `strict_vm_isolation` for untrusted fork PRs + host `nftables`/user-space egress fence hard-dropping RFC1918/LAN/control subnets + zero long-lived Forge secrets on Spokes. |
| **IaC Lock-In** | Tools ship only a Helm chart or manual bash scripts. | First-class modules for **Container, Ansible, OpenTofu, Terraform, Pulumi, and Kubernetes** sharing one declarative schema + network presets (LAN, Tailscale, Cloudflare One). |
| **Distributed Scheduling Bugs** | Ad-hoc tests miss split-brain execution, zombie VMs after power/Wi-Fi drops, or Apple SLA breaches. | Compiler-enforced Sans-I/O core (`acr_core`, `caps: []`) formally verified in-language via Blood `pkg/verify` (`Spec.explore`, `Spec.conform`, deterministic simulation). |

---

## 3. Target Personas & Core User Journeys

### P1 — Home-Lab / Startup Founder Migrating CI Off Cloud
- **Hardware:** 1 lean controller VM (e.g., `1 vCPU / 1 GB RAM / 12 GB disk` on Proxmox VE) + N Gigabit LAN Linux workstations/mini-PCs (3–6 CI slots each) + optional Mac mini Apple Silicon.
- **Network:** Private LAN + Cloudflare One (WARP / HA `cloudflared`) or Tailscale; zero static IP.
- **Journey:** Provisions the controller VM via OpenTofu (`bpg/proxmox`), configures N workers via Ansible, runs `acr ctl status`, and cuts live GitHub Actions PR workloads over with `< 1 ms` LAN dispatch and strict LAN isolation.

### P2 — Solo Developer / Indie Builder with a Mac mini or Single Linux Box
- **Hardware:** 1 Apple Silicon Mac mini or 1 Ubuntu/Debian mini-PC.
- **Journey:** Runs `acr up` (or `docker compose up -d`) in Solo mode; auto-detects `darwin_vz` / `oci` (macOS) or `firecracker` / `systemd_nspawn` / `oci` (Linux); runs local macOS & Linux ARM64/x64 GitHub Actions jobs in `< 5` minutes.

### P3 — Security / AI-Agent Platform Engineer
- **Needs:** Run untrusted external fork PRs or autonomous AI coding agents inside CI without exposing API keys or internal networks.
- **Journey:** Routes fork PRs to `firecracker` / `cloud_hypervisor` hardware microVMs, and routes AI-agent jobs to the `openshell` driver (zero direct network interface, policy-verified L7 egress mediation, host-side secret injection).

---

## 4. Phased Delivery Roadmap

### Phase 1 — Week-1 Dogfooding MVP (`v0.1`)
- **Single Blood binary (`acr`):** `acr up` (Solo), `acr hub`, `acr spoke`, `acr ctl`, `acr doctor`, `acr verify`.
- **Verified Core (`acr_core`, `caps: []`):** Best-fit bin-packing, OS/arch/label matching, Apple `<= 2` Darwin VM SLA, untrusted fork hardware-isolation guard, lease fencing (`Minting` / `PendingAck` / `Active` / `Reclaiming`), `30s` Spoke self-fence / `45s` Hub force-reclaim, cache isolation policy derivation; verified with Blood `pkg/verify`.
- **Persistence (`acr_store`):** Embedded SQLite WAL (`pkg/bsqlite` + `pkg/sql`) event log + crash-safe snapshots.
- **Transport (`acr_net`):** Outbound HTTP/2 over TLS 1.3 (`pkg/tls/awslc`) + channel-bound node attestation + `5s` heartbeats (LAN / Tailscale / Cloudflare One compatible).
- **Forge:** GitHub Actions Runner Scale Sets (outbound long-poll + ephemeral JIT config).
- **Unified `SandboxDriver` + Primary Drivers:**
  - **Best Mac mini + Linux Home Server Pair:** `FirecrackerDriver` (Linux KVM; also drives `bloodvm` via `vmm_binary`) + `DarwinVzDriver` (macOS Apple Silicon `Virtualization.framework` + APFS `clonefile`).
  - **Zero-Friction & Week-1 Dogfooding Companions:** `OciDriver` (`docker`/`podman` on Mac mini & Linux), `IncusDriver` (Unix socket REST bridge for existing Incus home fleets), `SystemdNspawnDriver` (lightweight zero-daemon Linux).
- **IaC & Packaging:** OCI Container (`docker compose`), Ansible (`acr_hub`, `acr_spoke` + `nftables`), OpenTofu/Terraform (`proxmox-hub`, `network-cloudflare-one`, `network-tailscale`), Pulumi TS component, Kubernetes manifests.

### Phase 2 — Production Hardening, AI-Agent Sandboxes & Remote Cache (`v0.5`–`v1.0`)
- **Additional Drivers:** `OpenShellDriver` (CNCF `ai-openshell/openshell` policy-mediated AI agent sandboxes), `CloudHypervisorDriver` (`virtiofs` + GPU), `KubeDriver`, optional out-of-tree `VirtaxDriver` (via Virtax Apache-2.0 API & Unix-socket plugin protocol).
- **Additional Forges:** Forgejo / Gitea native adapter, GitHub Webhook fallback mode.
- **Unified LAN Remote Cache (`acr_cache`):** L1 NVMe `zstd` CAS + L2 AES-256-GCM S3 write-behind exposing both Bazel REAPI v2 gRPC and transparent `ACTIONS_CACHE_URL` proxy.
- **PQC Upgrade:** Enable native `X25519MLKEM768` + `ML-DSA-65/87` + `SLH-DSA` image dual-signatures as Blood `pkg/tls` / `crypto.awslc` expose AWS-LC's PQC primitives.

### Phase 3 — Multi-Hub HA & Enterprise (`v1.5+`)
- PostgreSQL (`pkg/sql.pg`) / Raft HA Hub, GitLab adapter, Warm Pool paused memory snapshots, read-only OTel/Grafana dashboards.

---

## 5. Success KPIs

| Metric | Target |
| :--- | :--- |
| **Time to First Running Job (1 Home Server / Mac mini)** | **< 5 minutes** from clone/install |
| **Hub Memory Footprint (`acr hub` on `1c / 1 GB` VM)** | **< 30 MB RSS** |
| **Spoke Idle Memory Footprint (`acr spoke`)** | **< 20 MB RSS** |
| **Linux MicroVM Cold Boot (`Firecracker` / `BloodVM`)** | **< 150 ms median** |
| **macOS APFS Disk Clone (`DarwinVzDriver`)** | **< 50 ms p99** (0 initial copy bytes) |
| **LAN Dispatch Latency (`acr hub` -> `acr spoke`)** | **< 5 ms p99** (excluding GitHub API RTT) |
| **Split-Brain / Budget Leak / Apple SLA Violations** | **0** (proven in `pkg/verify`) |
| **Guest -> Home LAN / Control VLAN Egress Leaks** | **0 packets** (100% dropped by `nftables`/user-space fence) |
