# Action-Runner (`acr`)

**Zero-third-party-dependency, formally verified, self-hosted CI/CD runner orchestrator written in [Blood](https://github.com/anomalyco/blood) for 1 to N home servers, Mac minis, bare metal, and Kubernetes.**

- **GitHub is your console:** Uses outbound-only GitHub Actions Runner Scale Sets—no custom web UI to secure, no inbound ports, no static public IP required.
- **Any private network:** Outbound HTTP/2 + TLS 1.3 (`tls.awslc` + `crypto.awslc` statically linked audited AWS-LC) with `5s` heartbeats works seamlessly across **Solo, Local LAN, Tailscale/Headscale, and Cloudflare One (WARP / `cloudflared`)**.
- **Unified `SandboxDriver` layer:** Picks the best native driver automatically for **Mac mini Apple Silicon (`darwin_vz` APFS `clonefile` `<=2` Darwin VMs + surplus Linux ARM64)** and **Linux home servers (`firecracker`/`bloodvm`, `incus`, `systemd_nspawn`, `oci`, `openshell`, `cloud_hypervisor`, `kube`, `plugin`, `exec_sandbox`)**—with fail-closed `nftables` LAN egress fencing.
- **Compiler-enforced Sans-I/O & formal verification:** `packages/acr_core` and `packages/acr_policy` enforce `caps: []` (zero I/O), verified by both Blood's built-in `pkg/verify` and the 5-module TLA+ suite in [tests/tla/](./tests/tla/) (including 10 planted-defect mutants).
- **Opt-in AI-agent L7 policy & secret mediation (`v0.2.0`):** Host-side Blood L7 proxy (`acr policy proxy`) + `nftables --proxy-only` egress fencing + `OpenShellDriver` policy compilation ensure autonomous AI agents never hold raw secrets or exfiltrate over public `:443`.
- **Deploy however you manage infra:** Single binary (`install.sh`), OCI container (`docker compose`), **Ansible**, **OpenTofu / Terraform**, **Pulumi**, or **Kubernetes**—all rendering one canonical `acr.toml`.

---

## Install & Quickstart

### Prebuilt Binary (`linux-x64`, `linux-arm64`, `macos-arm64`)
```sh
curl -fsSL https://raw.githubusercontent.com/OpenEnergyIII/action-runner/main/install.sh | sh
acr doctor
acr verify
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

# 3. Build native binary and run outside-in black-box E2E tests
blood build acr_cli.main -o .build/acr
bun test tests/e2e/
```

---

## Repository Layout

| Path | Description |
| :--- | :--- |
| [workspace.blood](./workspace.blood) | Blood `v0.0.30` workspace manifest & capability grants |
| [packages/acr_core/](./packages/acr_core/) | Pure `caps: []` scheduler FSM, fencing state machine, cache policy & `pkg/verify` formal proofs |
| [packages/acr_policy/](./packages/acr_policy/) | Pure `caps: []` AI-agent L7 egress evaluator, placeholder secret mediator, response redactor & OpenShell YAML compiler |
| [packages/acr_crypto/](./packages/acr_crypto/) | Domain-separated Ed25519 PKI, join tokens, lease/cache tokens, key-rotation `KeyRing` & `pkg/verify` proofs |
| [packages/acr_config/](./packages/acr_config/) | Canonical `acr.toml` parser, fencing inequality & network preset validator |
| [packages/acr_forge/](./packages/acr_forge/) | Outbound GitHub Actions Runner Scale Sets client + JIT minter + Forgejo adapter |
| [packages/acr_net/](./packages/acr_net/) | Hub HTTP control router, live `ConnHandler` reactor, Spoke/`ctl` `HubClient` |
| [packages/acr_sandbox/](./packages/acr_sandbox/) | Unified 6-method `SandboxDriver`, 8 concrete drivers, Mac mini/Linux probe & `nftables` fence renderer |
| [packages/acr_store/](./packages/acr_store/) | Event-sourced SQLite WAL persistence (`bsqlite`), zero-split-brain recovery & Spoke crash ledger |
| [packages/acr_cli/](./packages/acr_cli/) | Root `acr` binary (`up`, `hub`, `spoke`, `ctl`, `pki`, `policy`, `doctor`, `verify`, `egress-fence`) wired with AWS-LC |
| [tests/](./tests/AGENTS.md) | Outside-in test suites: [tla/](./tests/tla/) (5 TLA+ specs + 10 mutants), [fuzz/](./tests/fuzz/), [sim/](./tests/sim/), [e2e/](./tests/e2e/), [fixtures/](./tests/fixtures/) |
| [config/](./config/) | Canonical `acr-solo`, `acr-hub`, `acr-spoke`, and `acr-agent-policy` TOML templates |
| [deploy/](./deploy/) | [docker/](./deploy/docker/), [ansible/](./deploy/ansible/), [opentofu/](./deploy/opentofu/), [pulumi/](./deploy/pulumi/), [kubernetes/](./deploy/kubernetes/) |
| [docs/specs/README.md](./docs/specs/README.md) | Complete `v2.0` architecture, networking, security, AI-agent policy, formal verification & ADR suite |
| [docs/plans/v0.2.0-agent-policy-plan.md](./docs/plans/v0.2.0-agent-policy-plan.md) | `v0.2.0` AI-agent policy & `OpenShellDriver` plan (and [v0.1.0-master-plan.md](./docs/plans/v0.1.0-master-plan.md)) |
