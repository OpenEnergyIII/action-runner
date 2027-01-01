# Story 02 — Hub SQLite WAL Commit, Sudden SIGKILL & Zero-Split-Brain Recovery

## Scenario

The Hub commits active and pending leases to its embedded SQLite state store (`acr_store`) before suffering an abrupt `SIGKILL` crash. A fresh Hub process boots against the same SQLite database (`sql.sqlite.Memory`), reconstructs cluster state via `acr_store.load_recovery_state()`, fences all recovered leases into `Reclaiming` with all Spokes initially `online = false`, and reconciles cleanly as Spokes reconnect.

## Actors & Persistence Layers

- **Hub #1 (crashed):** `ClusterState` + `acr_store` (`spokes`, `jobs`, `leases`, `hub_meta`, `fsm_events`, `audit_logs`).
- **Hub #2 (restarted):** Fresh `ClusterState` loaded exclusively via `acr_store.load_recovery_state()`.
- **Spokes:** `spoke-lnx-01` (with durable local `spoke_ledger` entry written before VM boot) and `spoke-lnx-02`.

## Deterministic Timeline

1. **Schema & WAL initialization:** `acr_store.init_schema()` creates all Hub WAL and Spoke crash-ledger tables.
2. **Pre-crash lease dispatch:**
   - `spoke-lnx-01` and `spoke-lnx-02` register; events are appended to `fsm_events` (`append_event`) and `audit_logs` (`record_audit`).
   - `job-wal-active` is assigned to `spoke-lnx-01` (`generation = 1`), records its sandbox in `spoke_ledger` (`ledger_record_boot`) **before** booting physical VM `fc-wal-1`, and transitions to `Active` (`JobStatus.Running`).
   - `job-wal-pending` is assigned to `spoke-lnx-02` (`generation = 2`, `PendingAck`).
   - Hub checkpoints materialized state via `acr_store.save_cluster_snapshot()`.
3. **Sudden Hub `SIGKILL`:** In-memory Hub #1 `ClusterState` is dropped mid-flight while physical VM `fc-wal-1` remains running on `spoke-lnx-01`.
4. **Fresh Hub recovery (`load_recovery_state()`):**
   - `recovered.next_generation == 3` (never reuses pre-crash generations `1` or `2`).
   - Every recovered Spoke starts `online == false`.
   - Every recovered lease starts `LeasePhase.Reclaiming` with its CPU/RAM/disk allocation still reserved.
   - `recovered.assign_one()` returns `[]` — zero double-scheduling before Spokes reconcile.
5. **Spoke reconnect & orphan teardown:**
   - `spoke-lnx-01` reconnects (`spoke_reconnect`), receives `SendTeardown { job_id: "job-wal-active", generation: 1 }`, destroys physical VM `fc-wal-1`, clears `spoke_ledger` (`ledger_remove`), and confirms `reclaim_lease`.
   - `spoke-lnx-02` reconnects, receives `SendTeardown { job_id: "job-wal-pending", generation: 2 }`, and confirms `reclaim_lease`.
6. **Post-recovery completion:** Both jobs return to `Queued` with full capacity refunded, re-schedule cleanly at `generation = 3` and `generation = 4`, run to `JobStatus.Done`, and persist a clean terminal snapshot.

## Step Invariants Verified

- `ClusterState.check_invariants().is_empty()` before crash, immediately after `load_recovery_state()`, during reconnect teardown, and through post-recovery completion.
- `WalBeforeDispatch` & `LedgerBeforeBoot`: physical VM `fc-wal-1` is tracked in `spoke_ledger` across the Hub crash and torn down before `generation = 3` boots.
