# Changelog

All notable changes to Action-Runner (`acr`) are documented in this file.

## [0.2.0] - 2027-01-01

Adds an opt-in, fail-closed **two-mode AI-agent L7 policy & secret-mediation layer** with zero overhead on standard deterministic CI builds and zero third-party dependencies.

### Added
- **Pure Policy & Credential-Mediation Engine (`packages/acr_policy`, `caps: []`):**
  - Fail-closed TOML parser & validator (`default_action = "deny"`, no wildcard secret hosts, no private-destination wildcards).
  - URL/path normalization and anti-spoofing defenses (`@` userinfo spoofing, `..`/`%2e%2e` traversal, boundary-safe path prefixes, private/RFC1918/Tailscale CGNAT/cloud-metadata IP rejection).
  - Lease-bound opaque placeholder minting (`acr_ph_<job>_g<gen>_<VAR>`), host-side credential substitution strictly on authorized `(host, method, path, header)`, multi-channel exfiltration blocking (URL/query/body/wrong-header/cross-lease/revoked-lease), and upstream response secret redaction (`[REDACTED:ACR_SECRET]`).
  - YAML-injection-safe `openshell.io/v1alpha1` `SandboxPolicy` compiler and live `pkg/verify` behavioral model check.
- **Live Host-Side L7 Proxy & CLI (`acr_net/policy_proxy.blood`, `acr policy`):**
  - New `acr policy validate`, `acr policy test`, `acr policy compile-openshell`, and `acr policy proxy` commands (`/_acr/health`, `/_acr/audit`, `/_acr/revoke`, secret-free JSONL audit logging).
  - Extended `acr egress-fence --proxy-only --proxy-endpoint <ip:port>` to drop direct outbound `:80/:443` traffic and permit only the host mediation proxy.
- **First-Class `OpenShellDriver` & `[agent_policy]` Config:**
  - Added `[agent_policy]` config table in `acr.toml`, `acr spoke --policy-file` / `--openshell-bin`, compiled strict `SandboxPolicy` manifests, and hard refusal of raw secrets in sandbox CLI `--env` arguments.
  - Added example policy [`config/acr-agent-policy.example.toml`](./config/acr-agent-policy.example.toml), spec [`docs/specs/10-srs-agent-policy-openshell.md`](./docs/specs/10-srs-agent-policy-openshell.md), and execution plan [`docs/plans/v0.2.0-agent-policy-plan.md`](./docs/plans/v0.2.0-agent-policy-plan.md).
- **Expanded Formal Verification, Fuzzing, Simulator & Outside-In E2E Coverage:**
  - TLA+ `tests/tla/agent_policy/AcrAgentPolicy.tla` + 4 planted-defect mutants (`15/15` checks passing).
  - 3 shrinking policy/URL/YAML fuzz targets + `tests/fuzz/corpus/policy/` (`11/11` fuzz tests passing).
  - 3 deterministic fault-injection simulator stories (`8/8` passing).
  - Live binary E2E suite `tests/e2e/agent-policy.test.ts` (`16/16` E2E tests passing).

### Changed
- Trimmed ~99% of redundant code comments across the codebase, retaining ~1% critical security/invariant notes.

## [0.1.0] - 2027-01-01

Initial public release of **Action-Runner (`acr`)**, a zero-third-party-dependency, formally verified, self-hosted CI/CD runner orchestrator written in Blood (`v0.0.30`).

### Added
- **Control Plane & Worker Architecture (`acr`):** Single native binary supporting Solo (`acr up`), Hub (`acr hub`), and outbound-only Spoke (`acr spoke`) modes, plus `acr doctor`, `acr verify`, `acr pki`, and `acr ctl`.
- **Verified Scheduler & Fencing Core (`acr_core`):** Pure `caps: []` state machine with `5s / 15s / 30s / 45s` heartbeat, disconnect, self-fence, and force-reclaim invariants, Apple Silicon `<=2` Darwin VM SLA cap, and untrusted fork VM isolation.
- **Configuration & Persistence (`acr_config`, `acr_store`):** Canonical `acr.toml` parser with fencing inequality and Cloudflare One `< 45s` heartbeat validation, backed by event-sourced SQLite WAL storage.
- **Security & Networking (`acr_crypto`, `acr_forge`, `acr_net`):** Audited AWS-LC (`crypto.awslc` / `tls.awslc`) signing and TLS 1.3, domain-separated join/lease/attestation tokens, outbound GitHub Actions Runner Scale Sets polling & JIT minting, and `/v2/ctl/*` Admin API.
- **Unified Sandbox Drivers (`acr_sandbox`):** Support for `darwin_vz`, `firecracker`/`bloodvm`, `incus`, `systemd_nspawn`, `oci`, `openshell`, and Unix-socket plugins with fail-closed `nftables` RFC1918 egress fencing.
- **Outside-In Testing Suite (`tests/`):**
  - Testing guide (`tests/AGENTS.md`) and synthetic Scale Set / TOML fixtures (`tests/fixtures/`).
  - TLA+ formal specifications and planted-defect mutants (`tests/tla/`).
  - Property-based shrinking fuzz manifest, seed corpora, and runner (`tests/fuzz/`).
  - Deterministic fault-injection simulator stories (`tests/sim/`).
  - Black-box Bun E2E tests against the compiled `.build/acr` binary (`tests/e2e/`).
- **CI, Release & Deployment:**
  - `scripts/check-public-surface.sh` public-surface leak checker.
  - POSIX SHA-256-verified installer (`install.sh`) for `linux-x64`, `linux-arm64`, and `macos-arm64`.
  - GitHub Actions CI (`.github/workflows/ci.yml`) and Release (`.github/workflows/release.yml`) workflows publishing `.tar.gz` archives, `SHA256SUMS.txt`, and `ghcr.io/openenergyiii/action-runner`.
  - Deployment manifests under `deploy/{docker,ansible,opentofu,pulumi,kubernetes}`.
