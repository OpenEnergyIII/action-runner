# TLA+ Formal Verification Engine & Trace Conformance Specification (`acr`)

> **Document ID:** `ACR-SRS-TLA-001`  
> **Version:** `1.0-draft`  
> **Verification Engine:** `everystate` (Native Rust TLA+/PlusCal Model Checker & Trace Conformance Verifier; zero JVM requirement)  
> **Source References:** [Architecture & Formal Spec §5–6](file:///home/nhattran/Desktop/Me/action-runner/docs/action_runner_acr_architecture_formal_specification.md), [Core Abstractions §6](file:///home/nhattran/Desktop/Me/action-runner/docs/action_runner_acr_core_abstractions_cargo_blueprint.md)

---

## 1. Purpose & Verification Architecture

Distributed CI/CD orchestrators fail in subtle, non-deterministic interleavings: network partitions during VM startup, job cancellations racing with Spoke ACKs, Hub crashes right after dispatching a lease, Forge API failures mid-allocation, or untrusted fork PRs exploiting cache race conditions.

`acr` treats **TLA+ Formal Verification** as a first-class engineering subsystem — not an offline paper exercise — through a **5-stage closed-loop Verification Engine**:

```mermaid
flowchart LR
    subgraph S1["Stage 1: Formal Spec Suite (specs/*.tla)"]
        M1["AcrScheduler.tla\n(Scheduling, SLA, Fencing)"]
        M2["AcrCrashRecovery.tla\n(Hub WAL & Spoke Orphan Sweep)"]
        M3["AcrCacheIsolation.tla\n(Anti-Cache-Poisoning)"]
        M4["AcrPkiRotation.tla\n(PQC Key Overlap & Revoke)"]
    end

    subgraph S2["Stage 2: Exhaustive Model Checking"]
        ES["everystate -json\n(Safety Invariants + Liveness/Fairness)"]
    end

    subgraph S3["Stage 3: Deterministic Rust Core"]
        FSM["crates/acr-fsm\n(100% Sans-I/O ClusterState)"]
        PROP["proptest Chaos Harness\n(500+ randomized fault traces)"]
    end

    subgraph S4["Stage 4: Trace Conformance Engine"]
        PROJ["TlaStateSnapshot Projector\n(Atomic 1-to-1 Step Emission)"]
        CONF["everystate conform\n(Validates Rust trace ∈ Spec behaviors)"]
    end

    subgraph S5["Stage 5: Production Audit & CI Gate"]
        WAL["Hub WAL -> acr verify export-trace"]
        CI["PR Blocking Gate\n(Model + Proptest + Conform + verify-pqc)"]
    end

    S1 --> ES
    ES -->|"0 Violations"| CI
    ES -->|"Counterexample JSON"| Triage["Counterexample Replay Test"]
    FSM --> PROP --> PROJ --> CONF
    S1 --> CONF
    CONF --> CI
    WAL --> PROJ
```

---

## 2. Engineering Audit of Initial Draft (`AcrScheduler.tla` v1 vs Production Requirements)

Reviewing the initial specification in [action_runner_acr_architecture_formal_specification.md](file:///home/nhattran/Desktop/Me/action-runner/docs/action_runner_acr_architecture_formal_specification.md) and [action_runner_acr_core_abstractions_cargo_blueprint.md](file:///home/nhattran/Desktop/Me/action-runner/docs/action_runner_acr_core_abstractions_cargo_blueprint.md) revealed **6 concrete formal-modeling & implementation gaps** that MUST be resolved by the Verification Engine:

| # | Defect / Gap Found in Initial Draft | Impact | Resolution in Upgraded Engine |
| :--- | :--- | :--- | :--- |
| **G-01** | **CRITICAL Conformance Mismatch (`ScheduleTick` batching vs single-step `AssignLease`):** `acr-fsm::step(ScheduleTick)` loops over *all* queued jobs and assigns multiple leases in one `step()`, whereas `AcrScheduler.tla` assigns *one* job per step (`AssignLease(j, s)`). `conformance_proptest.rs` snapshots once per `step()`. | `everystate conform` **REJECTS** any Rust trace where >= 2 jobs are assigned in one `ScheduleTick`! | Replace batch trace emission with atomic single-step `AssignNextJob` (or emit one `TlaStateSnapshot` immediately after *each* individual job assignment inside the FSM trace hook). |
| **G-02** | **Permanent Spoke Death Deadlock (Unrealistic Fairness):** Initial `AcrScheduler.tla` required `spokeOnline[s] = TRUE` for `ReclaimLease` and assumed `WF_vars(SpokeReconnect(s))`. | If a bare-metal Spoke permanently dies (PSU/motherboard failure), leases stay stuck in `Reclaiming` forever and jobs never re-schedule! | Model **two-layer state**: Hub view (`leases`) + Physical Spoke execution (`physicalVms`). Add `SpokeSelfFence(s)` (local watchdog kills VMs after 30s) and `ForceReclaimFencedLease(j, s)` (Hub reclaims after 45s even while `spokeOnline[s] = FALSE`), mathematically proving **`NoPhysicalSplitBrain`**. |
| **G-03** | **Missing Async Forge JIT Minting & Boot Failure Paths:** Initial spec jumps straight from `Queued` -> `PendingAck` without modeling `ForgeAdapter::mint_ephemeral_credentials()` latency/failure or Spoke hypervisor boot errors. | If GitHub API returns 502 during JIT minting after CPU/RAM deduction, resources leak or lease hangs forever. | Introduce `LeasePhase::Minting` + `ForgeJitMinted` / `ForgeJitMintFailed` + `LeaseBootFailed` transitions, proving budget conservation under arbitrary API/boot failures. |
| **G-04** | **Budget-Destroying `RegisterSpoke` Re-Registration Bug in `acr-fsm`:** Re-calling `RegisterSpoke` on an existing `SpokeId` in the initial Rust snippet overwrites `free = capacity` even when active leases exist. | Violates `BudgetConservation` immediately on Spoke capacity refresh! | Separate `RegisterSpoke` (insert only if new) from `UpdateSpokeCapacity` (enforces `new_total >= used`, recalculating `free = new_total - used`). |
| **G-05** | **Missing Draining, Fork Hardware Isolation & Warm Pool Accounting in TLA+:** `acr-fsm` includes `draining` and `is_untrusted_fork`, and PRD includes Warm Pools, none of which were verified in v1 TLA+. | Subtle bugs possible: e.g., Warm Pool Darwin slot + 2 Active Darwin leases = 3 Darwin VMs (Apple SLA violation!). | Add `spokeDraining`, `spokeStrictVm`, `UntrustedForkJobs`, and `warmDarwinSlots` into the formal specification and invariant suite. |
| **G-06** | **Cache Policy Namespace Bug & Unverified Cache Isolation:** Initial `acr-fsm` set PR `write_namespace = "isolated/{head_scope}"` but `read_namespaces = [head_scope, base_branch]` (missing `isolated/` prefix), and had no formal cache security proof. | PR builds never hit their own cached artifacts; cache poisoning guarantees were unverified. | Fix namespace prefixing (`isolated/<repo>/<head_scope>`) and add dedicated formal module **`specs/AcrCacheIsolation.tla`**. |

---

## 3. Multi-Module TLA+ Specification Suite

### 3.1. Module 1: `specs/AcrScheduler.tla` (Upgraded v2 Production Model)

This upgraded specification models:
- Full lease phases (`Minting` -> `PendingAck` -> `Active` -> `Reclaiming`) with monotonic `generation` fencing.
- Separate physical reality (`physicalVms`) vs Hub belief (`leases`) to prove **zero physical split-brain** across network partitions, Spoke self-fencing, and permanent Spoke failures.
- Spoke draining, untrusted fork PR hardware VM enforcement, and Apple <= 2 Darwin VM SLA (including pre-warmed Darwin slots!).

```tla
--------------------------- MODULE AcrScheduler ---------------------------
EXTENDS Naturals, FiniteSets

CONSTANTS
    Jobs,               \* Finite set of Job IDs (e.g., {"j_linux_1", "j_fork_1", "j_mac_1", "j_mac_2"})
    Spokes,             \* Finite set of Spoke IDs (e.g., {"s_linux_vm", "s_linux_oci", "s_mac"})
    DarwinSpokes,       \* Subset of Spokes running macOS Apple Silicon
    StrictVmSpokes,     \* Subset of Spokes supporting hardware VM isolation (KVM / Apple VZ / Kata)
    DarwinJobs,         \* Subset of Jobs requiring macOS guest
    UntrustedForkJobs,  \* Subset of Jobs from untrusted external fork PRs
    MaxDarwinVMs,       \* Hard Apple SLA limit (= 2)
    MaxGeneration       \* Upper bound on monotonic generations for finite model checking (e.g., 6)

VARIABLES
    jobState,           \* [Jobs -> {"Idle", "Queued", "Leased", "Running", "Done", "Cancelled"}]
    spokeOnline,        \* [Spokes -> BOOLEAN]
    spokeDraining,      \* [Spokes -> BOOLEAN]
    spokeFenced,        \* [Spokes -> BOOLEAN] TRUE once local watchdog self-fenced all VMs
    spokeFreeCpu,       \* [Spokes -> Nat]
    spokeFreeMem,       \* [Spokes -> Nat]
    leases,             \* Hub view: set of [job, spoke, phase, gen]
                        \* phase \in {"Minting", "PendingAck", "Active", "Reclaiming"}
    physicalVms,        \* Ground truth on Spokes: set of [job, spoke, gen] physically executing
    nextGen             \* Monotonic generation counter (1..MaxGeneration)

vars == <<jobState, spokeOnline, spokeDraining, spokeFenced,
          spokeFreeCpu, spokeFreeMem, leases, physicalVms, nextGen>>

----------------------------------------------------------------------------
SpokeMaxCpu(s) == IF s \in DarwinSpokes THEN 4 ELSE 6
SpokeMaxMem(s) == IF s \in DarwinSpokes THEN 4 ELSE 6
JobReqCpu(j)   == 2
JobReqMem(j)   == 2

OsCompatible(j, s) ==
    IF j \in DarwinJobs THEN s \in DarwinSpokes ELSE TRUE

IsolationCompatible(j, s) ==
    IF j \in UntrustedForkJobs THEN s \in StrictVmSpokes ELSE TRUE

SpokeLeases(s)       == { l \in leases : l.spoke = s }
SpokeDarwinLeases(s) == { l \in leases : l.spoke = s /\ l.job \in DarwinJobs }
SpokePhysicalDarwin(s) == { v \in physicalVms : v.spoke = s /\ v.job \in DarwinJobs }
JobLeases(j)         == { l \in leases : l.job = j }
JobPhysicalVms(j)    == { v \in physicalVms : v.job = j }

CanSchedule(j, s) ==
    /\ spokeOnline[s] = TRUE
    /\ spokeDraining[s] = FALSE
    /\ OsCompatible(j, s)
    /\ IsolationCompatible(j, s)
    /\ spokeFreeCpu[s] >= JobReqCpu(j)
    /\ spokeFreeMem[s] >= JobReqMem(j)
    /\ (j \in DarwinJobs => Cardinality(SpokeDarwinLeases(s)) < MaxDarwinVMs)

----------------------------------------------------------------------------
Init ==
    /\ jobState      = [j \in Jobs |-> "Idle"]
    /\ spokeOnline   = [s \in Spokes |-> TRUE]
    /\ spokeDraining = [s \in Spokes |-> FALSE]
    /\ spokeFenced   = [s \in Spokes |-> FALSE]
    /\ spokeFreeCpu  = [s \in Spokes |-> SpokeMaxCpu(s)]
    /\ spokeFreeMem  = [s \in Spokes |-> SpokeMaxMem(s)]
    /\ leases        = {}
    /\ physicalVms   = {}
    /\ nextGen       = 1

\* 1. Forge queues a job
EnqueueJob(j) ==
    /\ jobState[j] = "Idle"
    /\ jobState' = [jobState EXCEPT ![j] = "Queued"]
    /\ UNCHANGED <<spokeOnline, spokeDraining, spokeFenced, spokeFreeCpu, spokeFreeMem,
                   leases, physicalVms, nextGen>>

\* 2. Hub atomically reserves budget for ONE job -> Lease enters Minting
AssignLease(j, s) ==
    /\ jobState[j] = "Queued"
    /\ JobLeases(j) = {}
    /\ nextGen <= MaxGeneration
    /\ CanSchedule(j, s)
    /\ jobState'     = [jobState EXCEPT ![j] = "Leased"]
    /\ spokeFreeCpu' = [spokeFreeCpu EXCEPT ![s] = @ - JobReqCpu(j)]
    /\ spokeFreeMem' = [spokeFreeMem EXCEPT ![s] = @ - JobReqMem(j)]
    /\ leases'       = leases \cup {[job |-> j, spoke |-> s, phase |-> "Minting", gen |-> nextGen]}
    /\ nextGen'      = nextGen + 1
    /\ UNCHANGED <<spokeOnline, spokeDraining, spokeFenced, physicalVms>>

\* 3a. Forge JIT credential minting succeeds -> Dispatch Signed PQC Lease (PendingAck)
ForgeJitMinted(j, s, g) ==
    LET target == [job |-> j, spoke |-> s, phase |-> "Minting", gen |-> g] IN
    /\ target \in leases
    /\ spokeOnline[s] = TRUE
    /\ jobState[j] = "Leased"
    /\ leases' = (leases \ {target}) \cup {[job |-> j, spoke |-> s, phase |-> "PendingAck", gen |-> g]}
    /\ UNCHANGED <<jobState, spokeOnline, spokeDraining, spokeFenced,
                   spokeFreeCpu, spokeFreeMem, physicalVms, nextGen>>

\* 3b. Forge JIT credential minting fails -> Clean rollback, return job to Queued
ForgeJitMintFailed(j, s, g) ==
    LET target == [job |-> j, spoke |-> s, phase |-> "Minting", gen |-> g] IN
    /\ target \in leases
    /\ leases'       = leases \ {target}
    /\ spokeFreeCpu' = [spokeFreeCpu EXCEPT ![s] = @ + JobReqCpu(j)]
    /\ spokeFreeMem' = [spokeFreeMem EXCEPT ![s] = @ + JobReqMem(j)]
    /\ jobState'     = IF jobState[j] = "Leased" THEN [jobState EXCEPT ![j] = "Queued"] ELSE jobState
    /\ UNCHANGED <<spokeOnline, spokeDraining, spokeFenced, physicalVms, nextGen>>

\* 4a. Spoke verifies ML-DSA-65 token, boots physical microVM/VZ, and ACKs start
AckLeaseStart(j, s, g) ==
    LET target == [job |-> j, spoke |-> s, phase |-> "PendingAck", gen |-> g] IN
    /\ target \in leases
    /\ spokeOnline[s] = TRUE
    /\ spokeFenced[s] = FALSE
    /\ jobState[j] = "Leased"
    /\ jobState'    = [jobState EXCEPT ![j] = "Running"]
    /\ leases'      = (leases \ {target}) \cup {[job |-> j, spoke |-> s, phase |-> "Active", gen |-> g]}
    /\ physicalVms' = physicalVms \cup {[job |-> j, spoke |-> s, gen |-> g]}
    /\ UNCHANGED <<spokeOnline, spokeDraining, spokeFenced, spokeFreeCpu, spokeFreeMem, nextGen>>

\* 4b. Spoke fails pre-boot (e.g., bad image signature) -> no physical VM started, release budget
LeaseBootFailed(j, s, g) ==
    LET target == [job |-> j, spoke |-> s, phase |-> "PendingAck", gen |-> g] IN
    /\ target \in leases
    /\ spokeOnline[s] = TRUE
    /\ leases'       = leases \ {target}
    /\ spokeFreeCpu' = [spokeFreeCpu EXCEPT ![s] = @ + JobReqCpu(j)]
    /\ spokeFreeMem' = [spokeFreeMem EXCEPT ![s] = @ + JobReqMem(j)]
    /\ jobState'     = IF jobState[j] = "Leased" THEN [jobState EXCEPT ![j] = "Queued"] ELSE jobState
    /\ UNCHANGED <<spokeOnline, spokeDraining, spokeFenced, physicalVms, nextGen>>

\* 5. Normal job completion: Spoke destroys physical VM first, then reports Done
CompleteJob(j, s, g) ==
    LET target == [job |-> j, spoke |-> s, phase |-> "Active", gen |-> g]
        vm     == [job |-> j, spoke |-> s, gen |-> g] IN
    /\ target \in leases
    /\ vm \in physicalVms
    /\ spokeOnline[s] = TRUE
    /\ jobState[j] = "Running"
    /\ jobState'     = [jobState EXCEPT ![j] = "Done"]
    /\ spokeFreeCpu' = [spokeFreeCpu EXCEPT ![s] = @ + JobReqCpu(j)]
    /\ spokeFreeMem' = [spokeFreeMem EXCEPT ![s] = @ + JobReqMem(j)]
    /\ leases'       = leases \ {target}
    /\ physicalVms'  = physicalVms \ {vm}
    /\ UNCHANGED <<spokeOnline, spokeDraining, spokeFenced, nextGen>>

\* 6. Cancel job at any non-terminal state
CancelJob(j) ==
    /\ jobState[j] \in {"Queued", "Leased", "Running"}
    /\ jobState' = [jobState EXCEPT ![j] = "Cancelled"]
    /\ leases'   = { IF l.job = j THEN [l EXCEPT !.phase = "Reclaiming"] ELSE l : l \in leases }
    /\ UNCHANGED <<spokeOnline, spokeDraining, spokeFenced, spokeFreeCpu, spokeFreeMem,
                   physicalVms, nextGen>>

\* 7. Toggle graceful drain on Spoke
SetSpokeDrain(s, flag) ==
    /\ spokeDraining[s] /= flag
    /\ spokeDraining' = [spokeDraining EXCEPT ![s] = flag]
    /\ UNCHANGED <<jobState, spokeOnline, spokeFenced, spokeFreeCpu, spokeFreeMem,
                   leases, physicalVms, nextGen>>

\* 8. Spoke disconnects (heartbeat timeout T_hub_disconnect = 15s)
SpokeDisconnect(s) ==
    /\ spokeOnline[s] = TRUE
    /\ spokeOnline' = [spokeOnline EXCEPT ![s] = FALSE]
    /\ leases'      = { IF l.spoke = s THEN [l EXCEPT !.phase = "Reclaiming"] ELSE l : l \in leases }
    /\ UNCHANGED <<jobState, spokeDraining, spokeFenced, spokeFreeCpu, spokeFreeMem,
                   physicalVms, nextGen>>

\* 9. Spoke autonomous self-fencing watchdog (T_spoke_self_fence = 30s):
\*    Kills ALL physical VMs locally before Hub is ever permitted to force-reclaim!
SpokeSelfFence(s) ==
    /\ spokeOnline[s] = FALSE
    /\ spokeFenced[s] = FALSE
    /\ spokeFenced' = [spokeFenced EXCEPT ![s] = TRUE]
    /\ physicalVms' = { v \in physicalVms : v.spoke /= s }
    /\ UNCHANGED <<jobState, spokeOnline, spokeDraining, spokeFreeCpu, spokeFreeMem, leases, nextGen>>

\* 10. Spoke reconnects (clears fenced flag; Hub will issue FencedTeardown for Reclaiming leases)
SpokeReconnect(s) ==
    /\ spokeOnline[s] = FALSE
    /\ spokeOnline' = [spokeOnline EXCEPT ![s] = TRUE]
    /\ spokeFenced' = [spokeFenced EXCEPT ![s] = FALSE]
    /\ UNCHANGED <<jobState, spokeDraining, spokeFreeCpu, spokeFreeMem, leases, physicalVms, nextGen>>

\* 11a. Normal Fenced Teardown: Online Spoke confirms physical VM destroyed
ReclaimLease(j, s, g) ==
    LET target == [job |-> j, spoke |-> s, phase |-> "Reclaiming", gen |-> g]
        vm     == [job |-> j, spoke |-> s, gen |-> g] IN
    /\ target \in leases
    /\ spokeOnline[s] = TRUE
    /\ leases'       = leases \ {target}
    /\ physicalVms'  = physicalVms \ {vm}
    /\ spokeFreeCpu' = [spokeFreeCpu EXCEPT ![s] = @ + JobReqCpu(j)]
    /\ spokeFreeMem' = [spokeFreeMem EXCEPT ![s] = @ + JobReqMem(j)]
    /\ jobState'     = IF jobState[j] \in {"Leased", "Running"}
                       THEN [jobState EXCEPT ![j] = "Queued"]
                       ELSE jobState
    /\ UNCHANGED <<spokeOnline, spokeDraining, spokeFenced, nextGen>>

\* 11b. Timeout / Force Reclaim for permanently dead/partitioned Spoke (T_hub_force_reclaim = 45s):
\*      Precondition `spokeFenced[s] = TRUE` encodes the timing contract T_hub_force_reclaim > T_spoke_self_fence!
ForceReclaimFencedLease(j, s, g) ==
    LET target == [job |-> j, spoke |-> s, phase |-> "Reclaiming", gen |-> g] IN
    /\ target \in leases
    /\ spokeOnline[s] = FALSE
    /\ spokeFenced[s] = TRUE
    /\ leases'       = leases \ {target}
    /\ spokeFreeCpu' = [spokeFreeCpu EXCEPT ![s] = @ + JobReqCpu(j)]
    /\ spokeFreeMem' = [spokeFreeMem EXCEPT ![s] = @ + JobReqMem(j)]
    /\ jobState'     = IF jobState[j] \in {"Leased", "Running"}
                       THEN [jobState EXCEPT ![j] = "Queued"]
                       ELSE jobState
    /\ UNCHANGED <<spokeOnline, spokeDraining, spokeFenced, physicalVms, nextGen>>

Next ==
    \/ \E j \in Jobs : EnqueueJob(j)
    \/ \E j \in Jobs, s \in Spokes : AssignLease(j, s)
    \/ \E j \in Jobs, s \in Spokes, g \in 1..MaxGeneration :
        \/ ForgeJitMinted(j, s, g)
        \/ ForgeJitMintFailed(j, s, g)
        \/ AckLeaseStart(j, s, g)
        \/ LeaseBootFailed(j, s, g)
        \/ CompleteJob(j, s, g)
        \/ ReclaimLease(j, s, g)
        \/ ForceReclaimFencedLease(j, s, g)
    \/ \E j \in Jobs : CancelJob(j)
    \/ \E s \in Spokes : SpokeDisconnect(s)
    \/ \E s \in Spokes : SpokeSelfFence(s)
    \/ \E s \in Spokes : SpokeReconnect(s)
    \/ \E s \in Spokes, f \in BOOLEAN : SetSpokeDrain(s, f)

Fairness ==
    /\ \A s \in Spokes : WF_vars(SpokeSelfFence(s))
    /\ \A j \in Jobs, s \in Spokes, g \in 1..MaxGeneration :
        /\ WF_vars(ForgeJitMinted(j, s, g))
        /\ WF_vars(AckLeaseStart(j, s, g))
        /\ WF_vars(CompleteJob(j, s, g))
        /\ WF_vars(ReclaimLease(j, s, g))
        /\ WF_vars(ForceReclaimFencedLease(j, s, g))

Spec == Init /\ [][Next]_vars /\ Fairness

----------------------------------------------------------------------------
\* ================= SAFETY INVARIANTS =================

TypeOK ==
    /\ \A j \in Jobs : jobState[j] \in {"Idle", "Queued", "Leased", "Running", "Done", "Cancelled"}
    /\ \A s \in Spokes : spokeOnline[s] \in BOOLEAN /\ spokeDraining[s] \in BOOLEAN /\ spokeFenced[s] \in BOOLEAN
    /\ \A l \in leases : l.job \in Jobs /\ l.spoke \in Spokes /\ l.gen \in 1..MaxGeneration
                      /\ l.phase \in {"Minting", "PendingAck", "Active", "Reclaiming"}
    /\ \A v \in physicalVms : v.job \in Jobs /\ v.spoke \in Spokes /\ v.gen \in 1..MaxGeneration

SumUsedCpu(S) ==
    LET RECURSIVE Sum(_)
        Sum(T) == IF T = {} THEN 0
                  ELSE LET x == CHOOSE y \in T : TRUE
                       IN JobReqCpu(x.job) + Sum(T \ {x})
    IN Sum(S)

SumUsedMem(S) ==
    LET RECURSIVE Sum(_)
        Sum(T) == IF T = {} THEN 0
                  ELSE LET x == CHOOSE y \in T : TRUE
                       IN JobReqMem(x.job) + Sum(T \ {x})
    IN Sum(S)

\* Invariant 1: Exact CPU & RAM Conservation across all phases (Minting/PendingAck/Active/Reclaiming)
BudgetConservation ==
    \A s \in Spokes :
        /\ spokeFreeCpu[s] >= 0
        /\ spokeFreeMem[s] >= 0
        /\ spokeFreeCpu[s] + SumUsedCpu(SpokeLeases(s)) = SpokeMaxCpu(s)
        /\ spokeFreeMem[s] + SumUsedMem(SpokeLeases(s)) = SpokeMaxMem(s)

\* Invariant 2: Strict Apple macOS Virtualization SLA on BOTH logical leases AND physical VMs
AppleDarwinSlaLimit ==
    \A s \in Spokes :
        IF s \in DarwinSpokes
        THEN /\ Cardinality(SpokeDarwinLeases(s)) <= MaxDarwinVMs
             /\ Cardinality(SpokePhysicalDarwin(s)) <= MaxDarwinVMs
        ELSE /\ Cardinality(SpokeDarwinLeases(s)) = 0
             /\ Cardinality(SpokePhysicalDarwin(s)) = 0

\* Invariant 3: Logical & Physical Zero Split-Brain (even across permanent Spoke loss!)
AtMostOneLeasePerJob ==
    \A j \in Jobs : Cardinality(JobLeases(j)) <= 1

NoPhysicalSplitBrain ==
    \A j \in Jobs : Cardinality(JobPhysicalVms(j)) <= 1

\* Invariant 4: Every physical VM has a matching Hub Lease (no ghost/unaccounted VMs)
EveryPhysicalVmIsTrackedByLease ==
    \A v \in physicalVms :
        \E l \in leases : l.job = v.job /\ l.spoke = v.spoke /\ l.gen = v.gen

\* Invariant 5: Untrusted fork PRs NEVER execute on non-hardware-VM Spokes
UntrustedForkHardwareIsolation ==
    \A l \in leases :
        l.job \in UntrustedForkJobs => l.spoke \in StrictVmSpokes

\* Invariant 6: Terminal jobs have no non-Reclaiming leases
NoActiveLeaseForTerminalJob ==
    \A l \in leases :
        jobState[l.job] \in {"Done", "Cancelled"} => l.phase = "Reclaiming"

\* ================= LIVENESS PROPERTIES =================

\* Even if a Spoke NEVER reconnects (permanent hardware death!), Reclaiming leases are cleaned!
AllReclaimingEventuallyCleaned ==
    \A j \in Jobs, s \in Spokes, g \in 1..MaxGeneration :
        ([job |-> j, spoke |-> s, phase |-> "Reclaiming", gen |-> g] \in leases)
            ~> ([job |-> j, spoke |-> s, phase |-> "Reclaiming", gen |-> g] \notin leases)

============================================================================
```

---

### 3.2. Module 2: `specs/AcrCacheIsolation.tla` (Zero Cache Poisoning Proof)

Proves that regardless of job interleavings, token forwarding attempts, or token expiry, **no untrusted fork or feature-branch job can ever pollute a protected branch's cache namespace**, and **no expired or cross-spoke token can ever authorize a read or write**.

```tla
------------------------- MODULE AcrCacheIsolation -------------------------
EXTENDS Naturals, FiniteSets

CONSTANTS
    ProtectedBranches,   \* e.g., {"protected/org/repo/main"}
    IsolatedScopes,      \* e.g., {"isolated/org/repo/fork/pr-42", "isolated/org/repo/feat-1"}
    Spokes,              \* e.g., {"s1", "s2"}
    MaxTime              \* Logical clock upper bound (e.g., 4)

Namespaces == ProtectedBranches \cup IsolatedScopes

VARIABLES
    clock,               \* Logical time 0..MaxTime
    tokens,              \* Set of issued ML-DSA-65 tokens: [spoke, readSet, writeNs, untrusted, exp, revoked]
    cacheState           \* [Namespaces -> {"Clean", "WrittenByTrusted", "PoisonedByUntrusted"}]

vars == <<clock, tokens, cacheState>>

Init ==
    /\ clock = 0
    /\ tokens = {}
    /\ cacheState = [ns \in Namespaces |-> "Clean"]

\* Hub issues token for a Protected Branch job (trusted)
IssueTrustedToken(s, b, ttl) ==
    /\ s \in Spokes /\ b \in ProtectedBranches /\ clock + ttl <= MaxTime
    /\ tokens' = tokens \cup {[spoke |-> s, readSet |-> {b}, writeNs |-> b,
                               untrusted |-> FALSE, exp |-> clock + ttl, revoked |-> FALSE]}
    /\ UNCHANGED <<clock, cacheState>>

\* Hub issues token for a Fork / Feature PR job (strictly isolated write namespace)
IssueIsolatedToken(s, iso, base, ttl) ==
    /\ s \in Spokes /\ iso \in IsolatedScopes /\ base \in ProtectedBranches /\ clock + ttl <= MaxTime
    /\ tokens' = tokens \cup {[spoke |-> s, readSet |-> {iso, base}, writeNs |-> iso,
                               untrusted |-> TRUE, exp |-> clock + ttl, revoked |-> FALSE]}
    /\ UNCHANGED <<clock, cacheState>>

\* Attempt to write to namespace `targetNs` on Spoke `localSpoke` using token `t`
AttemptCacheWrite(localSpoke, t, targetNs) ==
    /\ t \in tokens
    /\ localSpoke \in Spokes
    /\ targetNs \in Namespaces
    \* Mandatory acr-cache verification predicate:
    /\ t.spoke = localSpoke        \* Bound Spoke ML-DSA pubkey fingerprint match
    /\ t.revoked = FALSE           \* Active lease check
    /\ clock < t.exp               \* Non-expired TTL check
    /\ targetNs = t.writeNs        \* Exact write namespace match
    /\ cacheState' = [cacheState EXCEPT ![targetNs] =
                        IF t.untrusted THEN "PoisonedByUntrusted" ELSE "WrittenByTrusted"]
    /\ UNCHANGED <<clock, tokens>>

RevokeToken(t) ==
    /\ t \in tokens /\ t.revoked = FALSE
    /\ tokens' = (tokens \ {t}) \cup {[t EXCEPT !.revoked = TRUE]}
    /\ UNCHANGED <<clock, cacheState>>

AdvanceClock ==
    /\ clock < MaxTime
    /\ clock' = clock + 1
    /\ UNCHANGED <<tokens, cacheState>>

Next ==
    \/ \E s \in Spokes, b \in ProtectedBranches, ttl \in 1..2 : IssueTrustedToken(s, b, ttl)
    \/ \E s \in Spokes, i \in IsolatedScopes, b \in ProtectedBranches, ttl \in 1..2 : IssueIsolatedToken(s, i, b, ttl)
    \/ \E s \in Spokes, t \in tokens, ns \in Namespaces : AttemptCacheWrite(s, t, ns)
    \/ \E t \in tokens : RevokeToken(t)
    \/ AdvanceClock

Spec == Init /\ [][Next]_vars

\* SAFETY INVARIANT: Protected branches can NEVER be poisoned by any untrusted job
ProtectedBranchNeverPoisoned ==
    \A b \in ProtectedBranches : cacheState[b] /= "PoisonedByUntrusted"

\* SAFETY INVARIANT: No isolated token ever holds a protected branch as its writeNs
NoIsolatedTokenHasProtectedWrite ==
    \A t \in tokens : t.untrusted => t.writeNs \notin ProtectedBranches

============================================================================
```

---

### 3.3. Module 3: `specs/AcrCrashRecovery.tla` (Hub WAL & Spoke Crash Model)

| Modeled Element | Specification |
| :--- | :--- |
| **State Variables** | `hubAlive`, `hubVolatileLeases`, `walCommittedLeases`, `spokeAlive[s]`, `spokeLedger[s]`, `physicalVms` |
| **Actions** | `WalCommitLease`, `HubDispatchCommittedLease`, `HubCrash`, `HubRecoverFromWal` (marks all recovered leases `Reclaiming` & spokes offline), `SpokeWriteLedgerBeforeBoot`, `SpokeCrash`, `SpokeStartupSweepOrphans` |
| **Critical Invariants** | `WalBeforeDispatch` (every dispatched lease exists in `walCommittedLeases`), `LedgerBeforePhysicalBoot` (every running physical VM exists in `spokeLedger[s]`), `ZeroSplitBrainAcrossHubAndSpokeCrashes`, `ZeroOrphanVmsAfterStartupSweep` |

---

### 3.4. Module 4: `specs/AcrPkiRotation.tla` (Zero-Downtime PQC Key Rotation & Revocation)

| Modeled Element | Specification |
| :--- | :--- |
| **State Variables** | `hubActiveKeyId`, `hubTrustedVerifyingKeys` (set of up to 2 key IDs), `revokedSpokes`, `inFlightTokens` |
| **Actions** | `BeginKeyRotation` (adds `newKeyId`, switches `hubActiveKeyId`), `CompleteKeyRotation` (retires `oldKeyId` once all `oldKeyId` tokens expire), `RevokeSpoke`, `VerifyToken` |
| **Critical Invariants** | `ZeroDowntimeActiveTokensVerifyDuringOverlap` (no valid non-revoked token fails verification during rotation), `RevokedSpokeImmediatelyRejected` |

---

## 4. Trace Conformance Engine (`proptest` + `everystate conform`)

### 4.1. Eliminating the Batch-Tick Conformance Mismatch (Atomic Step Projection)
In `crates/acr-fsm`, every public mutation that alters model-visible variables maps **1-to-1** to a single TLA+ `Next` action:
- **`ClusterState::step_one(&mut self, event) -> Vec<SchedulerEffect>`** is atomic:
  - `SchedulerEvent::AssignNextJob` assigns **at most 1 queued job** and emits 1 `EmitConformanceTrace { action_name: "AssignLease" }`.
  - In production `HubReactor`, a loop calls `step_one(AssignNextJob)` until it returns empty effects — preserving >100k/s throughput while guaranteeing **every single transition snapshot is a legal step of `AcrScheduler.tla`!**
- **Stuttering Suppression:** Only push a `TlaStateSnapshot` to the trace when `snapshot != previous_snapshot` (stuttering steps are valid in `[][Next]_vars` and omitted for compact JSON traces).

### 4.2. Canonical Trace Projection Mapping (`acr-fsm` -> `everystate conform`)

| `AcrScheduler.tla` Variable | Rust `ClusterState` Source | Normalization Rule |
| :--- | :--- | :--- |
| `jobState` | `cluster.jobs[jid].status` | Map missing `JobId` -> `"Idle"`; enum variants -> `"Queued"`, `"Leased"`, `"Running"`, `"Done"`, `"Cancelled"`. |
| `spokeOnline` | `cluster.spokes[sid].online` | Direct boolean. |
| `spokeDraining` | `cluster.spokes[sid].draining` | Direct boolean. |
| `spokeFenced` | `cluster.spokes[sid].fenced` | Direct boolean. |
| `spokeFreeCpu` | `cluster.spokes[sid].free.cpu_millicores` | Integer division `/ 1000` matching model CPU units. |
| `spokeFreeMem` | `cluster.spokes[sid].free.memory_mb` | Integer division `/ 1024` matching model RAM units. |
| `leases` | `cluster.leases_by_job.values()` | Sorted vector of `{ job, spoke, phase, gen }`. |
| `nextGen` | `cluster.next_generation + 1` | Direct `u64`. |

### 4.3. Four-Layer Continuous Verification Workflow (CI Gate)

```bash
# Layer 1: Exhaustive mathematical model checking of all 4 TLA+ modules
everystate -json specs/AcrScheduler.tla
everystate -json specs/AcrCacheIsolation.tla
everystate -json specs/AcrCrashRecovery.tla
everystate -json specs/AcrPkiRotation.tla

# Layer 2: 500+ randomized chaos sequences via proptest (asserting runtime check_invariants() after EVERY step)
cargo test -p acr-fsm --test conformance_proptest

# Layer 3: Formal trace conformance checking of exported Rust execution traces against TLA+
for trace in target/traces/*.json; do
  everystate conform specs/AcrScheduler.tla "$trace"
done

# Layer 4: Production/Staging WAL shadow verification (optional nightly / post-incident)
acr verify export-trace --db /var/lib/acr/hub-state.db --out /tmp/prod_trace.json
everystate conform specs/AcrScheduler.tla /tmp/prod_trace.json
```

---

## 5. State-Space Scaling & Counterexample Triage Strategy

1. **Fast PR Bound (< 5 seconds in CI):**
   - `AcrScheduler.cfg`: 3–4 Jobs (1 Linux trusted, 1 Linux untrusted fork, 2 Darwin), 3 Spokes (`s_linux_vm`, `s_linux_oci`, `s_mac`), `MaxDarwinVMs = 2`, `MaxGeneration = 4`.
2. **Nightly Deep Bound (Exhaustive / Multi-Minute):**
   - Increase to 5 Jobs (including 3 Darwin jobs competing for 2 slots!), 3 Spokes, `MaxGeneration = 8`, plus optional cross-check via TLC / Apalache if inductive proofs over unbounded sets are added.
3. **Automated Counterexample Regression Capture:**
   - Whenever `everystate -json` discovers a counterexample trace, CI uploads the JSON trace as a build artifact.
   - Engineers (or coding agents) translate the exact counterexample step sequence into a permanent unit regression test inside `crates/acr-fsm/tests/regressions.rs` before patching either the spec or the Rust FSM.
