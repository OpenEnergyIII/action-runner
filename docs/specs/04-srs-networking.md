# SRS — Networking & Transport Design (`acr`)

> **Document ID:** `ACR-SRS-NET-002`  
> **Version:** `2.0`  
> **Parent Reference:** [02-srs-architecture.md](./02-srs-architecture.md)

---

## 1. Zero-Inbound Design Across Home Networks

Home servers and Mac minis live behind residential NAT, CGNAT, and dynamic IPs. `acr` therefore enforces a **strictly outbound connectivity model**:

1. **Hub -> GitHub/Forge:** Outbound HTTPS (`:443`) long-polling via Runner Scale Sets API. Zero inbound webhook ports required.
2. **Spoke -> Hub:** Persistent outbound **HTTP/2 over TLS 1.3** (`pkg/http` + `pkg/tls/awslc`) on a single TCP port (default `:8443`, or `:443` behind a tunnel/proxy) with `5s` heartbeats.
3. **Network-Agnostic Overlay Compatibility:** Because all control traffic is standard outbound TCP HTTP/2 + TLS 1.3 with short heartbeats (`< 100s` proxy idle timeout), `acr` works identically across all four user network choices without bundling VPN SDKs:

| Network Preset | Hub Address | Typical RTT | Setup Effort | Best For |
| :--- | :--- | :--- | :--- | :--- |
| **`solo`** | In-process (loopback / no socket) | `< 0.05 ms` | Zero | Single Mac mini or single Linux home server |
| **`lan`** | `https://<hub-lan-ip>:8443` | `< 1 ms` | Minimal | Multiple home servers on the same Gigabit/10GbE LAN |
| **`tailscale`** | `https://acr-hub.<tailnet>.ts.net:8443` | `1–20 ms` | Low (Tailscale/Headscale) | Workers split across home, office, and cloud VPS |
| **`cloudflare_one`** | Private CIDR via **WARP Private Network** (HA `cloudflared` on 2 hosts) OR private **`cloudflared` Tunnel** (`:443`) | `5–25 ms` | Low (OpenTofu module) | Zero static IP, strict `NXDOMAIN` private DNS, remote operator `acr ctl` + remote Spokes |

---

## 2. Network Topology & Trust Zones

```mermaid
flowchart LR
    subgraph Z0["Zone 0: Public Internet / Forges"]
        GH["GitHub Scale Sets :443"]
        REG["Public Registries (crates.io / npm / OCI)"]
    end

    subgraph Z1["Zone 1: Hub Control Plane (No Public Ports)"]
        HUB["acr hub\n:8443 HTTP/2 TLS 1.3\n/run/acr/hub.sock (acr ctl)\n:9100 Metrics (Internal)"]
    end

    subgraph Z2["Zone 2: Private LAN / Tailscale / Cloudflare WARP"]
        SPK["acr spoke (Outbound-Only)\nLocal Cache / Driver Socket"]
        LCACHE["Optional LAN Cache / Private OCI Registry"]
    end

    subgraph Z3["Zone 3: Ephemeral Job Sandbox (Isolated Per Job)"]
        VM["MicroVM / Darwin VZ / Container\n(Dedicated netns / veth / user-space NAT)"]
    end

    HUB ==>|"Outbound HTTPS :443"| GH
    SPK ==>|"Outbound HTTP/2 TLS 1.3 (5s Heartbeat)"| HUB
    VM -->|"Allowed: Public :443 + Explicit Cache/Registry Proxy"| GH
    VM -->|"Allowed"| REG
    VM -.->|"Optional Allowlist"| LCACHE
    VM x--x|"HARD DROP (nftables / pf)"| Z1
    VM x--x|"HARD DROP: RFC1918 / Host LAN / Metadata / Peers"| Z2
```

---

## 3. Control Plane Framing & Fencing Timing Contract

### 3.1. HTTP/2 Control Protocol (`acr/v2`)
- `POST /v2/spoke/enroll` — Redeems single-use Join Token over TLS 1.3 pinned to `root_ca_fp`; binds Spoke's public key fingerprint.
- `POST /v2/spoke/stream` — Bi-directional framed JSON/CBOR control stream over HTTP/2 carrying:
  - **Spoke -> Hub:** `SpokeHello` (capabilities, capacity, driver, pubkey challenge signature, surviving handles), `Heartbeat` (telemetry + pressure), `AckLeaseStart`, `LeaseBootFailed`, `JobCompleted`, `ConfirmLeaseReclaimed`.
  - **Hub -> Spoke:** `HubWelcome` (fencing timers, active Hub verifying keys), `HubHeartbeat`, `LaunchLease` (signed capability token + JIT config + `SandboxSpec`), `FencedTeardown`, `DrainNotice`.
- `GET/POST /v2/ctl/*` — Authenticated Admin API over `/run/acr/hub.sock` (or TLS over WARP/Tailscale).

### 3.2. Split-Brain Fencing Timing Inequality

$$T_{\text{heartbeat}} < T_{\text{hub\_disconnect}} < T_{\text{spoke\_self\_fence}} < T_{\text{hub\_force\_reclaim}}$$

| Parameter | Default | Side | Behavior |
| :--- | :--- | :--- | :--- |
| `heartbeat_interval_secs` | **5 s** | Both | Keeps Cloudflare Tunnel/NAT sessions alive (`<< 100s` idle timeout) and detects drops quickly. |
| `hub_disconnect_timeout_secs` | **15 s** | Hub | Marks Spoke offline and moves leases to `Reclaiming` (no budget freed, no re-scheduling yet). |
| `spoke_self_fence_timeout_secs` | **30 s** | Spoke | Autonomously kills **all** local sandboxes via `destroy_fenced()` if Hub heartbeats stop. |
| `hub_force_reclaim_timeout_secs` | **45 s** | Hub | Safely force-reclaims fenced leases (`45s >= 30s + 15s skew margin`) and re-queues jobs even on permanent hardware death. |

---

## 4. Guest Egress Isolation (Protecting Your Home LAN)

Every Spoke configures an `EgressFence` before starting any sandbox:

1. **Linux (`Firecracker`, `BloodVM`, `Cloud Hypervisor`, `Incus`, `systemd-nspawn`):**
   - Dedicated per-sandbox TAP/veth inside an isolated network namespace or dedicated bridge (`acrci0`) with host `nftables`:
     - **DROP** all RFC1918 (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), RFC6598 (`100.64.0.0/10` Tailscale/CGNAT except own gateway), IPv6 ULA (`fc00::/7`), link-local metadata (`169.254.169.254`), sibling sandboxes, and the Hub IP.
     - **ALLOW** explicit `egress_allow_endpoints` (e.g., local cache proxy `169.254.1.1:9092` or explicitly allowlisted LAN registry proxy `:443`) + public internet `:443`/`:80` + DNS.
2. **macOS Apple Silicon (`DarwinVzDriver`):**
   - Trusted jobs: `VZNATNetworkDeviceAttachment` + `pf` anchor blocking RFC1918/Hub subnets + `vsock` for secrets/cache.
   - Untrusted fork PRs: User-space filtered attachment blocking all private ranges without requiring root `pfctl` mutations.
3. **OpenShell Driver (`openshell`):**
   - Guest sandbox has **zero network interface**; all TCP and DNS requests traverse `vsock`/Unix socket to OpenShell's host Supervisor, which enforces declarative Cedar/YAML domain policies and injects credentials outside the guest.
