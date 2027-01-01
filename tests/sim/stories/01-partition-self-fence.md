# Story 01 — Network Partition, Spoke Self-Fence & Stale Generation Rejection

## Scenario

A running CI job (`job-build-01`) is executing inside a physical Firecracker microVM (`generation = 1`) on `spoke-kvm-a` when an asymmetric network partition severs all traffic between `spoke-kvm-a` and the Hub. Healthy `spoke-kvm-b` remains connected throughout.

## Actors & Timing Configuration

- **Hub:** `ClusterState` + `KeyRing` (`hub_key_id = 1`) with validated `acr_config` fencing horizons:
  - `heartbeat_interval_secs = 5`
  - `hub_disconnect_timeout_secs = 15`
  - `spoke_self_fence_timeout_secs = 30`
  - `hub_force_reclaim_timeout_secs = 45`
- **Spokes:**
  - `spoke-kvm-a` (`Linux`, `X86_64`, `firecracker`, `supports_strict_vm = true`)
  - `spoke-kvm-b` (`Linux`, `X86_64`, `firecracker`, `supports_strict_vm = true`)

## Deterministic Timeline

1. **`t = 0s` (Steady-state boot):** Both Spokes enroll and pass Ed25519 attestation. `job-build-01` is leased to `spoke-kvm-a` (`generation = 1`), verified via `SignedLeaseToken`, and boots physical VM `(job-build-01, spoke-kvm-a, gen=1)`. Network partition begins between `spoke-kvm-a` and Hub.
2. **`t = 5s, 10s` (Grace window):** `spoke-kvm-a` heartbeats drop on the partitioned link; `spoke-kvm-b` heartbeats succeed. Elapsed silence `< 15s`, so `spoke-kvm-a` remains `online` on Hub.
3. **`t = 15s` (Hub disconnect horizon):** Hub detects `15s` heartbeat silence and calls `spoke_disconnect("spoke-kvm-a")`. Lease `gen=1` enters `Reclaiming`. Premature `force_reclaim_fenced_lease` is **refused** because `!spoke.fenced` (physical VM `gen=1` is still running on `spoke-kvm-a`).
4. **`t = 30s` (Spoke self-fence horizon):** `spoke-kvm-a`'s local watchdog hits `30s` without Hub heartbeat acknowledgment, self-fences, and **destroys physical VM `(job-build-01, spoke-kvm-a, gen=1)`**. Zero physical VMs exist for `job-build-01`.
5. **`t = 45s` (Hub force-reclaim horizon):** Hub passes `45s`, marks `mark_spoke_fenced("spoke-kvm-a")`, and executes `force_reclaim_fenced_lease("job-build-01", "spoke-kvm-a", 1)`. Capacity on `spoke-kvm-a` is refunded and `job-build-01` returns to `Queued`.
6. **`t = 45s` (Generation-2 reschedule):** Hub assigns `job-build-01` to healthy `spoke-kvm-b` with `generation = 2`, mints a `gen=2` lease token bound to `spoke-kvm-b`, and boots physical VM `(job-build-01, spoke-kvm-b, gen=2)`.
7. **`t = 50s` (Partition heals & zombie `gen=1` rejection):** Partition heals (`spoke_reconnect("spoke-kvm-a")`). Delayed `gen=1` `ack_lease_start` and `complete_job` reports from `spoke-kvm-a` are **rejected (`false`)** without disturbing `gen=2`.
8. **`t = 55s` (Clean completion):** `spoke-kvm-b` tears down physical VM `gen=2` and completes `job-build-01` (`generation = 2` -> `JobStatus.Done`).

## Step Invariants Verified

- `ClusterState.check_invariants().is_empty()` at every tick and transition.
- `NoPhysicalSplitBrain`: physical VM count for `job-build-01` transitions `1 (gen=1) -> 0 -> 1 (gen=2) -> 0` and never reaches `2`.
- Monotonic fencing inequality (`5 < 15 < 30 < 45`) guarantees physical teardown strictly precedes `gen=2` dispatch.
