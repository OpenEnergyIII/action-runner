# SRS — Security & Post-Quantum Cryptography (PQC) Architecture (`acr`)

> **Document ID:** `ACR-SRS-SEC-001`  
> **Version:** `1.0-draft`  
> **Standards Alignment:** NSA CNSA 2.0, NIST FIPS 203 (ML-KEM), FIPS 204 (ML-DSA), FIPS 205 (SLH-DSA), Rust Foundation PQC Guidance (*"Rust, Post-Quantum Cryptography, and You"*), OWASP ASVS v5.0  
> **Parent Reference:** [System Architecture](file:///home/nhattran/Desktop/Me/action-runner/docs/spec/02-srs-architecture.md)

---

## 1. Security Objectives & Threat Model

`acr` operates in high-risk CI/CD environments where untrusted third-party code (public fork PRs, third-party build scripts, compromised dependencies) runs inside corporate infrastructure alongside sensitive proprietary builds and signing pipelines.

### 1.1. Threat Matrix (STRIDE + CI-Specific & Quantum Threats)

| Threat ID | Threat Scenario | Attack Vector | `acr` Architectural Countermeasure |
| :--- | :--- | :--- | :--- |
| **T-01** | **Harvest Now, Decrypt Later (HNDL)** | Passive adversary captures Hub ↔ Spoke streams (containing ephemeral JIT configs, build logs, L2 cache) to decrypt later with a CRQC. | Mandatory TLS 1.3 Hybrid ML-KEM (`X25519MLKEM768` / `SECP256R1MLKEM768`) + AES-256-GCM at rest. Zero classical-only fallback when `require_hybrid_kem = true`. |
| **T-02** | **Untrusted Fork PR Sandbox Escape** | Malicious PR executes kernel/container breakout exploit to steal host credentials or pivot across LAN. | Mandatory `strict_vm_isolation = true` forcing hardware KVM (`Cloud Hypervisor`/`Firecracker`), Apple `Virtualization.framework`, or K8s `kata`/`gvisor`; egress firewall blocking RFC1918/Hub/metadata; zero Forge PATs on Spoke. |
| **T-03** | **Remote Cache Poisoning** | Malicious PR writes backdoored compiled binaries/objects into `main` cache namespace to compromise production releases. | ML-DSA-65 signed Cache Capability Tokens enforcing strict namespace segregation (`write_namespace = "isolated/<head_scope>"`), AES-256-GCM AAD namespace binding in L2 S3, and formal proof in `AcrCacheIsolation.tla`. |
| **T-04** | **Lease / Cache Token Replay or Cross-Spoke Forwarding** | Compromised guest VM extracts its cache token or compromised Spoke forwards a lease token to an unauthorized machine. | Tokens are cryptographically bound to `bound_spoke_pubkey_fp`, `job_id`, `generation`, `repo_scope`, `jti`, and short `expires_at_s`; Hub immediately revokes/fences on job end or disconnect. |
| **T-05** | **Supply Chain / Base Image Tampering** | Attacker compromises image mirror or injects trojanized toolchain on macOS (where `cargo` lacks default PQC transport). | Internal PQC downloader (`reqwest 0.13` / `ureq 3.6` + `rustls 0.23.48`) + mandatory dual-signature verification (**ML-DSA-87 + SLH-DSA**) before mounting EROFS or cloning APFS base images. |
| **T-06** | **Forge Credential Exfiltration from Worker** | Attacker compromises a Spoke host to dump GitHub App Private Key or Forgejo Admin PAT. | Zero-trust split: Forge secrets exist ONLY encrypted (AES-256-GCM) on the Hub. Spokes only receive single-job, single-use JIT configs injected into guest RAM via `vsock`/MMDS. |
| **T-07** | **Legacy Crypto Dependency Regression** | A transitive Cargo crate silently pulls in `ring`, `native-tls`, or disables `prefer-post-quantum` in `rustls`. | Automated CI gate (`scripts/verify-pqc.sh` + `cargo-deny` ban list + `cargo-audit`) blocking any PR violating PQC dependency invariants. |
| **T-08** | **Split-Brain / Ghost Runner Replay** | Network partition causes two Spokes to run the same CI job simultaneously or stale Spoke reports false completion. | Monotonic `generation` numbers + Spoke self-fencing watchdog + Hub fencing state machine formally verified in `AcrScheduler.tla`. |

---

## 2. Post-Quantum Cryptography (PQC) Standards Matrix

| Subsystem / Layer | Prohibited Legacy Primitives | Mandatory `acr` PQC Primitive | NIST / IETF Standard | Rust Crates |
| :--- | :--- | :--- | :--- | :--- |
| **TLS 1.3 / QUIC Key Exchange** | Standalone X25519 / P-256 / RSA-KEX | **Hybrid ML-KEM:** `X25519MLKEM768` (primary), `SECP256R1MLKEM768` (secondary) | FIPS 203 | `rustls >= 0.23.48` (`aws-lc-rs`, `prefer-post-quantum`), `quinn` (`rustls-aws-lc-rs`) |
| **Node Identity & mTLS PKI** | Standalone RSA-2048 / P-256 / Ed25519 | **ML-DSA-65 / ML-DSA-87** (with Crypto-Agile Dual-Layer Attestation; see §3.1) | FIPS 204 | `rcgen` (`aws_lc_rs`), `ml-dsa` (RustCrypto) |
| **Lease & Cache Capability Tokens** | JWT RS256 / ES256 / HS256 | **Binary/CBOR Token signed with ML-DSA-65** (domain-separated) or **BLAKE3 Keyed MAC** (256-bit) | FIPS 204 | `ml-dsa`, `blake3` |
| **Base VM Image & EROFS Bundle Signing** | Ed25519 / GPG RSA | **Dual Signature: ML-DSA-87 + SLH-DSA (SHAKE-256s/f)** (lattice + hash-based hedge for long-term artifacts) | FIPS 204 + FIPS 205 | `ml-dsa`, `slh-dsa` |
| **Encryption at Rest (Secrets, L2 S3 Cache)** | AES-128-GCM / ChaCha20-128 | **AES-256-GCM** (>= 128-bit post-quantum security against Grover's algorithm) + **HKDF-SHA-384** | NIST SP 800-38D | `aws-lc-rs` (`aead::AES_256_GCM`) |
| **Content-Addressable Hashing (CAS & Audit Chain)** | SHA-1 / MD5 / plain SHA-256 (internal) | **BLAKE3-256** (internal CAS, pubkey fingerprints, audit chain) & **SHA-384** (for external compatibility; SHA-256 permitted strictly as external Bazel REAPI v2 wire digest alias) | FIPS 180-4 / BLAKE3 | `blake3`, `sha2` |

### 2.1. Hard Dependency Bans (Enforced via `deny.toml` & `verify-pqc.sh`)
- **BANNED:** `ring` (no PQC support, deprecated by `rustls`).
- **BANNED:** `native-tls`, `security-framework` (macOS Secure Transport lacks PQC).
- **BANNED:** `openssl-sys < 0.9.110` (must require OpenSSL >= 3.5 if any transitive C library links OpenSSL).
- **MANDATORY:** Every instance of `rustls` in `cargo tree --workspace` MUST be `>= 0.23.48` with features `aws-lc-rs` and `prefer-post-quantum` enabled.
- **CRITICAL FIX from Initial Blueprint:** In `acr-crypto::build_pqc_mtls_server_config`, when `security.pqc.require_hybrid_kem = true` (default), `kx_group::X25519` MUST be **removed** from `provider.kx_groups` so a downgrade attacker cannot force classical-only ECDHE!

---

## 3. Crypto-Agile Internal PKI & Spoke Enrollment

### 3.1. Handling X.509 ML-DSA Evolution Safely (Crypto-Agile Design)
While `rustls >= 0.23.48` + `aws-lc-rs` fully supports Hybrid ML-KEM (`X25519MLKEM768` / `SECP256R1MLKEM768`) in TLS 1.3 today, X.509 certificate verification for pure ML-DSA OIDs across `rustls-webpki` and `rcgen` is rapidly maturing. `acr` therefore implements **Defense-in-Depth Dual-Layer Node Authentication**:
1. **Transport Layer (TLS 1.3 mTLS):** Always negotiates **Hybrid ML-KEM** key exchange + mTLS certificate authentication (using native ML-DSA X.509 certs where enabled via `pqc-x509-mldsa`, or ECDSA P-384 X.509 certs bridged with Layer 2 below).
2. **Application Layer (Mandatory ML-DSA-65 Mutual Handshake Binding):** Immediately upon opening the `ConnectSpoke` stream, Hub and Spoke perform a 1-RTT mutual **ML-DSA-65 challenge-response bound to the TLS 1.3 exporter secret (`RFC 5705` / `export_keying_material`)**.
   - Even if classical X.509 certificates are used during transition, an attacker with a quantum computer STILL cannot impersonate a Spoke or Hub because they cannot forge the ML-DSA-65 signature over the TLS channel binding!

### 3.2. Spoke Enrollment (Join Token) & Rotation Lifecycle
1. **Cluster Bootstrap (`acr pki init`):**
   - Generates offline Root CA keypair (**ML-DSA-87**) + Hub intermediate CA (**ML-DSA-65**) + Hub Lease Signing Keypair (**ML-DSA-65**) + Hub Master KEK (256-bit key sealed via OS keychain, KMS, or operator passphrase Argon2id).
2. **Spoke Enrollment (`acr pki issue-join-token --spoke <id> --ttl 15m`):**
   - Hub issues a single-use, short-lived, ML-DSA-65 signed **Join Token** containing `(cluster_id, spoke_id, root_ca_fp, one_time_nonce, expires_at)`.
   - Operator runs `acr spoke enroll --join-token <token> --hub https://hub:8443`.
   - Spoke generates its own **ML-DSA-65** keypair locally (private key never leaves the Spoke; optionally hardware-backed via Linux TPM 2.0 or macOS Secure Enclave for KEK wrapping), submits CSR + Join Token over Hybrid ML-KEM TLS pinned to `root_ca_fp`, and receives its signed mTLS certificate.
3. **Zero-Downtime Key & Certificate Rotation:**
   - Spoke certs default to **30-day TTL** with automatic renewal at 50% lifetime (day 15) over the active PQC mTLS stream.
   - Hub ML-DSA-65 Lease Signing Keys support overlapping `key_id` verification (Hub publishes `[current_vk, previous_vk]` during rotation window; modeled in `AcrPkiRotation.tla`).
4. **Immediate Revocation (`acr pki revoke --spoke <id>`):**
   - Hub records revocation in `pki_certificates`, drops the active gRPC/QUIC stream, triggers `SpokeDisconnected` fencing, and rejects any future reconnect presenting that `pubkey_fp` or cert serial.

---

## 4. PQC Lease & Cache Capability Token Specification (Hardened)

> **Security Fixes Applied vs Initial Blueprint:**
> 1. Added mandatory `token_version`, `jti` (unique nonce), `issued_at_s`, `expires_at_s`, `repo_scope`, `hub_key_id`, and `is_untrusted_fork` fields to prevent infinite replay of stolen cache tokens.
> 2. Fixed the cache namespace mismatch bug from the initial `acr-fsm` draft: PR jobs now both **write to** and **read from** `isolated/<repo_scope>/<head_scope>` (with read-only fallback to `protected/<repo_scope>/<base_branch>`), ensuring PR builds hit their own isolated cache while remaining 100% blocked from writing to protected branches.

### 4.1. Canonical Token Claims (`PqcLeaseClaimsV1`)
```rust
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PqcLeaseClaimsV1 {
    pub version: u8,                         // = 1
    pub jti: [u8; 16],                       // Unique random token ID (anti-replay & audit)
    pub hub_key_id: u32,                     // Supports zero-downtime Hub ML-DSA key rotation
    pub job_id: String,
    pub spoke_id: String,
    pub generation: u64,                     // Monotonic fencing generation from acr-fsm
    pub bound_spoke_pubkey_fp: [u8; 32],     // BLAKE3-256 of assigned Spoke's ML-DSA-65 verifying key
    pub repo_scope: String,                  // e.g., "github:org/repo" (prevents cross-repo cache leaks)
    pub is_untrusted_fork: bool,
    pub strict_vm_isolation: bool,
    pub cache_read_namespaces: Vec<String>,  // Ordered read search path
    pub cache_write_namespace: String,       // Single authorized write namespace (empty = read-only)
    pub issued_at_s: u64,                    // Unix epoch seconds
    pub expires_at_s: u64,                   // Hard ceiling (e.g., issued_at_s + job_max_duration)
}
```

### 4.2. Domain-Separated ML-DSA-65 Signing & Verification
- **Canonical Encoding:** Deterministic CBOR (RFC 8949 Core Deterministic Encoding) or canonical length-prefixed binary (preferred over `serde_json` to eliminate JSON parser differentials).
- **Domain Separation Prefix:**
  - Lease Token: `b"ACR-PQC-LEASE-V1-MLDSA65:" || payload_bytes`
  - Cache Sub-Token (scoped only for guest VM -> `acr-cache`, omitting Hub-internal fields): `b"ACR-PQC-CACHE-V1-MLDSA65:" || cache_payload_bytes`
- **Verification Checklist (Spoke & `acr-cache`):**
  1. Look up `hub_verifying_key` by `hub_key_id` (reject unknown/retired keys).
  2. Verify ML-DSA-65 signature over `domain_prefix || payload_bytes`.
  3. Assert `claims.bound_spoke_pubkey_fp == local_spoke_pubkey_fp`.
  4. Assert `now_unix_s >= claims.issued_at_s - 30` and `now_unix_s < claims.expires_at_s` (bounded clock skew).
  5. For `acr-cache` writes: assert target namespace `== claims.cache_write_namespace` (and `!claims.cache_write_namespace.is_empty()`).
  6. For `acr-cache` reads: assert target namespace `∈ claims.cache_read_namespaces`.
  7. Assert the `(job_id, generation)` lease is currently `Active` on this Spoke (instant revocation the moment the job exits!).

### 4.3. Branch & Fork Cache Isolation Policy Table

| Job Source | `is_untrusted_fork` | `read_namespaces` (Priority Order) | `write_namespace` | Isolation Mode |
| :--- | :--- | :--- | :--- | :--- |
| Protected branch (`main`, `release/*`) | `false` | `["protected/<repo>/<base_branch>"]` | `"protected/<repo>/<base_branch>"` | Standard (VM or trusted rootless OCI if enabled) |
| Internal feature branch PR | `false` | `["isolated/<repo>/<head_scope>", "protected/<repo>/<base_branch>"]` | `"isolated/<repo>/<head_scope>"` | Standard (VM recommended) |
| External Fork PR | `true` | `["isolated/<repo>/fork/<head_scope>", "protected/<repo>/<base_branch>"]` | `"isolated/<repo>/fork/<head_scope>"` (or read-only if policy dictates) | **Mandatory Hardware VM** (`strict_vm_isolation = true`) + strict egress firewall |

---

## 5. Base Image & Toolchain Dual-Signature Verification

Before any Spoke mounts an EROFS toolchain bundle or clones a macOS/Linux VM base image:
1. Spoke reads the accompanying detached manifest `<image>.acr-sig.json` containing:
   - `artifact_blake3` (`[u8; 32]`), `artifact_sha384` (`[u8; 48]`), `size_bytes`, `built_at_s`, `signer_key_ids`.
   - `sig_mldsa87` (NIST FIPS 204 ML-DSA-87 signature over manifest hash).
   - `sig_slhdsa` (NIST FIPS 205 SLH-DSA stateless hash-based signature over manifest hash).
2. **Both signatures MUST verify** against pinned cluster Release Signing Verifying Keys configured on the Spoke. If either fails or the streaming BLAKE3 digest of the image differs, boot is aborted and a `SecurityAlert` telemetry event is emitted to Hub.
3. **macOS/Windows Supply Chain Protection:** Because `cargo` does not yet default to PQC TLS on macOS/Windows, image-builder tooling (`acr image pull/verify`) uses `acr`'s own `reqwest >= 0.13` + `rustls 0.23.48` (`aws-lc-rs`, `prefer-post-quantum`) downloader + dual-signature verification.

---

## 6. Secrets Lifecycle & Zero-Leak Guarantees

1. **At Rest on Hub:** GitHub App Private Keys (PEM), Forgejo PATs, Webhook Secrets, and L2 S3 credentials are stored in SQLite encrypted with **AES-256-GCM** using a Hub Master Key supplied via environment/file descriptor, HashiCorp Vault/KMS, or OS keyring (never hardcoded in TOML plaintext in production).
2. **In Transit to Spoke:** Ephemeral JIT configs are sent only inside PQC mTLS `LaunchLease` frames, held solely in zeroizing memory (`zeroize` crate) on the Spoke.
3. **Into Guest Sandbox:** Injected exclusively via `virtio-vsock` or Firecracker MMDS into guest RAM (`/run/acr-secrets`, `tmpfs` with `0400` permissions) — **never** baked into VM disk images, **never** passed on `/proc/cmdline`, and **never** logged in stdout/metrics/OTel spans.
4. **Destruction:** When `destroy_fenced()` executes, VM memory is reclaimed by the OS hypervisor, `tmpfs` vanishes, and CoW disk blocks are unlinked/discarded (`BLKDISCARD` / `F_PUNCHHOLE` / APFS unlink).

---

## 7. Automated PQC & Security CI Gates

Every Pull Request and release build in `action-runner` MUST pass:
1. **`scripts/verify-pqc.sh`:**
   - Verifies every `rustls` entry in `cargo tree --workspace` is `>= 0.23.48` with `prefer-post-quantum` and without `ring`.
   - Verifies zero occurrences of `ring` or `native-tls` anywhere in the dependency graph.
   - Verifies any `openssl-sys` (if ever present transitively) is `>= 0.9.110` (OpenSSL 3.5+).
2. **`cargo deny check`:** Enforces license allowlist, bans `ring` / `native-tls` / `rustls-native-certs` (if unvetted), and checks RustSec advisories.
3. **`cargo audit`:** Zero unpatched security vulnerabilities.
4. **Formal Security Property Verification:** `everystate specs/AcrCacheIsolation.tla` and `everystate specs/AcrPkiRotation.tla` pass with 0 counterexamples.
