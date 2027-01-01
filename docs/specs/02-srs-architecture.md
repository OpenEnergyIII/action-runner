# SRS — System & Software Architecture Design (`acr`)

> **Document ID:** `ACR-SRS-ARCH-002`  
> **Version:** `2.0`  
> **Parent Reference:** [01-prd.md](./01-prd.md)

---

## 1. Architectural Philosophy & Compiler-Enforced Invariants

`action-runner` (`acr`) is built in **Blood (`v0.0.30`)** around five foundational architectural principles:

1. **Compiler-Enforced Sans-I/O Core (`caps: []`):**
   - `packages/acr_core` declares `caps: []` in its `package.blood` manifest. The Blood compiler **statically forbids** network sockets, filesystem access, wall clocks, process spawning, or ambient randomness anywhere inside the scheduling and fencing state machine.
   - Time arrives strictly as explicit `LogicalTick(u64)` inputs; external side-effects are returned as data (`Vec<SchedulerEffect>`).
2. **Zero Third-Party Dependency Tree:**
   - Only Blood `std` and Blood first-party `pkg` libraries (`http`, `tls.awslc`, `crypto.awslc`, `sql`, `sql.sqlite`, `bsqlite`, `toml`, `verify`, `otel`, `metrics`, `objc`) are allowed.
   - Cryptography and TLS 1.3 statically link **audited AWS-LC** (`libanomaly_awslc_ssl` + `libanomaly_awslc_crypto`) directly into the binary—zero runtime `libssl`/`libcrypto` dependencies, zero hand-rolled unaudited crypto.
3. **Single Binary, Three Operating Modes:**
   - `acr up` (**Solo Mode**): Runs Hub + Spoke in one process for single-machine Mac mini / Linux home-server setups.
   - `acr hub` (**Control Plane**): Lean single-writer reactor (`< 30 MB` RSS, fits inside a `1c / 1 GB` VM with `0` local CI slots).
   - `acr spoke` (**Worker Agent**): Outbound-only daemon (`< 20 MB` RSS) driving whichever `SandboxDriver` is configured on that host.
4. **Unified Sandbox Abstraction + Out-of-Tree Plugin Escape Hatch:**
   - Every virtualization/containerization runtime implements one 6-method `SandboxDriver` contract.
   - Any external or non-OSI platform (e.g., `Virtax`, custom hypervisors) integrates cleanly over a local **Unix-socket JSON-RPC plugin protocol** so `acr` core stays 100% open-source and bloat-free.
5. **Explicit Rust Contingency Gate:**
   - Blood `v0.0.30` is pinned in `workspace.blood` and verified on `macos-arm64` (live AWS-LC TLS + SQLite) and `linux-x64`/`linux-arm64` (glibc 2.27+ with statically linked AWS-LC).
   - If a target environment strictly requires static `linux-musl` + native `X25519MLKEM768` before Blood lands musl archives and PQC TLS groups, the identical `acr_core` state machine, wire framing, `SandboxDriver` contract, and IaC modules map 1-to-1 to the Rust fallback blueprint.

---

## 2. Deployment Topologies (Solo & N-Node Home Mesh)

```mermaid
flowchart TB
    GH["GitHub Actions (Console Layer)\nRunner Scale Sets API :443 (Outbound Long-Poll)"]

    subgraph NET["User Network Choice (Zero Inbound Ports)"]
        NW["Local Gigabit LAN (<1ms)\nOR Tailscale / Headscale\nOR Cloudflare One (WARP / HA cloudflared)"]
    end

    subgraph HUBNODE["Hub Host (e.g. Proxmox 1c/1G VM · Docker · K8s · or Solo In-Process)"]
        FA["Forge Adapter\n(GitHub Scale Sets / Forgejo)"]
        HR["HubReactor (Single-Writer)"]
        CORE["acr_core (caps: [] Pure FSM)"]
        DB["acr_store (bsqlite WAL)"]
        CTL["acr ctl (Unix Socket / TLS)"]
    end

    subgraph LINUX["Linux Home Server Spoke(s) (1..N)"]
        SL["SpokeAgent (<20 MB RSS · 30s Self-Fence)"]
        DL["SandboxDriver\nfirecracker / bloodvm / incus / systemd_nspawn / oci / openshell / cloud_hypervisor"]
        NFT["nftables Egress Fence\n(DROP RFC1918 / LAN / Control VLANs)"]
    end

    subgraph MAC["Mac mini Apple Silicon Spoke(s)"]
        SM["SpokeAgent (<20 MB RSS)"]
        DM["SandboxDriver\ndarwin_vz (<=2 macOS APFS + Linux ARM64) / oci / bloodvm"]
        PF["pf / User-Space Egress Fence"]
    end

    GH <-->|"Outbound HTTPS TLS 1.3 (AWS-LC)"| FA
    FA --> HR
    HR <--> CORE
    HR <--> DB
    CTL <--> HR

    SL ==>|"Outbound HTTP/2 TLS 1.3 (5s Heartbeat)"| NW --> HR
    SM ==>|"Outbound HTTP/2 TLS 1.3 (5s Heartbeat)"| NW --> HR

    SL --> DL --> NFT
    SM --> DM --> PF
```

---

## 3. Blood Workspace Structure & Capability DAG

Each package enforces least-privilege host access via `caps` in `package.blood`:

| Package | Path | `caps` | Responsibilities |
| :--- | :--- | :--- | :--- |
| **`acr_core`** | `packages/acr_core/` | **`[]` (PURE)** | `ClusterState`, best-fit bin-packing, OS/arch/label matching, Apple `<= 2` Darwin SLA, untrusted fork guard, lease generation fencing, cache namespace policy, `check_invariants()`, and `pkg/verify` formal proofs. |
| **`acr_config`** | `packages/acr_config/` | `[.Env, .Fs]` | Canonical `acr.toml` parser/validator (`pkg/toml`), network presets (`lan`, `tailscale`, `cloudflare_one`), label-to-resource profiles, env overrides. |
| **`acr_sandbox`** | `packages/acr_sandbox/` | `[.Fs, .Net, .Process]` | Unified `SandboxDriver` contract, `DriverCapabilities`, `EgressFence`, host auto-detection (Mac mini vs Linux), built-in drivers (`firecracker`/`bloodvm`, `darwin_vz`, `oci`, `incus`, `systemd_nspawn`, `openshell`, `cloud_hypervisor`, `kube`), Unix-socket plugin driver. |
| **`acr_store`** | `packages/acr_store/` | `[.Clock, .Fs, .Random, .Stdio]` | Event-sourced SQLite WAL (`pkg/sql` + `pkg/sql.sqlite` / `bsqlite`), FSM snapshots, materialized tables, tamper-evident audit chain. |
| **`acr_cli`** | `packages/acr_cli/` | Host root (`allow_ffi: true` for `tls.awslc`) | CLI binary (`acr`), `HubReactor`, `SpokeAgent`, GitHub Scale Sets client (`pkg/http` + `pkg/tls/awslc`), `acr up`/`hub`/`spoke`/`ctl`/`doctor`/`verify`. |

```mermaid
graph TD
    CLI["acr_cli (Binary: acr + tls.awslc + http)"]
    STORE["acr_store (bsqlite WAL)"]
    SANDBOX["acr_sandbox (Unified SandboxDriver)"]
    CONFIG["acr_config (acr.toml + Presets)"]
    CORE["acr_core (caps: [] Pure FSM + pkg/verify)"]

    CLI --> STORE
    CLI --> SANDBOX
    CLI --> CONFIG
    CLI --> CORE
    STORE --> CORE
    SANDBOX --> CORE
    SANDBOX --> CONFIG
```

---

## 4. Unified Sandbox Driver Layer (`acr_sandbox`)

### 4.1. Driver Selection Matrix (Mac mini & Linux Home Servers First)

| Driver ID | Target Host | Isolation Tier | Untrusted Fork Safe? | Boot Time | Recommended Role |
| :--- | :--- | :--- | :---: | :--- | :--- |
| **`firecracker`** | Linux KVM (`x86_64`, `arm64`) | Hardware MicroVM | **Yes** | `~125 ms` | **Primary Linux home-server driver** for production & untrusted PRs. Setting `vmm_binary = "bloodvm"` reuses the exact same REST API for `Deepam02/bloodvm` (dev/experimental on Linux KVM & macOS Apple Silicon). |
| **`darwin_vz`** | Mac mini / Mac Studio (Apple Silicon) | Hardware Hypervisor (`Virtualization.framework`) | **Yes** | `< 50 ms` APFS clone | **Primary Mac mini driver.** Enforces `<= 2` macOS VMs (Apple SLA) + runs surplus **Linux ARM64** microVMs natively via `VZLinuxBootLoader` with zero Docker Desktop. |
| **`oci`** | Mac mini & Linux (`docker` / `podman` / Apple `container`) | Container (or MicroVM with `--runtime=krun|kata|runsc`) | Only with `krun`/`kata`/`runsc` | `< 200 ms` | **60-second universal quickstart** on any Mac mini or Linux box (even VMs without `/dev/kvm`). |
| **`incus`** | Linux (`x86_64`, `arm64`) | LXC Container or QEMU VM | Only in `vm` mode | `~300 ms` (LXC) | **Week-1 dogfooding bridge** over `/var/lib/incus/unix.socket` for instant drop-in migration off GARM on existing Incus home workers. |
| **`systemd_nspawn`** | Any modern Linux | OS Container (`--ephemeral` OverlayFS) | **No** (shared kernel) | `< 100 ms` | **Lightest trusted Linux driver**—zero extra daemons or packages beyond systemd. |
| **`openshell`** | Linux / macOS / K8s (`ai-openshell/openshell`) | Policy-Mediated Sandbox (Supervisor + Landlock + Cedar + `libkrun`/OCI) | **Yes** (VM/Policy mode) | `0.5–2 s` | **AI-agent CI jobs & zero-exfil PRs:** guest has no direct NIC; Supervisor mediates every TCP/DNS call and injects credentials outside the sandbox. |
| **`cloud_hypervisor`** | Linux KVM (`x86_64`, `arm64`) | Hardware MicroVM | **Yes** | `~120 ms` | Best when **`virtiofs`** shared read-only toolchains or **GPU passthrough** are required. |
| **`kube`** | Kubernetes (`x86_64`, `arm64`) | Pod (`kata` / `gvisor` + `NetworkPolicy`) | With `kata`/`gvisor` | `1–5 s` | Cluster-native ephemeral runner Pods. |
| **`plugin`** | Any (Unix-socket JSON-RPC) | Driver-reported | Driver-reported | Driver-dependent | Out-of-tree escape hatch (e.g., **`virtax`** via its Apache-2.0 SDK, keeping `acr` core 100% OSI open-source). |

> **Where Proxmox VE fits:** Proxmox VE is a **host infrastructure hypervisor**, not a sub-second ephemeral CI driver. `acr` treats Proxmox VE as a first-class **IaC Host Target** (`deploy/opentofu/modules/proxmox-hub/`) to run the lean `1c / 1 GB` `acr hub` VM and long-lived Spoke VMs.

### 4.2. Auto-Detection Order (`driver = "auto"`)
- **On macOS Apple Silicon (`Mac mini`):** `darwin_vz` (when base images configured) -> `oci` (`docker`/`podman`/`container`).
- **On Linux Home Server:** `firecracker` (when `/dev/kvm` + `firecracker` binary + kernel/rootfs exist) -> `incus` (when `/var/lib/incus/unix.socket` is reachable) -> `systemd_nspawn` (when `systemd-nspawn` exists & trusted mode allowed) -> `oci` (`podman`/`docker`).

### 4.3. Unified 6-Method Contract
Every built-in and plugin driver implements:
1. `capabilities() -> DriverCapabilities` (isolation tier, `untrusted_fork_safe`, `dind`, `snapshots`, `vsock`, `max_darwin_vms`).
2. `prepare_image(ImageSpec) -> ImageHandle` (pull/verify/stage OCI, SquashFS, EROFS, Incus alias, or APFS base).
3. `create_and_start(SandboxSpec) -> SandboxHandle` (provisions compute, attaches `EgressFence`, injects JIT runner config + cache token via `vsock`/MMDS/tmpfs—never persistent disk).
4. `status(SandboxHandle) -> SandboxState` (`Starting | Running | Exited(code) | Dead`).
5. `destroy_fenced(SandboxHandle) -> ()` (idempotent `SIGKILL` + CoW discard + netns/TAP/`nftables` teardown).
6. `sweep_orphans(known_active) -> SweepReport` (invoked on Spoke startup against local crash ledger).

---

## 5. Single-Writer Hub Reactor & Fencing Flow

1. **WAL-Before-Effect:** `HubReactor` commits every accepted `SchedulerEvent` to `acr_store` (SQLite WAL `synchronous=FULL`) *before* dispatching any `LaunchLease` or `FencedTeardown` command.
2. **Async JIT Minting (`LeasePhase::Minting`):** Resources are reserved atomically while `ForgeAdapter` mints a single-use GitHub JIT config. On API failure, `ForgeJitMintFailed` rolls back reserved CPU/RAM/Disk cleanly and returns the job to `Queued`.
3. **Self-Fencing Split-Brain Prevention:**
   - Spoke sends `Heartbeat` every `5s`.
   - Hub marks Spoke offline & moves leases to `Reclaiming` after `15s` missed heartbeats (`T_hub_disconnect`).
   - Spoke autonomously kills all running sandboxes after `30s` without Hub heartbeats (`T_spoke_self_fence`).
   - Hub may force-reclaim fenced leases after `45s` (`T_hub_force_reclaim`), mathematically preventing duplicate physical execution even on permanent hardware loss.
