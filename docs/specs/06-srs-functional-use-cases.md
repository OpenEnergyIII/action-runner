# SRS — Functional Requirements, Use Cases & CLI Specification (`acr`)

> **Document ID:** `ACR-SRS-FUNC-002`  
> **Version:** `2.0`  
> **Parent Reference:** [01-prd.md](./01-prd.md), [02-srs-architecture.md](./02-srs-architecture.md)

---

## 1. Functional Requirements Catalog

### 1.1. User-First Onboarding & Multi-Network UX (`FR-UX` / `FR-NET`)
| ID | Priority | Requirement |
| :--- | :--- | :--- |
| `FR-UX-01` | P0 | `acr up` shall start an all-in-one Solo runner (in-process Hub + Spoke) on a single Mac mini or Linux home server in `< 5` minutes with auto-detected driver selection. |
| `FR-UX-02` | P0 | `acr doctor` shall inspect host OS, CPU arch, `/dev/kvm`, Apple Silicon virtualization capability, Docker/Podman/Incus/`systemd-nspawn`/`firecracker`/`bloodvm`/`openshell` availability, and `nftables`/`pf` readiness, recommending the optimal driver. |
| `FR-UX-03` | P0 | GitHub Actions (`runs-on: [...]`) shall serve as the primary user console; no custom web UI shall be required to register, monitor, or trigger CI jobs. |
| `FR-NET-01` | P0 | All Hub->Forge and Spoke->Hub traffic shall be strictly outbound HTTP/2 over TLS 1.3 (`tls.awslc`), requiring zero public IPs and zero inbound router ports. |
| `FR-NET-02` | P0 | `acr.toml` shall support declarative `network.preset = "solo" | "lan" | "tailscale" | "cloudflare_one"` with `5s` heartbeats ensuring reliable operation through Cloudflare One WARP/`cloudflared` and Tailscale overlays. |

### 1.2. Deterministic Scheduler & Resource Accounting (`FR-SCH` — `acr_core`, `caps: []`)
| ID | Priority | Requirement |
| :--- | :--- | :--- |
| `FR-SCH-01` | P0 | Atomic best-fit bin-packing selecting eligible online, non-draining, non-fenced Spokes with minimum post-allocation free RAM (preferring non-Darwin hosts for Linux jobs, then lexicographical `SpokeId`). |
| `FR-SCH-02` | P0 | Exact conservation of CPU (`cpu_millicores`), RAM (`memory_mb`), and Disk (`disk_mb`) across all phases (`BudgetConservation`). |
| `FR-SCH-03` | P0 | OS & arch compatibility: Darwin jobs run ONLY on `darwin/aarch64` hosts; Linux `aarch64` jobs may run on Linux `aarch64` OR surplus capacity of Apple Silicon Darwin hosts; Linux `x86_64` jobs run on Linux `x86_64`. |
| `FR-SCH-04` | P0 | Exact subset matching between `job.required_labels` and `spoke.labels`. |
| `FR-SCH-05` | P0 | Hard cap of `<= 2` concurrent Darwin guest VMs per physical Apple Silicon host (`AppleDarwinSlaLimit`) across all lease phases (`Minting`/`PendingAck`/`Active`/`Reclaiming`). |
| `FR-SCH-06` | P0 | At most one lease per `JobId` (`AtMostOneLeasePerJob`) with strictly monotonic `generation` numbers. |
| `FR-SCH-07` | P0 | Job cancellation transitions active leases to `Reclaiming`, emits `SendTeardownCommand`, and releases budget only after confirmed teardown or valid fenced reclaim. |
| `FR-SCH-08` | P0 | Spoke disconnect transitions leases to `Reclaiming` without freeing budget; force-reclaim is permitted only once `spoke.fenced == true` (`T_hub_force_reclaim = 45s > T_spoke_self_fence = 30s`). |
| `FR-SCH-09` | P0 | Capacity refresh preserves active lease allocations (`new_total >= used`). |
| `FR-SCH-10` | P0 | `ForgeJitMintFailed` and `LeaseBootFailed` roll back reserved resources cleanly and re-queue up to `max_retries`. |
| `FR-SCH-11` | P0 | Untrusted external fork PRs (`is_untrusted_fork == true`) MUST schedule ONLY onto Spokes whose active driver advertises `untrusted_fork_safe == true` (`UntrustedForkHardwareIsolation`). |

### 1.3. Unified Sandbox Drivers (`FR-DRV` — `acr_sandbox`)
| ID | Priority | Requirement |
| :--- | :--- | :--- |
| `FR-DRV-01` | P0 | All drivers shall implement the unified 6-method `SandboxDriver` contract (`capabilities`, `prepare_image`, `create_and_start`, `status`, `destroy_fenced`, `sweep_orphans`). |
| `FR-DRV-02` | P0 | **`FirecrackerDriver` (Linux Primary):** Speaks Firecracker Unix-socket REST API; supports both production `firecracker` and opt-in `bloodvm` via `vmm_binary`. |
| `FR-DRV-03` | P0 | **`DarwinVzDriver` (Mac mini Primary):** Drives Apple `Virtualization.framework` (`pkg/objc`) + APFS `clonefile(2)` (`<50 ms`), enforcing `<= 2` Darwin VMs + surplus Linux ARM64 VMs. |
| `FR-DRV-04` | P0 | **`OciDriver` (Universal Quickstart):** Drives `docker`, `podman`, or Apple `container` on Mac mini and Linux, with optional `--runtime=krun|runsc|kata`. |
| `FR-DRV-05` | P0 | **`IncusDriver` (Week-1 Home-Lab Bridge):** Drives Incus over `/var/lib/incus/unix.socket` for instant drop-in migration off GARM on existing Incus worker hosts. |
| `FR-DRV-06` | P0 | **`SystemdNspawnDriver` (Ultra-Light Linux Trusted):** Zero-daemon ephemeral containers via `systemd-nspawn --ephemeral` + `nftables` netns. |
| `FR-DRV-07` | P1 | **`OpenShellDriver`, `CloudHypervisorDriver`, `KubeDriver`, and `PluginDriver`:** Policy-mediated AI-agent sandboxes (`openshell`), `virtiofs`/GPU microVMs (`cloud_hypervisor`), Kubernetes Pods (`kube`), and out-of-tree Unix-socket JSON-RPC plugins (e.g. `virtax`). |

### 1.4. IaC & Multi-Target Packaging (`FR-IAC`)
| ID | Priority | Requirement |
| :--- | :--- | :--- |
| `FR-IAC-01` | P0 | Provide a minimal OCI `Dockerfile` + `docker-compose.{solo,hub}.yml` running `acr` unprivileged. |
| `FR-IAC-02` | P0 | Provide an Ansible collection/roles (`acr_hub`, `acr_spoke`) installing systemd units, driver prerequisites, and `nftables` LAN-blocking egress rules. |
| `FR-IAC-03` | P0 | Provide OpenTofu/Terraform modules (`proxmox-hub` via `bpg/proxmox`, `network-cloudflare-one`, `network-tailscale`, plus a complete home-cluster example). |
| `FR-IAC-04` | P0 | Provide a Pulumi TypeScript component package wrapping the exact same cluster schema. |
| `FR-IAC-05` | P0 | Provide Kubernetes manifests (`acr-hub` Deployment + `acr-spoke` DaemonSet + strict `NetworkPolicy`). |

---

## 2. CLI Surface & Canonical `acr.toml`

### 2.1. CLI Command Tree
```text
acr
├── up       [--config acr.toml] [--driver auto|...]    # Solo mode (1 Mac mini / Linux box: Hub + Spoke)
├── hub      --config /etc/acr/hub.toml                 # Run Hub Control Plane (<30 MB RSS, 0 local CI)
├── spoke    --config /etc/acr/spoke.toml               # Run Spoke Worker Agent (<20 MB RSS, outbound-only)
│   └── enroll --join-token <tok> --hub <url>           # Enroll Spoke with pinned Root CA fingerprint
├── ctl                                                 # Operator CLI (local Unix socket or TLS)
│   ├── status                                          # Cluster summary (spokes, slots, queued/running)
│   ├── spoke  {ls | drain <id> | undrain <id> | evict <id> --force}
│   └── job    {ls | cancel <id>}
├── pki      {init | issue-join-token | rotate | revoke}
├── doctor   [--json]                                   # Probe OS/arch/KVM/Apple VZ/drivers/firewall
└── verify                                              # Run built-in FSM invariant & TLS self-checks
```

### 2.2. Canonical Configuration (`acr.toml`)
Every IaC tool (Ansible, OpenTofu/Terraform, Pulumi, Docker Compose, Kubernetes) renders this exact schema:
```toml
[node]
mode = "hub"                              # "solo" | "hub" | "spoke"
cluster_id = "home-ci-01"
node_id = "hub-01"

[network]
preset = "lan"                            # "solo" | "lan" | "tailscale" | "cloudflare_one"
hub_listen = "0.0.0.0:8443"               # Hub bind address
hub_url = "https://192.168.1.50:8443"     # Spoke outbound target (LAN IP, Tailscale DNS, or CF Tunnel/WARP)
admin_socket = "/run/acr/hub.sock"

[fencing]
heartbeat_interval_secs = 5
hub_disconnect_timeout_secs = 15
spoke_self_fence_timeout_secs = 30
hub_force_reclaim_timeout_secs = 45
auto_force_reclaim_dead_spokes = true

[storage]
db_path = "/var/lib/acr/hub-state.db"

[sandbox]
driver = "auto"                           # "auto" | "firecracker" | "bloodvm" | "darwin_vz" | "oci" | "incus" | "systemd_nspawn" | "openshell" | "cloud_hypervisor" | "kube" | "plugin"
deny_rfc1918_egress = true                # Hard-drop home LAN / control VLANs from CI sandboxes
egress_allow_endpoints = []               # Optional explicit LAN cache / private registry proxy endpoints

[[forges]]
id = "github-primary"
type = "github_scale_set"
url = "https://github.com/your-org"
scale_set_name = "acr-home-linux"
credentials_secret_ref = "env:ACR_GITHUB_TOKEN"
```
