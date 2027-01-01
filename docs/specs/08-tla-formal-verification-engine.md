# Formal Verification Engine (`pkg/verify` + Deterministic Simulation)

> **Document ID:** `ACR-SRS-VER-002`  
> **Version:** `2.0`  
> **Verification Engine:** Blood First-Party `pkg/verify` (`Spec.explore`, `Spec.liveness`, `Spec.conform`, `verify.property`, `std.tasks.Tasks.Deterministic`)  
> **Parent Reference:** [02-srs-architecture.md](./02-srs-architecture.md)

---

## 1. Why In-Language Formal Verification Beats Separate TLA+ Specs

In v1.0, maintaining a separate TLA+ specification (`specs/AcrScheduler.tla`) alongside Rust code required custom JSON trace projectors and risked **spec-to-code drift** whenever scheduling fields evolved.

With Blood `v0.0.30`, **`pkg/verify` lives inside the exact same compiler and type system as `acr_core` (`caps: []`)**:
- The model checker drives the **actual production `ClusterState` transition functions**—zero translation layer, zero drift!
- `blood test` runs exhaustive BFS state-space exploration (`Spec.explore`), property-based fuzzing with shrinking (`verify.property`), and deterministic concurrency simulation (`std.tasks.Tasks.Deterministic`) in **milliseconds** on every edit.

```mermaid
flowchart LR
    CORE["packages/acr_core\n(caps: [] Pure ClusterState)"]
    EXPLORE["pkg/verify Spec.explore\n(Exhaustive BFS Safety Verification)"]
    CACHE_M["pkg/verify CacheIsolationModel\n(Zero Cache Poisoning Proof)"]
    PBT["pkg/verify verify.property\n(Shrinking Chaos Fault Sequences)"]
    SIM["std.tasks.Tasks.Deterministic\n(Partition, Self-Fence & Hub Restart Sim)"]
    CI["blood check && blood test && blood lint\n(Mandatory PR Gate)"]

    CORE --> EXPLORE --> CI
    CORE --> CACHE_M --> CI
    CORE --> PBT --> CI
    CORE --> SIM --> CI
```

---

## 2. Formally Verified Safety Invariants (`packages/acr_core/verify_tests.blood`)

### 2.1. Scheduler & Fencing Model (`SchedulerModel`)
Explores all reachable interleavings of `EnqueueJob`, `AssignNextJob`, `ForgeJitMinted`, `ForgeJitMintFailed`, `AckLeaseStart`, `LeaseBootFailed`, `CompleteJob`, `CancelJob`, `SpokeDisconnect`, `SpokeSelfFence`, `SpokeReconnect`, `ReclaimLease`, `ForceReclaimFencedLease`, and `SetSpokeDrain` across heterogeneous Spokes (Linux KVM, Linux OCI-only, Mac mini Darwin Apple Silicon) and heterogeneous Jobs (Linux trusted, Linux untrusted fork PR, Darwin macOS jobs):

| Invariant | Mathematical Guarantee |
| :--- | :--- |
| **`BudgetConservation`** | For every Spoke `s`, `free_cpu + sum(lease.cpu) == total_cpu`, `free_mem + sum(lease.mem) == total_mem`, and `free_disk + sum(lease.disk) == total_disk` across all phases (`Minting`, `PendingAck`, `Active`, `Reclaiming`). |
| **`AppleDarwinSlaLimit`** | For every Darwin Spoke, both logical Darwin leases AND physically running Darwin VMs are `<= 2`; for every Linux Spoke, both are `== 0`. |
| **`AtMostOneLeasePerJob`** | Every `JobId` holds at most `1` lease at any state. |
| **`NoPhysicalSplitBrain`** | Every `JobId` has at most `1` physically running sandbox across the entire fleet—even across permanent Spoke loss and force-reclaim! |
| **`EveryPhysicalVmTracked`** | No ghost/untracked physical VM can exist without a matching Hub lease generation. |
| **`UntrustedForkHardwareIsolation`** | No job with `is_untrusted_fork == true` is ever leased to a Spoke whose driver reports `supports_strict_vm == false`. |
| **`NoActiveLeaseForTerminalJob`** | Any lease belonging to a `Done` or `Cancelled` job MUST be in phase `Reclaiming`. |

### 2.2. Cache Anti-Poisoning Model (`CacheIsolationModel`)
Exhaustively explores interleaved token issuance (`IssueTrusted`, `IssueIsolated`), write attempts across spokes and namespaces, token revocation, and clock advancement to prove:
- **`ProtectedBranchNeverPoisoned`:** No untrusted fork or feature PR token can ever authorize a write to `protected/<repo>/<base>`.
- **`NoCrossSpokeTokenForwarding`:** A token bound to Spoke A is rejected on Spoke B.
- **`ExpiredOrRevokedTokenRejected`:** Expired (`clock >= expires_at`) or revoked tokens can never write.

---

## 3. Running Verification Locally & in CI

```sh
# Fast incremental check + exhaustive model checks + property tests (~1s)
blood check
blood test
blood lint
```

Optional nightly cross-check: Because `acr_core` executes atomic single-step transitions (`step_one`), traces can still be exported via `acr verify` for external TLA+ / TLC auditing if required by regulated enterprise compliance programs.
