# Architecture Decision Log (`ADR-001`..`ADR-008`) & Open Questions

> **Document ID:** `ACR-DEC-002`  
> **Version:** `2.0`  
> **Status:** Core v0.1 Decisions Resolved; v0.2+ Questions Tracked Below

---

## 1. Resolved Decisions (`v2.0` Architecture Freeze)

| ADR | Decision | Rationale & Evidence |
| :--- | :--- | :--- |
| **`ADR-001`** | **Language: Blood (`v0.0.30`) over Pure x86-64 Assembly** (with Rust as fallback only on hard TLS/musl blocker) | Pure x86-64 NASM ASM (`abedelez/assemblium` model) lacks ARM64/Apple Silicon portability, memory safety, audited crypto, and AI-agent iteration speed. Blood delivers native LLVM performance (proven by `Deepam02/bloodvm`), `0.2s` incremental checks, compiler-enforced Sans-I/O (`caps: []`), built-in model checker (`pkg/verify`), zero 3rd-party dependency tree, and statically linked audited AWS-LC. |
| **`ADR-002`** | **Day-1 Blood Spike Result: PASS (`linux-x64`, `linux-arm64`, `macos-arm64`)** | Empirically verified on `blood v0.0.30`: `macos-arm64` built a `7.0 MB` binary linking only `libSystem.B.dylib`, executed `bsqlite` SQLite + live AWS-LC TLS 1.3 HTTPS GET to GitHub (`200 OK`). `tls.awslc` ships prebuilt static archives for `linux-x64`/`linux-arm64` (glibc >= 2.27) and `macos-arm64`, not `linux-musl`; glibc >= 2.27 covers every Linux server distro and `distroless/cc-debian12` containers cleanly with zero dynamic crypto/TLS libs. |
| **`ADR-003`** | **Working Backwards: GitHub as Console + Outbound HTTP/2 TLS 1.3 (`5s` Heartbeat)** | Eliminates custom Web UI maintenance and inbound webhooks. One outbound TCP HTTP/2 TLS 1.3 transport works transparently across **Solo, Local LAN, Tailscale/Headscale, and Cloudflare One (WARP / HA `cloudflared`)** with zero VPN SDK bloat. |
| **`ADR-004`** | **Primary Mac mini + Linux Driver Pair + Unified `SandboxDriver`** | Primary hardware-isolated pair: **`FirecrackerDriver`** (Linux KVM; also runs `bloodvm` via `vmm_binary`) + **`DarwinVzDriver`** (Mac mini Apple Silicon `Virtualization.framework` + APFS `clonefile`, `<= 2` Darwin VMs + surplus Linux ARM64). Companion drivers behind the same 6-method trait: **`OciDriver`** (60s Mac mini & Linux quickstart), **`IncusDriver`** (Week-1 drop-in bridge for existing Incus home workers), **`SystemdNspawnDriver`** (zero-daemon trusted Linux). |
| **`ADR-005`** | **OpenShell (`ai-openshell/openshell`) Integration** | Adopted as a dedicated first-class **`OpenShellDriver`** for autonomous AI-agent CI jobs and policy-verified secret-free L7 egress mediation; its host-mediated zero-NIC egress design informs `acr`'s strict `EgressFence`. |
| **`ADR-006`** | **Virtax (`boxd-sh/virtax`) License Boundary & Proxmox VE Role** | Virtax's core is source-available (PolyForm Noncommercial, free `<25` people / `<$10M` rev), not OSI open-source; therefore Virtax is supported strictly via `acr`'s out-of-tree Unix-socket **`PluginDriver`** (using Virtax's Apache-2.0 SDK) so `acr` core remains 100% open-source. **Proxmox VE** serves as an **IaC Host Target** (`bpg/proxmox` OpenTofu module) for hosting the lean `1c / 1 GB` Hub VM and Spoke VMs, not as a per-job runner driver. |
| **`ADR-007`** | **In-Language Formal Verification (`pkg/verify`)** | Replaces separate TLA+ drift by exhaustively model-checking `acr_core` directly with Blood's `pkg/verify` (`Spec.explore`) on every `blood test`. |
| **`ADR-008`** | **Universal IaC Distribution Around One `acr.toml`** | Ships first-class **Container (Docker Compose), Ansible, OpenTofu/Terraform, Pulumi (TS), and Kubernetes** deployment artifacts rendering the exact same canonical `acr.toml`. |

---

## 2. Open Questions Deferred to `v0.2`–`v0.5`

1. **Native PQC TLS Shim Timing:** Wait for upstream Blood `pkg/tls` to add `X25519MLKEM768` (`0x11ec` — already reserved in `pkg/tls/types.blood`) and `ML-DSA`, OR ship an optional thin C shim in `acr_crypto` linking AWS-LC 5.19's PQC symbols earlier?
2. **Remote Cache Storage Dedup Policy (`v0.5`):** Keep L2 S3 objects strictly namespace-isolated with AAD binding (default, zero cross-repo leakage), or add opt-in org-wide convergent dedup across trusted private repos?
3. **Hub HA Backend (`v1.5`):** Single-node SQLite WAL (`bsqlite`) is frozen for `v0.1`–`v1.0` (`< 5s` crash recovery); evaluate PostgreSQL (`pkg/sql.pg`) vs embedded Raft for `v1.5`.
4. **Windows Host Spoke Support:** Defer native Windows Hyper-V/MXC Spokes to `v1.0+` unless demand arises.
