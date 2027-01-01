# TLA+ Formal Verification Suite (`tests/tla/`)

This directory contains exhaustive TLA+ protocol models for Action-Runner (`acr`), checked with [`everystate`](https://github.com/drealecs/everystate) (a fast TLC-compatible TLA+ model checker).

## Why Ideal Specs + Planted-Defect Mutants?

A model checker that reports "0 violations" proves safety only if the invariants and actions are non-vacuous. Every specification in `tests/tla/` therefore pairs:

1. **`ideal.cfg`** — Production protocol flags (`FALSE` for all defect toggles). **MUST PASS** exhaustively (`exit 0`, 0 invariant violations).
2. **`mutant-*.cfg`** — Flips exactly one defect toggle `CONSTANTS` flag to `TRUE` to inject a realistic protocol bug. **MUST FAIL** (`exit 12`) with a counterexample violating the exact target safety invariant.

Checking `exit 12` plus the exact invariant name guarantees that mutants fail because the safety property genuinely detected the bug—never because of a TLA+ parse error (`150`), config error (`151`), or evaluation error (`75`).

## Specifications & Mutants

| Suite | Spec | Ideal Invariants Verified | Planted-Defect Mutant(s) & Target Violation |
| :--- | :--- | :--- | :--- |
| **Scheduler & Fencing** | `scheduler/AcrScheduler.tla` | `BudgetConservation`, `AppleDarwinSlaLimit`, `NoPhysicalSplitBrain`, `EveryPhysicalVmIsTracked`, `UntrustedForkHardwareIsolation`, `NoActiveLeaseForTerminalJob` | `mutant-skip-self-fence.cfg` -> `NoPhysicalSplitBrain`<br>`mutant-allow-3-darwin.cfg` -> `AppleDarwinSlaLimit`<br>`mutant-fork-on-oci.cfg` -> `UntrustedForkHardwareIsolation` |
| **Cache Isolation** | `cache/AcrCacheIsolation.tla` | `ProtectedBranchNeverPoisoned`, `TokenWriteScopeIsolation`, `NoCrossSpokeTokenForwarding`, `ExpiredOrRevokedTokenRejected` | `mutant-fork-writes-main.cfg` -> `ProtectedBranchNeverPoisoned` |
| **Crash Recovery** | `crash_recovery/AcrCrashRecovery.tla` | `WalBeforeDispatch`, `LedgerBeforeBoot`, `NoUntrackedSandbox`, `HubMatchesWal` | `mutant-dispatch-before-wal.cfg` -> `WalBeforeDispatch` |
| **PKI Rotation** | `pki_rotation/AcrPkiRotation.tla` | `ActiveKeyAlwaysTrusted`, `ZeroDowntimeActiveTokensVerify`, `RevokedSpokeImmediatelyRejected`, `ExpiredTokenRejected` | `mutant-drop-old-key-early.cfg` -> `ZeroDowntimeActiveTokensVerify` |

## Running the Suite

Run all 4 ideal models and all 6 planted-defect mutants:

```sh
bash tests/tla/check.sh
```

To inspect the full step-by-step counterexample trace for a specific mutant:

```sh
everystate -deadlock -config tests/tla/scheduler/mutant-skip-self-fence.cfg tests/tla/scheduler/AcrScheduler.tla
```

## Editing Discipline

- Keep every defect parameterized via boolean `CONSTANTS` in `.cfg` files so ideal and mutant runs exercise the exact same `.tla` module.
- Never weaken an invariant in `ideal.cfg` to hide a real protocol race; fix the protocol transition instead.
- Keep the complete `bash tests/tla/check.sh` run fast (`< 15s` on CI runners) so it runs unconditionally on every PR.
