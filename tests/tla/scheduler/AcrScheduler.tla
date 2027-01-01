---------------------------- MODULE AcrScheduler ----------------------------
EXTENDS Naturals, FiniteSets

\* Action-Runner (acr) Control-Plane Scheduler & Fencing Specification (v2)
\*
\* Models the Hub single-writer scheduling FSM alongside physical Spoke VMs:
\*   - Lease phases: None -> Minting -> PendingAck -> Active -> Reclaiming -> None
\*   - Separate Hub logical `leases` vs physical `physicalVms`
\*   - Spoke disconnect, local self-fencing watchdog (`SpokeSelfFence`),
\*     and Hub force-reclaim (`ForceReclaimFencedLease`)
\*   - Apple <= 2 Darwin VM SLA cap (with surplus Linux ARM64 overflow on Darwin)
\*   - Untrusted fork PR mandatory hardware VM isolation (`supports_strict_vm`)
\*
\* Planted-defect flags (all FALSE in ideal.cfg, selectively TRUE in mutants):
\*   - AllowUnsafeReclaim : Hub force-reclaims without waiting for Spoke self-fence
\*   - AllowThreeDarwin   : Hub permits up to 3 concurrent Darwin VMs on a Mac spoke
\*   - AllowForkOnNonVm   : Hub schedules untrusted fork PRs onto non-VM OCI spokes

CONSTANTS
    MaxGen,
    AllowUnsafeReclaim,
    AllowThreeDarwin,
    AllowForkOnNonVm

Spokes == {"kvm", "oci", "mac"}
DarwinSpokes == {"mac"}
StrictVmSpokes == {"kvm", "mac"}

Jobs == {"d1", "d2", "d3", "f1"}
DarwinJobs == {"d1", "d2", "d3"}
ForkJobs == {"f1"}

SpokeCap(s) == IF s = "mac" THEN 3 ELSE 2
DarwinLimit == IF AllowThreeDarwin THEN 3 ELSE 2

JobStates == {"Queued", "Leased", "Running", "Done", "Cancelled"}
LeasePhases == {"None", "Minting", "PendingAck", "Active", "Reclaiming"}

VARIABLES
    jobState,       \* [Jobs -> JobStates]
    leasePhase,     \* [Jobs -> LeasePhases]
    leaseSpoke,     \* [Jobs -> Spokes \cup {"None"}]
    leaseGen,       \* [Jobs -> 0..MaxGen]
    physicalVms,    \* Subset of [job: Jobs, spoke: Spokes, gen: 1..MaxGen]
    spokeOnline,    \* [Spokes -> BOOLEAN]
    spokeFenced,    \* [Spokes -> BOOLEAN]
    freeSlots,      \* [Spokes -> 0..3]
    nextGen         \* 1..(MaxGen + 1)

vars == <<jobState, leasePhase, leaseSpoke, leaseGen, physicalVms,
          spokeOnline, spokeFenced, freeSlots, nextGen>>

ActiveLeasesOn(s) ==
    {j \in Jobs : leasePhase[j] # "None" /\ leaseSpoke[j] = s}

DarwinLeasesOn(s) ==
    {j \in DarwinJobs : leasePhase[j] # "None" /\ leaseSpoke[j] = s}

DarwinPhysVmsOn(s) ==
    {v \in physicalVms : v.spoke = s /\ v.job \in DarwinJobs}

OsCompatible(j, s) ==
    (j \in DarwinJobs) => (s \in DarwinSpokes)

ForkIsolationOk(j, s) ==
    IF AllowForkOnNonVm
    THEN TRUE
    ELSE (j \in ForkJobs) => (s \in StrictVmSpokes)

CanAssign(j, s) ==
    /\ jobState[j] = "Queued"
    /\ leasePhase[j] = "None"
    /\ nextGen <= MaxGen
    /\ spokeOnline[s]
    /\ ~spokeFenced[s]
    /\ freeSlots[s] > 0
    /\ OsCompatible(j, s)
    /\ ForkIsolationOk(j, s)
    /\ ((j \in DarwinJobs) => Cardinality(DarwinLeasesOn(s)) < DarwinLimit)

Init ==
    /\ jobState = [j \in Jobs |-> "Queued"]
    /\ leasePhase = [j \in Jobs |-> "None"]
    /\ leaseSpoke = [j \in Jobs |-> "None"]
    /\ leaseGen = [j \in Jobs |-> 0]
    /\ physicalVms = {}
    /\ spokeOnline = [s \in Spokes |-> TRUE]
    /\ spokeFenced = [s \in Spokes |-> FALSE]
    /\ freeSlots = [s \in Spokes |-> SpokeCap(s)]
    /\ nextGen = 1

\* 1. Hub assigns a queued job to an eligible Spoke in phase Minting.
AssignJob(j, s) ==
    /\ CanAssign(j, s)
    /\ jobState' = [jobState EXCEPT ![j] = "Leased"]
    /\ leasePhase' = [leasePhase EXCEPT ![j] = "Minting"]
    /\ leaseSpoke' = [leaseSpoke EXCEPT ![j] = s]
    /\ leaseGen' = [leaseGen EXCEPT ![j] = nextGen]
    /\ freeSlots' = [freeSlots EXCEPT ![s] = @ - 1]
    /\ nextGen' = nextGen + 1
    /\ UNCHANGED <<physicalVms, spokeOnline, spokeFenced>>

\* 2. Forge adapter mints single-use JIT config; lease moves to PendingAck.
ForgeJitMinted(j) ==
    /\ leasePhase[j] = "Minting"
    /\ jobState[j] = "Leased"
    /\ leaseSpoke[j] # "None"
    /\ spokeOnline[leaseSpoke[j]]
    /\ leasePhase' = [leasePhase EXCEPT ![j] = "PendingAck"]
    /\ UNCHANGED <<jobState, leaseSpoke, leaseGen, physicalVms,
                   spokeOnline, spokeFenced, freeSlots, nextGen>>

\* 3. Forge JIT minting fails; Hub atomically refunds capacity and re-queues job.
ForgeJitMintFailed(j) ==
    /\ leasePhase[j] = "Minting"
    /\ leaseSpoke[j] # "None"
    /\ LET s == leaseSpoke[j] IN
       /\ leasePhase' = [leasePhase EXCEPT ![j] = "None"]
       /\ leaseSpoke' = [leaseSpoke EXCEPT ![j] = "None"]
       /\ leaseGen' = [leaseGen EXCEPT ![j] = 0]
       /\ freeSlots' = [freeSlots EXCEPT ![s] = @ + 1]
       /\ jobState' = IF jobState[j] = "Leased"
                      THEN [jobState EXCEPT ![j] = "Queued"]
                      ELSE jobState
    /\ UNCHANGED <<physicalVms, spokeOnline, spokeFenced, nextGen>>

\* 4. Spoke boots sandbox and acknowledges start; physical VM starts running.
AckLeaseStart(j) ==
    /\ leasePhase[j] = "PendingAck"
    /\ jobState[j] = "Leased"
    /\ leaseSpoke[j] # "None"
    /\ LET s == leaseSpoke[j]
           g == leaseGen[j] IN
       /\ spokeOnline[s]
       /\ ~spokeFenced[s]
       /\ leasePhase' = [leasePhase EXCEPT ![j] = "Active"]
       /\ jobState' = [jobState EXCEPT ![j] = "Running"]
       /\ physicalVms' = physicalVms \cup {[job |-> j, spoke |-> s, gen |-> g]}
    /\ UNCHANGED <<leaseSpoke, leaseGen, spokeOnline, spokeFenced, freeSlots, nextGen>>

\* 5. Spoke fails to boot sandbox before starting; Hub refunds capacity and re-queues.
LeaseBootFailed(j) ==
    /\ leasePhase[j] = "PendingAck"
    /\ leaseSpoke[j] # "None"
    /\ LET s == leaseSpoke[j] IN
       /\ spokeOnline[s]
       /\ leasePhase' = [leasePhase EXCEPT ![j] = "None"]
       /\ leaseSpoke' = [leaseSpoke EXCEPT ![j] = "None"]
       /\ leaseGen' = [leaseGen EXCEPT ![j] = 0]
       /\ freeSlots' = [freeSlots EXCEPT ![s] = @ + 1]
       /\ jobState' = IF jobState[j] = "Leased"
                      THEN [jobState EXCEPT ![j] = "Queued"]
                      ELSE jobState
    /\ UNCHANGED <<physicalVms, spokeOnline, spokeFenced, nextGen>>

\* 6. Running job finishes cleanly; sandbox is destroyed and capacity returned.
CompleteJob(j) ==
    /\ leasePhase[j] = "Active"
    /\ jobState[j] = "Running"
    /\ leaseSpoke[j] # "None"
    /\ LET s == leaseSpoke[j]
           g == leaseGen[j] IN
       /\ spokeOnline[s]
       /\ [job |-> j, spoke |-> s, gen |-> g] \in physicalVms
       /\ leasePhase' = [leasePhase EXCEPT ![j] = "None"]
       /\ leaseSpoke' = [leaseSpoke EXCEPT ![j] = "None"]
       /\ leaseGen' = [leaseGen EXCEPT ![j] = 0]
       /\ physicalVms' = physicalVms \ {[job |-> j, spoke |-> s, gen |-> g]}
       /\ freeSlots' = [freeSlots EXCEPT ![s] = @ + 1]
       /\ jobState' = [jobState EXCEPT ![j] = "Done"]
    /\ UNCHANGED <<spokeOnline, spokeFenced, nextGen>>

\* 7. Forge cancels a queued/leased/running job; any active lease moves to Reclaiming.
CancelJob(j) ==
    /\ jobState[j] \in {"Queued", "Leased", "Running"}
    /\ jobState' = [jobState EXCEPT ![j] = "Cancelled"]
    /\ leasePhase' = IF leasePhase[j] # "None"
                     THEN [leasePhase EXCEPT ![j] = "Reclaiming"]
                     ELSE leasePhase
    /\ UNCHANGED <<leaseSpoke, leaseGen, physicalVms,
                   spokeOnline, spokeFenced, freeSlots, nextGen>>

\* 8. Spoke misses Hub heartbeats (15s); Hub marks Spoke offline and moves its leases to Reclaiming.
SpokeDisconnect(s) ==
    /\ spokeOnline[s]
    /\ spokeOnline' = [spokeOnline EXCEPT ![s] = FALSE]
    /\ leasePhase' = [j \in Jobs |->
                        IF leasePhase[j] # "None" /\ leaseSpoke[j] = s
                        THEN "Reclaiming"
                        ELSE leasePhase[j]]
    /\ UNCHANGED <<jobState, leaseSpoke, leaseGen, physicalVms,
                   spokeFenced, freeSlots, nextGen>>

\* 9. Spoke local watchdog (30s) fires: kills ALL local physical VMs and marks itself fenced.
SpokeSelfFence(s) ==
    /\ ~spokeOnline[s]
    /\ ~spokeFenced[s]
    /\ spokeFenced' = [spokeFenced EXCEPT ![s] = TRUE]
    /\ physicalVms' = {v \in physicalVms : v.spoke # s}
    /\ UNCHANGED <<jobState, leasePhase, leaseSpoke, leaseGen,
                   spokeOnline, freeSlots, nextGen>>

\* 10. Spoke reconnects to Hub and clears fenced marker.
SpokeReconnect(s) ==
    /\ ~spokeOnline[s]
    /\ spokeOnline' = [spokeOnline EXCEPT ![s] = TRUE]
    /\ spokeFenced' = [spokeFenced EXCEPT ![s] = FALSE]
    /\ UNCHANGED <<jobState, leasePhase, leaseSpoke, leaseGen,
                   physicalVms, freeSlots, nextGen>>

\* 11. Online Spoke executes fenced teardown and confirms lease reclamation.
ReclaimLeaseOnline(j) ==
    /\ leasePhase[j] = "Reclaiming"
    /\ leaseSpoke[j] # "None"
    /\ LET s == leaseSpoke[j]
           g == leaseGen[j] IN
       /\ spokeOnline[s]
       /\ leasePhase' = [leasePhase EXCEPT ![j] = "None"]
       /\ leaseSpoke' = [leaseSpoke EXCEPT ![j] = "None"]
       /\ leaseGen' = [leaseGen EXCEPT ![j] = 0]
       /\ physicalVms' = physicalVms \ {[job |-> j, spoke |-> s, gen |-> g]}
       /\ freeSlots' = [freeSlots EXCEPT ![s] = @ + 1]
       /\ jobState' = IF jobState[j] \in {"Leased", "Running"}
                      THEN [jobState EXCEPT ![j] = "Queued"]
                      ELSE jobState
    /\ UNCHANGED <<spokeOnline, spokeFenced, nextGen>>

\* 12. Hub force-reclaims a lease on an offline Spoke (45s horizon).
\*     In ideal mode, MUST wait until Spoke has passed its 30s self-fence horizon (`spokeFenced[s]`).
\*     When AllowUnsafeReclaim = TRUE (planted defect), Hub skips the self-fence check!
ForceReclaimFencedLease(j) ==
    /\ leasePhase[j] = "Reclaiming"
    /\ leaseSpoke[j] # "None"
    /\ LET s == leaseSpoke[j] IN
       /\ ~spokeOnline[s]
       /\ (AllowUnsafeReclaim \/ spokeFenced[s])
       /\ leasePhase' = [leasePhase EXCEPT ![j] = "None"]
       /\ leaseSpoke' = [leaseSpoke EXCEPT ![j] = "None"]
       /\ leaseGen' = [leaseGen EXCEPT ![j] = 0]
       /\ freeSlots' = [freeSlots EXCEPT ![s] = @ + 1]
       /\ jobState' = IF jobState[j] \in {"Leased", "Running"}
                      THEN [jobState EXCEPT ![j] = "Queued"]
                      ELSE jobState
    /\ UNCHANGED <<physicalVms, spokeOnline, spokeFenced, nextGen>>

Next ==
    \/ \E j \in Jobs, s \in Spokes : AssignJob(j, s)
    \/ \E j \in Jobs :
         \/ ForgeJitMinted(j)
         \/ ForgeJitMintFailed(j)
         \/ AckLeaseStart(j)
         \/ LeaseBootFailed(j)
         \/ CompleteJob(j)
         \/ CancelJob(j)
         \/ ReclaimLeaseOnline(j)
         \/ ForceReclaimFencedLease(j)
    \/ \E s \in Spokes :
         \/ SpokeDisconnect(s)
         \/ SpokeSelfFence(s)
         \/ SpokeReconnect(s)

Spec == Init /\ [][Next]_vars

\* ============================================================================
\* SAFETY INVARIANTS
\* ============================================================================

TypeOK ==
    /\ jobState \in [Jobs -> JobStates]
    /\ leasePhase \in [Jobs -> LeasePhases]
    /\ leaseSpoke \in [Jobs -> Spokes \cup {"None"}]
    /\ leaseGen \in [Jobs -> 0..MaxGen]
    /\ spokeOnline \in [Spokes -> BOOLEAN]
    /\ spokeFenced \in [Spokes -> BOOLEAN]
    /\ freeSlots \in [Spokes -> 0..3]
    /\ nextGen \in 1..(MaxGen + 1)

BudgetConservation ==
    \A s \in Spokes :
        freeSlots[s] + Cardinality(ActiveLeasesOn(s)) = SpokeCap(s)

AppleDarwinSlaLimit ==
    \A s \in Spokes :
        IF s \in DarwinSpokes
        THEN Cardinality(DarwinLeasesOn(s)) <= 2 /\ Cardinality(DarwinPhysVmsOn(s)) <= 2
        ELSE Cardinality(DarwinLeasesOn(s)) = 0 /\ Cardinality(DarwinPhysVmsOn(s)) = 0

NoPhysicalSplitBrain ==
    \A j \in Jobs :
        Cardinality({v \in physicalVms : v.job = j}) <= 1

EveryPhysicalVmIsTracked ==
    \A v \in physicalVms :
        /\ leasePhase[v.job] # "None"
        /\ leaseSpoke[v.job] = v.spoke
        /\ leaseGen[v.job] = v.gen

UntrustedForkHardwareIsolation ==
    \A j \in ForkJobs :
        leasePhase[j] # "None" => leaseSpoke[j] \in StrictVmSpokes

NoActiveLeaseForTerminalJob ==
    \A j \in Jobs :
        (jobState[j] \in {"Done", "Cancelled"} /\ leasePhase[j] # "None")
            => leasePhase[j] = "Reclaiming"

=============================================================================
