# Changelog

All notable changes to Action-Runner (`acr`) are documented in this file.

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
