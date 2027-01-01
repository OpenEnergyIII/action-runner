# Action-Runner (`acr`) Testing Guide

Tests are structured **outside-in**: prove protocol invariants formally, fuzz every parser and security boundary, simulate whole-cluster faults deterministically, and drive the real compiled `.build/acr` release binary as a black box.

## Suites

| Suite | Purpose | Command |
| :--- | :--- | :--- |
| Workspace checks | Typecheck, package unit tests, `pkg/verify` proofs, lint | `blood check && blood test && blood lint` |
| Public-surface gate | Fail on local home paths, credentials, or denylisted terms | `bash scripts/check-public-surface.sh` |
| `tests/tla/` | Formal TLA+ specs (`everystate`) + planted-defect mutants | `bash tests/tla/check.sh` |
| `tests/fuzz/` | Shrinking property fuzzers over parsers, wire JSON, tokens, cache policy | `bash tests/fuzz/run.sh` |
| `tests/sim/` | Deterministic multi-actor fault-injection stories | `bash tests/sim/run.sh` |
| `tests/e2e/` | Black-box Bun suite against `.build/acr` + local mock GitHub HTTP server | `bun test tests/e2e/` |

## Rules

1. **Test the real binary in `tests/e2e/`.** Build `.build/acr` with `blood build acr_cli.main -o .build/acr` before running `bun test tests/e2e/`. Never mock internal Blood modules inside E2E tests.
2. **Prove defects are catchable in `tests/tla/`.** Every `ideal.cfg` must pass with 0 violations, and every `mutant-*.cfg` must fail for its documented invariant.
3. **Keep suites offline and isolated.** No test may call external GitHub APIs, depend on developer host state, or write outside a temporary directory.
4. **Preserve determinism.** Seeded fuzz and simulation failures must remain reproducible via the printed seed or replay token (`blood test ... --seed N` or `--replay TOKEN`).
5. **Fixtures stay synthetic.** Files under `tests/fixtures/` and `tests/fuzz/corpus/` must use generic placeholder domains (`example.com`, `example.invalid`), synthetic IDs, and fake base64 tokens — never real credentials or internal hostnames.

## Quick Full Gate

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood check && blood test && blood lint
bash scripts/check-public-surface.sh
bash tests/tla/check.sh
bash tests/fuzz/run.sh
bash tests/sim/run.sh
blood build acr_cli.main -o .build/acr
bun test tests/e2e/
```
