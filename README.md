# Action-Runner (`acr`) `v0.2.0`

**Zero-third-party-dependency, formally verified, self-hosted CI/CD runner orchestrator written in [Blood](https://github.com/anomalyco/blood) for 1 to N home servers, Mac minis, bare metal, and Kubernetes.**

- **GitHub is your console:** Uses outbound-only GitHub Actions Runner Scale Sets—no custom web UI to secure, no inbound ports, no static public IP required.
- **Any private network:** Outbound HTTP/2 + TLS 1.3 (`tls.awslc` + `crypto.awslc` statically linked audited AWS-LC) with `5s` heartbeats works seamlessly across **Solo, Local LAN, Tailscale/Headscale, and Cloudflare One (WARP / `cloudflared`)**.
- **Unified `SandboxDriver` layer:** Picks the best native driver automatically for **Mac mini Apple Silicon (`darwin_vz` APFS `clonefile` `<=2` Darwin VMs + surplus Linux ARM64)** and **Linux home servers (`firecracker`/`bloodvm`, `incus`, `systemd_nspawn`, `oci`, `openshell`, `cloud_hypervisor`, `kube`, `plugin`, `exec_sandbox`)**—with fail-closed `nftables` LAN egress fencing.
- **Opt-in AI-agent L7 policy & secret mediation (`v0.2.0`):** Two-mode isolation with zero overhead on standard CI builds—either the native Blood host-side L7 proxy (`acr policy proxy` + `acr egress-fence --proxy-only`) or first-class `OpenShellDriver` (`openshell.io/v1alpha1` YAML compilation). Sandboxes hold only lease-bound `acr_ph_` placeholder tokens; real credentials are injected strictly in host memory for allowlisted `(host, method, path, header)` targets and redacted if echoed back.
- **Compiler-enforced Sans-I/O & formal verification:** `packages/acr_core` and `packages/acr_policy` enforce `caps: []` (zero I/O), verified by Blood's built-in `pkg/verify` and the 5-module TLA+ suite in [tests/tla/](./tests/tla/) (15 checks: 5 ideal models + 10 planted-defect mutants).
- **Deploy however you manage infra:** Single binary (`install.sh`), multi-arch OCI container (`ghcr.io/openenergyiii/action-runner:0.2.0`), **Ansible**, **OpenTofu / Terraform**, **Pulumi**, or **Kubernetes**—all rendering one canonical `acr.toml`.

---

## Install & Quickstart

### Prebuilt Binary (`linux-x64`, `linux-arm64`, `macos-arm64`)
```sh
curl -fsSL https://raw.githubusercontent.com/OpenEnergyIII/action-runner/main/install.sh | sh
acr --version
acr doctor
acr verify
```

### Multi-Arch OCI Image (`linux/amd64`, `linux/arm64`)
```sh
docker pull ghcr.io/openenergyiii/action-runner:0.2.0
docker run --rm ghcr.io/openenergyiii/action-runner:0.2.0 verify
```

### AI-Agent L7 Policy & OpenShell Quickstart (`v0.2.0`)
```sh
# 1. Validate a fail-closed AI-agent policy and dry-run L7 + secret authorization
acr policy validate --file config/acr-agent-policy.example.toml
acr policy test --file config/acr-agent-policy.example.toml \
  --method POST --url https://api.anthropic.com/v1/messages --secret ANTHROPIC_API_KEY

# 2. Mode A: Render proxy-only nftables egress fence (drops direct :80/:443) and run native L7 proxy
acr egress-fence --bridge acrci0 --proxy-only --proxy-endpoint 169.254.1.1:18080
ANTHROPIC_API_KEY=sk-... acr policy proxy \
  --file config/acr-agent-policy.example.toml \
  --listen 127.0.0.1:18080 --job ai-review-1 --gen 1 --secret-from-env ANTHROPIC_API_KEY

# 3. Mode B: Compile strict openshell.io/v1alpha1 policy or run a Spoke on OpenShellDriver
acr policy compile-openshell --file config/acr-agent-policy.example.toml --job ai-review-1 --gen 1
acr spoke --driver openshell --policy-file config/acr-agent-policy.example.toml --hub https://hub.example.com:8443
```

### Build & Verify from Source (Blood `v0.0.30`)
```sh
# 1. Install pinned Blood toolchain (v0.0.30)
curl -fsSL https://blood-lang.org/install.sh | sh -s -- --version 0.0.30
export PATH="$HOME/.blood/bin:$PATH"

# 2. Run typecheck, unit tests, formal proofs, lint, and full outside-in test suites
blood check && blood test && blood lint
bash tests/tla/check.sh
bash tests/fuzz/run.sh
bash tests/sim/run.sh
bash scripts/check-public-surface.sh

# 3. Build native binary and run outside-in black-box E2E tests
blood build acr_cli.main -o .build/acr
bun test tests/e2e/
```

---

## Repository Layout

| Path | Description |
| :--- | :--- |
| [AGENTS.md](./AGENTS.md) | Root agent guide: toolchain, SHA-256 Git note, capability boundaries, invariants & PR gate |
| [workspace.blood](./workspace.blood) | Blood `v0.0.30` workspace manifest & capability grants (11 packages) |
| [packages/acr_core/](./packages/acr_core/) | Pure `caps: []` scheduler FSM, fencing state machine, Apple SLA cap, cache policy & `pkg/verify` proofs |
| [packages/acr_policy/](./packages/acr_policy/) | Pure `caps: []` AI-agent L7 egress evaluator, placeholder secret mediator, response redactor, OpenShell YAML compiler & `pkg/verify` proof |
| [packages/acr_crypto/](./packages/acr_crypto/) | Domain-separated Ed25519 PKI, join/lease/cache tokens, key-rotation `KeyRing` & `pkg/verify` proofs |
| [packages/acr_config/](./packages/acr_config/) | Canonical `acr.toml` parser (`[agent_policy]` + fencing + network presets) & policy file loader |
| [packages/acr_forge/](./packages/acr_forge/) | Outbound GitHub Actions Runner Scale Sets client + JIT minter + Forgejo adapter |
| [packages/acr_net/](./packages/acr_net/) | Hub HTTP control router, live `ConnHandler` reactor, Spoke/`ctl` `HubClient` & host-side L7 `PolicyProxyHandler` |
| [packages/acr_sandbox/](./packages/acr_sandbox/) | Unified 6-method `SandboxDriver`, 8 concrete drivers (incl. strict `OpenShellDriver`), host probe & `proxy_only` `nftables` renderer |
| [packages/acr_store/](./packages/acr_store/) | Event-sourced SQLite WAL persistence (`bsqlite`), zero-split-brain recovery & Spoke crash ledger |
| [packages/acr_cli/](./packages/acr_cli/) | Root `acr` binary (`up`, `hub`, `spoke`, `ctl`, `pki`, `policy`, `doctor`, `verify`, `egress-fence`) wired with AWS-LC |
| [tests/](./tests/AGENTS.md) | Outside-in suites: [tla/](./tests/tla/) (5 specs + 10 mutants), [fuzz/](./tests/fuzz/) (8 targets / 11 tests), [sim/](./tests/sim/) (8 stories), [e2e/](./tests/e2e/) (16 tests), [fixtures/](./tests/fixtures/) |
| [config/](./config/) | Canonical `acr-solo`, `acr-hub`, `acr-spoke`, and `acr-agent-policy` TOML templates |
| [deploy/](./deploy/) | [docker/](./deploy/docker/), [ansible/](./deploy/ansible/), [opentofu/](./deploy/opentofu/), [pulumi/](./deploy/pulumi/), [kubernetes/](./deploy/kubernetes/) |
| [docs/specs/README.md](./docs/specs/README.md) | Complete `v2.0` architecture, networking, security, AI-agent policy (`ACR-SRS-POL-002`), formal verification & ADR suite |
| [docs/plans/v0.2.0-agent-policy-plan.md](./docs/plans/v0.2.0-agent-policy-plan.md) | `v0.2.0` AI-agent policy & `OpenShellDriver` plan (and [v0.1.0-master-plan.md](./docs/plans/v0.1.0-master-plan.md)) |
| [CHANGELOG.md](./CHANGELOG.md) | Release history (`v0.2.0`, `v0.1.0`) |
