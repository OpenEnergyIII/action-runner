# Action-Runner (`acr`) — Repository Agent Guide (`v0.2.0`)

Action-Runner (`acr`) is a zero-third-party-dependency, formally verified, self-hosted CI/CD runner orchestrator written in **Blood `v0.0.30`** (`workspace.blood`).

---

## 1. Toolchain & Repository Quirks

- **Blood toolchain:** Pinned to `v0.0.30` (`$HOME/.blood/bin/blood`). Always check `blood map --sig 'std.*<kw>*'` before authoring helper code.
- **SHA-256 Git repository:** This repo uses `object-format=sha256` (64-hex commit SHAs). Any CI or script checkout must initialize with `git init --object-format=sha256 .` (not standard SHA-1 `actions/checkout@v4`).
- **Zero third-party dependencies:** Only Blood `std` and first-party Blood packages (`http`, `toml`, `sql`, `sql.sqlite`, `crypto`, `crypto.awslc`, `tls.awslc`, `verify`) are allowed.
- **Audited crypto boundary:** Root binary (`packages/acr_cli/main.blood`) MUST provide `crypto.awslc` and `tls.awslc`. `crypto.Unaudited` is strictly forbidden outside tests.

---

## 2. Package Architecture & Capability Boundaries

| Package | Capabilities | Responsibility |
| :--- | :--- | :--- |
| `packages/acr_core` | `caps: []` | Pure Sans-I/O scheduler FSM, fencing state machine, Apple `<=2` Darwin SLA cap, cache namespace isolation, `pkg/verify` proofs |
| `packages/acr_policy` | `caps: []` | Pure Sans-I/O AI-agent L7 egress evaluator, fail-closed TOML parser, placeholder secret mediator, response redactor, YAML-injection-safe OpenShell compiler, `pkg/verify` behavioral proof |
| `packages/acr_crypto` | `[.Random]` | Domain-separated Ed25519 PKI, join/lease/cache tokens, zero-downtime `KeyRing` rotation |
| `packages/acr_config` | `[.Env, .Fs]` | Canonical `acr.toml` parser (`[node]`, `[network]`, `[fencing]`, `[storage]`, `[sandbox]`, `[agent_policy]`, `[[forges]]`) & fail-closed validator |
| `packages/acr_forge` | `[.Clock, .Fs, .Net, .Process, .Random, .Scheduler]` | Outbound GitHub Actions Runner Scale Sets client + JIT minter + Forgejo adapter |
| `packages/acr_sandbox` | `[.Fs, .Net, .Process]` | Unified 6-method `SandboxDriver` (`firecracker`/`bloodvm`, `darwin_vz`, `oci`, `incus`, `systemd_nspawn`, `openshell`, `plugin`, `exec_sandbox`), host probe, `nftables` egress fence (`--proxy-only`) |
| `packages/acr_store` | `[.Clock, .Fs, .Random, .Stdio]` | Event-sourced SQLite WAL persistence, zero-split-brain recovery (`online = false` on reboot), Spoke local crash ledger |
| `packages/acr_net` | `[.Clock, .Fs, .Net, .Process, .Random, .Scheduler, .Stdio]` | Hub HTTP `ConnHandler` control server, Spoke/`ctl` `HubClient`, and host-side L7 `PolicyProxyHandler` (`policy_proxy.blood`) |
| `packages/acr_cli` | Root binary | `acr` CLI (`up`, `hub`, `spoke`, `ctl`, `pki`, `policy`, `doctor`, `verify`, `egress-fence`) |
| `packages/acr_fuzz` | `test_caps` only | Shrinking `verify.property` fuzz targets + corpus replay (`tests/fuzz/`) |
| `packages/acr_sim` | `test_caps` only | Deterministic multi-actor fault-injection stories (`tests/sim/`) |

---

## 3. Non-Negotiable Invariants & Code Style

1. **Preserve `caps: []` purity:** Never add I/O, clock, network, or RNG capabilities to `packages/acr_core` or `packages/acr_policy`.
2. **Fail-closed security defaults:**
   - Untrusted fork PRs MUST execute only on `untrusted_fork_safe == true` drivers (`BloodVm` stays `false` until externally audited) and never write to `protected/...` cache namespaces.
   - Fencing timing MUST satisfy `0 < heartbeat < hub_disconnect < spoke_self_fence < hub_force_reclaim` (and `heartbeat < 45` for `cloudflare_one`).
   - `AgentPolicy` MUST keep `default_action == .Deny`, reject wildcard secret hosts, never place raw secrets into sandbox CLI `--env` or env vars (`acr_ph_` placeholders only), and redact echoed secrets on upstream responses.
3. **Minimal comments (~1%):** Avoid narrative or restating comments. Keep comments strictly for non-obvious security invariants, legal/hardware caps (`APPLE_MAX_DARWIN_VMS = 2`), or compiler constraints.
4. **Public-surface hygiene:** Never commit real credentials, local developer home-directory paths, or private org/domain names. Always pass `bash scripts/check-public-surface.sh`.

---

## 4. Required Verification Gate (Before Every PR / Release)

Run all suites and require exit `0` with `0` lint findings:

```sh
export PATH="$HOME/.blood/bin:$HOME/.local/share/mise/shims:$PATH"
blood check && blood test && blood lint
bash tests/tla/check.sh
bash tests/fuzz/run.sh
bash tests/sim/run.sh
blood build acr_cli.main -o .build/acr
bun test tests/e2e/
bash scripts/check-public-surface.sh
```

See [tests/AGENTS.md](./tests/AGENTS.md) for detailed test-layer rules (`tla/`, `fuzz/`, `sim/`, `e2e/`) and [docs/specs/README.md](./docs/specs/README.md) for architecture and SRS specifications.
