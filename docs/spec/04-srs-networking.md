# SRS — Networking & Transport Design (`acr`)

> **Document ID:** `ACR-SRS-NET-001`  
> **Version:** `1.0-draft`  
> **Parent Reference:** [System Architecture](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/02-srs-architecture.md)

---

## 1. Network Architecture Principles

1. **Zero Inbound Ports on Spokes:** Every `acr spoke` behind corporate NAT, home lab routers, or private VPCs initiates outbound-only connections to `acr hub`. No SSH daemon, no inbound REST port, and no reverse port-forwarding are required on worker hosts.
2. **Post-Quantum Encrypted Transport Everywhere:** All inter-node links (Spoke ↔ Hub, Spoke ↔ L2 S3, `acr ctl` ↔ Hub, Standalone Cache ↔ Spoke) mandate **TLS 1.3 with Hybrid ML-KEM** (`X25519MLKEM768` / `SECP256R1MLKEM768`) via `rustls >= 0.23.48` + `aws-lc-rs`.
3. **Strict Guest-to-Host & Egress Isolation:** Ephemeral sandboxes (especially untrusted fork PR microVMs) are prevented from reaching the host LAN (RFC1918/ULA), cloud metadata endpoints (`169.254.169.254`), sibling sandboxes, or the Hub control port. Guests may reach only authorized external Forge/package endpoints and the local `acr-cache` proxy (`vsock` or link-local `169.254.1.1:9092`).
4. **Deterministic Heartbeat & Self-Fencing Timing:** Network liveness timeouts are mathematically coupled with the TLA+ scheduler's fencing protocol to guarantee zero split-brain across arbitrary packet loss or network partitions.

---

## 2. Network Topology & Trust Zones

```mermaid
flowchart LR
    subgraph ZoneExt["Zone 0: External Internet / Git Forges"]
        GH["GitHub / GHES :443"]
        FJ["Forgejo / Gitea :443"]
        PKG["Registries (crates.io / npm / PyPI / Docker)"]
    end

    subgraph ZoneCtrl["Zone 1: Hub Control Plane Network"]
        HUB["acr hub\n:8443 gRPC/QUIC PQC mTLS\n:8444 Webhook Ingress (Opt)\n:9100 Metrics (Internal)"]
        CTL["acr ctl (Admin)"]
    end

    subgraph ZoneLan["Zone 2: Private LAN / Spoke Hosts (No Inbound Ports)"]
        SPK["acr spoke\n(Outbound PQC mTLS Client)"]
        CACHE["acr-cache\n(169.254.1.1:9092 / vsock)"]
        S3["L2 S3 Storage\n(MinIO/Ceph/RustFS :9000 PQC TLS)"]
    end

    subgraph ZoneGuest["Zone 3: Untrusted Ephemeral Sandbox Network (Per-Job Isolated)"]
        VM1["MicroVM / macOS VM #1\n(Isolated NetNS / User-Space Switch)"]
        VM2["MicroVM / macOS VM #2\n(Isolated NetNS / User-Space Switch)"]
    end

    SPK ==>|"Outbound PQC mTLS (gRPC/H2 or QUIC)"| HUB
    CTL -->|"PQC mTLS / Local Unix Socket"| HUB
    HUB <-->|"Outbound HTTPS PQC TLS (Scale Sets / API)"| GH
    HUB <-->|"Outbound HTTPS PQC TLS"| FJ
    GH -.->|"Optional Webhook HTTPS :8444"| HUB
    CACHE -->|"Outbound PQC TLS"| S3

    VM1 <-->|"vsock / 169.254.1.1:9092 (Cache + Secrets)"| CACHE
    VM2 <-->|"vsock / 169.254.1.1:9092 (Cache + Secrets)"| CACHE
    VM1 -->|"Egress-Filtered NAT (Deny RFC1918/Hub/Peers)"| GH
    VM1 -->|"Egress-Filtered NAT"| PKG
    VM1 x--x|"BLOCKED"| VM2
    VM1 x--x|"BLOCKED"| HUB
```

---

## 3. Control Plane Transport Protocol (Hub ↔ Spoke)

### 3.1. Dual Transport Options: gRPC/HTTP2 (Default) & QUIC (Lossy WAN/NAT)
- **Primary Transport — gRPC over HTTP/2 (`tonic` + `rustls` + `aws-lc-rs`):**
  - Default listener: `TCP :8443` with ALPN `h2`.
  - Best compatibility with enterprise L4 proxies, firewalls, and corporate networks that block UDP.
- **Optional Transport — gRPC/Framed Streams over QUIC (`quinn` with `default-features = false`, `rustls-aws-lc-rs`):**
  - Listener: `UDP :8443` with ALPN `acr-quic-v1`.
  - Eliminates TCP head-of-line blocking, supports 0-RTT/fast connection migration (e.g., DHCP IP changes on Mac racks or WAN links), and handles packet loss gracefully.
- **Transport Negotiation:** Configured per Spoke via `hub_transport = "grpc_h2" | "quic" | "auto"` (where `auto` prefers QUIC and falls back to gRPC/HTTP2 within 2s if UDP/8443 is blocked).

### 3.2. Bi-Directional Control Stream Framing (`acr-proto`)
Each Spoke maintains a single multiplexed bi-directional stream `ControlPlane.ConnectSpoke(stream SpokeToHubMessage) returns (stream HubToSpokeCommand)`:

```protobuf
syntax = "proto3";
package acr.control.v1;

service ControlPlane {
  rpc ConnectSpoke(stream SpokeToHubMessage) returns (stream HubToSpokeCommand);
}

message SpokeToHubMessage {
  uint64 seq_id = 1;
  oneof payload {
    SpokeHello hello = 2;                    // Capabilities, capacity, ML-DSA pubkey, surviving sandbox handles
    SpokeTelemetry telemetry = 3;            // Heartbeat + Linux PSI / macOS memory pressure / disk IOPS
    AckLeaseStart ack_lease_start = 4;       // VM booted and runner process launched
    ReportJobCompleted job_completed = 5;    // VM destroyed & CoW discarded cleanly
    ConfirmLeaseReclaimed reclaimed = 6;     // Fenced teardown completed for generation N
    LeaseBootFailed boot_failed = 7;         // Image verify / hypervisor boot error prior to execution
  }
}

message HubToSpokeCommand {
  uint64 seq_id = 1;
  oneof payload {
    HubWelcome welcome = 2;                  // Confirmed Spoke registration, fencing timers, Hub ML-DSA verifying key
    HubHeartbeat heartbeat = 3;              // Periodic keepalive + logical tick
    LaunchLease launch_lease = 4;            // Signed PQC Lease Token + JIT payload + SandboxBootSpec
    FencedTeardown fenced_teardown = 5;      // Idempotent kill + CoW destroy for (job_id, generation)
    DrainNotice drain_notice = 6;            // Inform Spoke of drain state
  }
}
```

### 3.3. Heartbeat, Backpressure & Self-Fencing Timing Contract
To mathematically guarantee zero split-brain under arbitrary network partitions, timing parameters obey the strict inequality:

$$T_{\text{heartbeat\_interval}} < T_{\text{hub\_disconnect}} < T_{\text{spoke\_self\_fence}} < T_{\text{hub\_force\_reclaim}}$$

| Parameter | Default Value | Side | Behavior |
| :--- | :--- | :--- | :--- |
| `heartbeat_interval` | **5 s** | Both | Spoke sends `SpokeTelemetry`; Hub replies with `HubHeartbeat`. |
| `hub_disconnect_timeout` | **15 s** (3 missed beats) | Hub | Hub fires `SchedulerEvent::SpokeDisconnected`: marks Spoke offline and moves all leases to `Reclaiming` (no budget released, no re-scheduling). |
| `spoke_self_fence_timeout` | **30 s** | Spoke | If monotonic time since last authenticated `HubHeartbeat` exceeds `30 s`, Spoke autonomously kills all running sandboxes (`destroy_fenced`) and refuses new boots until reconnected. |
| `hub_force_reclaim_timeout` | **45 s** (`>= 30s + 15s skew margin`) | Hub | Only after `45 s` continuous disconnect (guaranteeing Spoke self-fenced or is dead), Hub may transition `Reclaiming` leases via `ForceReclaimFencedLease` (if auto-evict policy is enabled) or permit operator `acr ctl spoke evict --force`. |
| `reconnect_backoff` | **250 ms -> 30 s** (full jitter) | Spoke | Exponential backoff reconnect loop to prevent thundering herd after Hub restarts. |

- **Backpressure & Bounded Queues:** Every Spoke outbound channel in `HubReactor` has a bounded buffer (default: 64 commands). If `try_send` returns `Full` or `Closed`, the connection handler immediately tears down the stream and injects `SchedulerEvent::SpokeDisconnected` into `HubReactor`, preventing a slow Spoke from stalling the single-writer reactor.

---

## 4. Guest Sandbox Networking & Egress Isolation

### 4.1. Linux MicroVM Networking (`CloudHypervisorDriver` / `FirecrackerDriver`)
Each ephemeral microVM receives two strictly segregated communication channels:
1. **Control, Secrets & Remote Cache Channel (`virtio-vsock` + Link-Local Proxy):**
   - `virtio-vsock` (host CID `2`, guest unique CID `>= 3`) delivers sensitive boot secrets (Ephemeral JIT Runner Config, PQC Cache Capability Token) directly into guest RAM without ever writing them to disk or kernel cmdline.
   - `acr-cache` listens on a dedicated `vsock` port (e.g., `vsock://2:9092`) and/or a point-to-point link-local gateway IP `169.254.1.1:9092` bound exclusively to the microVM's isolated TAP interface.
2. **Egress Data Network (`TAP` + Per-VM `netns` + `nftables`/eBPF Policy):**
   - Each microVM runs inside a dedicated Linux network namespace with a point-to-point `/30` subnet (e.g., `100.64.<slot>.1/30` host gateway, `100.64.<slot>.2/30` guest) masqueraded via NAT.
   - **Mandatory Egress Firewall Rules (especially when `strict_vm_isolation == true`):**
     - **ALLOW:** `169.254.1.1:9092` (Local `acr-cache` proxy only).
     - **ALLOW:** DNS resolver proxy on host gateway (filtering out internal split-horizon DNS domains if configured).
     - **DENY:** All RFC1918 (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), RFC6598 (`100.64.0.0/10` except own gateway), IPv6 ULA (`fc00::/7`), link-local (`169.254.0.0/16`, blocking AWS/GCP/Azure metadata `169.254.169.254` except `169.254.1.1:9092`), loopback, and Hub control IP.
     - **ALLOW (Configurable Allowlist / Default External HTTPS):** Public TCP `443` / `80` (or explicit Forge/registry CIDR allowlist for air-gapped enterprises).

### 4.2. macOS Apple Silicon Guest Networking (`DarwinVzDriver`)
> **Security Note:** Apple's default `VZNATNetworkDeviceAttachment` shares the host Mac's routing table, allowing guest VMs to reach internal LAN services unless mitigated.

- **Trusted Internal Jobs (Default Performance Mode):** `VZNATNetworkDeviceAttachment` + host `pf` anchor rules restricting guest bridge subnet from reaching Hub/LAN RFC1918 ranges, plus `VZVirtioSocketDeviceConfiguration` (`vsock`) for secrets and `acr-cache`.
- **Untrusted Fork PRs (`strict_vm_isolation == true`):** Use `VZFileHandleNetworkDeviceAttachment` connected to an embedded in-process Rust user-space virtual switch (`smoltcp`-based NAT/packet filter) that enforces the exact same RFC1918/LAN/metadata blocklist in userspace without requiring root `pfctl` mutations.

### 4.3. Kubernetes Sandbox Networking (`KubeDriver`)
- Each ephemeral job Pod is created in a dedicated job namespace or labeled `acr.io/job-id=<id>`, `acr.io/trust=untrusted-fork|trusted`.
- Automatically paired with a Kubernetes `NetworkPolicy` blocking pod-to-pod lateral traffic, cluster internal DNS/Service CIDRs (except kube-dns and `acr-cache` Service), and cloud metadata IPs.

---

## 5. Remote Cache Data Plane Networking (`acr-cache`)

| Protocol | Endpoint / Binding | Auth Mechanism | Transport Security |
| :--- | :--- | :--- | :--- |
| **Guest -> Local Spoke `acr-cache` (REAPI v2 gRPC)** | `vsock://2:9092` or `169.254.1.1:9092` (per-VM gateway) | `Authorization: Bearer <ML-DSA-65 PQC Cache Token>` | Hardware VM boundary (`vsock`/isolated TAP); optional TLS |
| **Guest -> Local Spoke `acr-cache` (`ACTIONS_CACHE_URL` HTTP)** | `http://169.254.1.1:9093/` (injected via `ACTIONS_CACHE_URL` & `ACTIONS_RESULTS_URL`) | Short-lived per-job PQC Cache Capability Token injected into `ACTIONS_RUNTIME_TOKEN` | Per-VM isolated link-local interface (unroutable off-host) |
| **Spoke `acr-cache` -> Standalone LAN `acr cache` (Optional Tier)** | `TCP :9092` (gRPC REAPI v2) | PQC mTLS + ML-DSA-65 Capability Token | Mandatory TLS 1.3 Hybrid ML-KEM |
| **Spoke/Standalone `acr-cache` -> L2 S3 (MinIO/Ceph/RustFS)** | `https://rustfs.internal:9000` (HTTPS S3 API) | AWS SigV4 + Client-side AES-256-GCM envelope | Mandatory TLS 1.3 Hybrid ML-KEM (via `reqwest >= 0.13` + `rustls 0.23.48`) |

---

## 6. Forge Connectivity (Hub ↔ External/Internal Forges)

1. **GitHub Actions Runner Scale Sets (Recommended Default):**
   - Strictly outbound HTTPS (`443`) long-polling from `acr hub` to GitHub's Actions Broker API (`pipelines.actions.githubusercontent.com` / GHES equivalent).
   - Zero inbound firewall openings needed on Hub.
2. **GitHub Webhooks (Optional Secondary Mode):**
   - Inbound HTTPS listener on Hub (`TCP :8444`, typically behind an enterprise TLS-terminating L7 proxy or direct PQC TLS).
   - Validates `X-Hub-Signature-256` HMAC-SHA256 before queuing; enforces strict request body limit (1 MB) and per-IP rate limits.
3. **Forgejo / Gitea:**
   - Outbound HTTPS polling/API calls from Hub using `reqwest >= 0.13` (`rustls 0.23.48` + `aws-lc-rs`, `prefer-post-quantum`).

---

## 7. Complete Port & Protocol Matrix

| Service | Direction | Port / Socket | Protocol | TLS / Auth | Exposure |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `acr hub` Control Plane | Spoke -> Hub | `TCP/UDP 8443` | gRPC/H2 & QUIC | PQC mTLS (TLS 1.3 + Hybrid ML-KEM) | Internal / VPN / Public (Zero-Trust) |
| `acr hub` Webhook Ingress | Forge -> Hub | `TCP 8444` (Opt) | HTTPS | TLS 1.3 + HMAC-SHA256 | Optional Public / Reverse Proxy |
| `acr hub` Admin API | `acr ctl` -> Hub | Unix Socket `/run/acr/hub.sock` or `TCP 8445` | gRPC | Unix peer cred / PQC mTLS Admin Cert | Localhost / Admin VLAN only |
| `acr hub` / `spoke` Metrics | Scraper -> Node | `TCP 9100` | HTTP/HTTPS | Prometheus / OTLP push | Internal Monitoring VLAN only |
| `acr spoke` Local Cache (REAPI) | Guest -> Spoke | `vsock:9092` / `169.254.1.1:9092` | gRPC | PQC Capability Token | Guest VM isolated link only |
| `acr spoke` Local Cache (Actions) | Guest -> Spoke | `169.254.1.1:9093` | HTTP/1.1 & H2 | PQC Capability Token | Guest VM isolated link only |
| `acr cache` Standalone Server | Spoke -> Cache | `TCP 9092` | gRPC REAPI v2 | PQC mTLS + Capability Token | Private LAN only |
| L2 S3 Object Store | Cache -> S3 | `TCP 9000` / `443` | HTTPS (S3) | PQC TLS 1.3 + AES-256-GCM objects | Private LAN only |
| VMM Control Sockets | `acr spoke` -> VMM | Unix Socket `/run/acr/vmm/<job>.sock` | REST / RPC | `0600` root/acr-user permissions | Host-local only |
