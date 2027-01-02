# Story 07 — Spoke Partition, 30s Self-Fence Secret Revocation & Gen-1 Zombie Replay Denial

## Scenario

An AI-agent job (`job-ai-part`) runs on `spoke-ai-1` (`generation = 1`) with an active `LeasePolicySession`. A network partition triggers the `15s / 30s / 45s` fencing sequence, revoking `gen=1` credentials before rescheduling `gen=2` on healthy `spoke-ai-2`.

## Actors

- **Hub & Cluster:** `SimWorld` with `spoke-ai-1` and `spoke-ai-2` (`firecracker`, `supports_strict_vm = true`).
- **Policy Sessions:** `sess1` (`gen=1`, `spoke-ai-1`) and `sess2` (`gen=2`, `spoke-ai-2`).

## Deterministic Timeline

1. **`t = 0s`:** `job-ai-part` (`is_untrusted_fork = true`) leases `gen=1` on `spoke-ai-1`; authorized `POST /v1/messages` succeeds (`AllowedWithSecret`).
2. **`t = 15s`:** Partition hits `spoke-ai-1`; Hub marks lease `Reclaiming`.
3. **`t = 30s`:** `spoke-ai-1` self-fences physical VM and executes `sess1.revoke()`. Zombie `gen=1` agent request immediately fails with `DeniedRevokedLease` and empty outbound headers.
4. **`t = 45s`:** Hub force-reclaims `gen=1`, reschedules `gen=2` onto `spoke-ai-2`, and mints `sess2`.
5. **Cross-generation replay:** Presenting `gen=1`'s placeholder against `sess2` fails with `DeniedCrossLease`.
6. **Clean completion:** `gen=2`'s own placeholder succeeds with `sk-gen2-secret`, completes, and revokes `sess2`.

## Invariants Verified

- `NoPhysicalSplitBrain` and `ClusterState.check_invariants().is_empty()` across all ticks.
- `NoSecretLeakAfterLeaseRevocation` (`DeniedRevokedLease` post-self-fence) and `NoCrossLeaseSecretSubstitution` (`DeniedCrossLease` across generations).
