# Action-Runner (`acr`) Testing Guide (`v0.2.0`)

Tests are structured **outside-in**: prove protocol and policy invariants formally, fuzz every parser and security boundary, simulate whole-cluster faults deterministically, and drive the real compiled `.build/acr` release binary as a black box.

## Suites

| Suite | Purpose | Command |
| :--- | :--- | :--- |
| Workspace checks | Typecheck, 85 package tests (`pkg/verify` proofs incl. `acr_policy`), lint (`0` findings) | `blood check && blood test && blood lint` |
| Public-surface gate | Fail on local home paths, credentials, or denylisted terms | `bash scripts/check-public-surface.sh` |
| `tests/tla/` | 5 formal TLA+ specs (`everystate`) + 10 planted-defect mutants (15 checks) | `bash tests/tla/check.sh` |
| `tests/fuzz/` | 8 shrinking fuzz targets / 11 tests over TOML, wire JSON, tokens, cache & agent policy/URL/YAML | `bash tests/fuzz/run.sh` |
| `tests/sim/` | 8 deterministic multi-actor fault-injection stories (incl. AI-agent exfil storm & fencing revocation) | `bash tests/sim/run.sh` |
| `tests/e2e/` | 16 black-box Bun tests across 5 files against `.build/acr`, mock GitHub, live `acr policy proxy` & mock `openshell` | `bun test tests/e2e/` |

## Rules

1. **Test the real binary in `tests/e2e/`.** Build `.build/acr` with `blood build acr_cli.main -o .build/acr` before running `bun test tests/e2e/`. Never mock internal Blood modules inside E2E tests.
2. **Prove defects are catchable in `tests/tla/`.** Every `ideal.cfg` must pass with 0 violations, and every `mutant-*.cfg` must fail (`exit 12`) for its documented invariant.
3. **Keep suites offline and isolated.** No test may call external GitHub or LLM APIs, depend on developer host state, or write outside a temporary directory.
4. **Preserve determinism.** Seeded fuzz and simulation failures must remain reproducible via the printed seed or replay token (`blood test ... --seed N` or `--replay TOKEN`).
5. **Fixtures stay synthetic.** Files under `tests/fixtures/` and `tests/fuzz/corpus/{toml,json,policy}/` must use generic placeholder domains (`example.com`, `example.invalid`), synthetic IDs, and fake tokens — never real credentials or internal hostnames.

## Quick Full Gate

```sh
export PATH="$HOME/.blood/bin:$HOME/.local/share/mise/shims:$PATH"
blood check && blood test && blood lint
bash scripts/check-public-surface.sh
bash tests/tla/check.sh
bash tests/fuzz/run.sh
bash tests/sim/run.sh
blood build acr_cli.main -o .build/acr
bun test tests/e2e/
```
