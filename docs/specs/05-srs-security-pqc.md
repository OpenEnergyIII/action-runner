# SRS — Security, Audited Cryptography & PQC Evolution (`acr`)

> **Document ID:** `ACR-SRS-SEC-002`  
> **Version:** `2.0`  
> **Parent Reference:** [02-srs-architecture.md](./02-srs-architecture.md)

---

## 1. Security Posture & Zero-Unaudited-Crypto Rule

An action-runner control plane holds GitHub App private keys / PATs, mints single-use JIT runner tokens, and executes arbitrary repository code inside private home or corporate LANs. Therefore:
- **Zero Hand-Rolled / Unaudited Crypto in Production:** Blood's `tls.Unaudited` and `crypto.Unaudited` are permitted **only in unit tests**. Production binaries MUST wire `tls.awslc.Sys` + `tls.awslc.Live` and `crypto.awslc.Sys` + `crypto.awslc.Live`, which statically link **audited AWS-LC** (`v5.19.0-1`) directly into the `acr` binary with zero runtime `libssl`/`libcrypto` dependencies.
- **Explicit FFI Boundary:** Only the root binary (`acr_cli`) grants `allow_ffi: true` for `tls.awslc` / `crypto.awslc`. `acr_core` enforces `caps: []` with zero `std.Unsafe` and zero FFI.
- **No Ambient Trust Stores on Internal Links:** Spoke <-> Hub TLS connections configure an explicit `tls.TrustStore` pinned strictly to the cluster Root CA (never system roots).

---

## 2. Threat Matrix & Countermeasures

| ID | Threat | Countermeasure |
| :--- | :--- | :--- |
| **T-01** | **Untrusted Fork PR Sandbox Escape** | Scheduler (`acr_core`) enforces `strict_vm_isolation`: untrusted fork PRs NEVER schedule onto shared-kernel drivers (`systemd_nspawn`, plain `oci`, LXC `incus`); only hardware KVM (`firecracker`, `cloud_hypervisor`), Apple `darwin_vz`, `openshell` (VM), or K8s `kata`/`gvisor`. |
| **T-02** | **CI Job Pivoting onto Home LAN / Control Plane** | Mandatory `nftables` / `pf` / OpenShell supervisor `EgressFence` dropping `100%` of RFC1918, CGNAT/Tailscale, metadata (`169.254.169.254`), sibling sandboxes, and Hub subnets. |
| **T-03** | **Forge Secret Exfiltration from Compromised Worker** | Zero long-lived Forge keys (GitHub App PEMs / PATs) ever touch a Spoke. Spokes receive only single-job, single-use ephemeral JIT configs injected into guest RAM (`vsock`/MMDS/`tmpfs` `0400`) and destroyed on exit. |
| **T-04** | **Remote Cache Poisoning** | Signed per-lease capability tokens segregate PR writes strictly to `isolated/<repo>/<head_scope>` (or `isolated/<repo>/fork/<head_scope>`) while allowing read-only fallback to `protected/<repo>/<base_branch>`; formally proven in `acr_core` (`ProtectedBranchNeverPoisoned`). |
| **T-05** | **Split-Brain / Stale Spoke Replay** | Monotonic lease `generation` + `30s` Spoke self-fencing watchdog + `45s` Hub force-reclaim + token binding to `(job_id, generation, spoke_pubkey_fp, jti, expires_at_s)`. |
| **T-06** | **Quantum "Harvest Now, Decrypt Later" (PQC Path)** | Crypto-agile Dual-Layer architecture (below): TLS 1.3 via AWS-LC today + upgrade to `X25519MLKEM768` & `ML-DSA-65/87` + `SLH-DSA` image signatures as Blood exposes AWS-LC's PQC symbols (or via optional thin AWS-LC shim). |

---

## 3. Crypto-Agile Authentication & PQC Upgrade Roadmap

### 3.1. Why Dual-Layer Node Authentication Works Seamlessly on Blood `v0.0.30`
Inspecting Blood `v0.0.30` (`pkg/tls/types.blood` & `pkg/tls/awslc`) confirmed:
- `tls.awslc` enforces strict TLS 1.3 (`X25519`, `Secp256r1`, `Secp384r1`), SAN-only verification, explicit `TrustStore`, and zero `OPENSSL_CONF` loading.
- Native TLS client-certificate mTLS and `X25519MLKEM768` (`0x11ec`) are planned upstream in `pkg/tls`.

Accordingly, `acr` uses **Dual-Layer Mutual Authentication** from day 1:
1. **Layer 1 (Transport):** TLS 1.3 (`tls.awslc`) pinning the Hub server cert to the cluster's explicit `TrustStore` Root CA.
2. **Layer 2 (Application-Level Mutual Attestation):** On stream open, Hub issues a 32-byte random challenge nonce; Spoke signs `(domain_sep || cluster_id || spoke_id || nonce || timestamp)` with its enrolled private key (`Ed25519` / `ECDSA-P384` in v0.1, upgrading seamlessly to **`ML-DSA-65`** via `alg_id` field).
3. **Zero-Downtime Key Rotation & Immediate Revocation:**
   - Every capability token carries `hub_key_id`, `jti`, `bound_spoke_pubkey_fp`, `generation`, `issued_at_s`, and `expires_at_s`.
   - `acr pki revoke --spoke <id>` drops the Spoke stream, fires `SpokeDisconnected`, and rejects future authentications for that fingerprint immediately.

### 3.2. Branch & Fork Cache Isolation Policy

| Job Source | `is_untrusted_fork` | `read_namespaces` | `write_namespace` | Isolation |
| :--- | :---: | :--- | :--- | :--- |
| Protected branch (`main`, `release/*`) | `false` | `["protected/<repo>/<base>"]` | `"protected/<repo>/<base>"` | Any configured driver |
| Internal PR branch | `false` | `["isolated/<repo>/<head>", "protected/<repo>/<base>"]` | `"isolated/<repo>/<head>"` | Any configured driver (VM recommended) |
| External Fork PR | `true` | `["isolated/<repo>/fork/<head>", "protected/<repo>/<base>"]` | `"isolated/<repo>/fork/<head>"` | **Mandatory `strict_vm_isolation = true`** + strict egress fence |

---

## 4. Secrets Handling

1. Hub secrets (GitHub App PEM, PAT, S3 keys) are injected via environment variables (`env:ACR_*`), files (`file:/run/secrets/...`), `sops exec-env`, or OS secret stores (`systemd-creds` / macOS Keychain)—never committed in plaintext `acr.toml`.
2. In Blood code, all secret strings/keys use `std.Redacted<T>` so logs, `Show`, and error diagnostics **cannot** leak credentials.
3. Inside sandboxes, JIT configs live strictly in RAM (`vsock`/MMDS/`tmpfs`) and never touch persistent disk images or `/proc/cmdline`.
