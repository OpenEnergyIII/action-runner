---------------------------- MODULE AcrScheduler ----------------------------
EXTENDS Naturals, FiniteSets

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
    jobState,
    leasePhase,
    leaseSpoke,
    leaseGen,
    physicalVms,
    spokeOnline,
    spokeFenced,
    freeSlots,
    nextGen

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

AssignJob(j, s) ==
    /\ CanAssign(j, s)
    /\ jobState' = [jobState EXCEPT ![j] = "Leased"]
    /\ leasePhase' = [leasePhase EXCEPT ![j] = "Minting"]
    /\ leaseSpoke' = [leaseSpoke EXCEPT ![j] = s]
    /\ leaseGen' = [leaseGen EXCEPT ![j] = nextGen]
    /\ freeSlots' = [freeSlots EXCEPT ![s] = @ - 1]
    /\ nextGen' = nextGen + 1
    /\ UNCHANGED <<physicalVms, spokeOnline, spokeFenced>>

ForgeJitMinted(j) ==
    /\ leasePhase[j] = "Minting"
    /\ jobState[j] = "Leased"
    /\ leaseSpoke[j] # "None"
    /\ spokeOnline[leaseSpoke[j]]
    /\ leasePhase' = [leasePhase EXCEPT ![j] = "PendingAck"]
    /\ UNCHANGED <<jobState, leaseSpoke, leaseGen, physicalVms,
                   spokeOnline, spokeFenced, freeSlots, nextGen>>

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

CancelJob(j) ==
    /\ jobState[j] \in {"Queued", "Leased", "Running"}
    /\ jobState' = [jobState EXCEPT ![j] = "Cancelled"]
    /\ leasePhase' = IF leasePhase[j] # "None"
                     THEN [leasePhase EXCEPT ![j] = "Reclaiming"]
                     ELSE leasePhase
    /\ UNCHANGED <<leaseSpoke, leaseGen, physicalVms,
                   spokeOnline, spokeFenced, freeSlots, nextGen>>

SpokeDisconnect(s) ==
    /\ spokeOnline[s]
    /\ spokeOnline' = [spokeOnline EXCEPT ![s] = FALSE]
    /\ leasePhase' = [j \in Jobs |->
                        IF leasePhase[j] # "None" /\ leaseSpoke[j] = s
                        THEN "Reclaiming"
                        ELSE leasePhase[j]]
    /\ UNCHANGED <<jobState, leaseSpoke, leaseGen, physicalVms,
                   spokeFenced, freeSlots, nextGen>>

SpokeSelfFence(s) ==
    /\ ~spokeOnline[s]
    /\ ~spokeFenced[s]
    /\ spokeFenced' = [spokeFenced EXCEPT ![s] = TRUE]
    /\ physicalVms' = {v \in physicalVms : v.spoke # s}
    /\ UNCHANGED <<jobState, leasePhase, leaseSpoke, leaseGen,
                   spokeOnline, freeSlots, nextGen>>

SpokeReconnect(s) ==
    /\ ~spokeOnline[s]
    /\ spokeOnline' = [spokeOnline EXCEPT ![s] = TRUE]
    /\ spokeFenced' = [spokeFenced EXCEPT ![s] = FALSE]
    /\ UNCHANGED <<jobState, leasePhase, leaseSpoke, leaseGen,
                   physicalVms, freeSlots, nextGen>>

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

\* Timing contract: T_hub_force_reclaim > T_spoke_self_fence ensures spokeFenced[s] holds before reclaim.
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
