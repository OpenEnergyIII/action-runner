-------------------------- MODULE AcrCrashRecovery --------------------------
EXTENDS Naturals, FiniteSets

CONSTANTS
    MaxGen,
    AllowDispatchBeforeWal

Jobs == {"j1", "j2"}
LeaseStates == {"None", "Active", "Reclaiming"}

VARIABLES
    hubAlive,
    hubLeases,
    hubGen,
    walLeases,
    walGen,
    wireDispatched,
    spokeAlive,
    spokeLedger,
    runningSandboxes,
    needsOrphanSweep,
    nextGen

vars == <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
          spokeAlive, spokeLedger, runningSandboxes, needsOrphanSweep, nextGen>>

Init ==
    /\ hubAlive = TRUE
    /\ hubLeases = [j \in Jobs |-> "None"]
    /\ hubGen = [j \in Jobs |-> 0]
    /\ walLeases = [j \in Jobs |-> "None"]
    /\ walGen = [j \in Jobs |-> 0]
    /\ wireDispatched = {}
    /\ spokeAlive = TRUE
    /\ spokeLedger = {}
    /\ runningSandboxes = {}
    /\ needsOrphanSweep = FALSE
    /\ nextGen = 1

HubCommitWal(j) ==
    /\ hubAlive
    /\ hubLeases[j] = "None"
    /\ walLeases[j] = "None"
    /\ nextGen <= MaxGen
    /\ hubLeases' = [hubLeases EXCEPT ![j] = "Active"]
    /\ hubGen' = [hubGen EXCEPT ![j] = nextGen]
    /\ walLeases' = [walLeases EXCEPT ![j] = "Active"]
    /\ walGen' = [walGen EXCEPT ![j] = nextGen]
    /\ nextGen' = nextGen + 1
    /\ UNCHANGED <<hubAlive, wireDispatched, spokeAlive, spokeLedger,
                   runningSandboxes, needsOrphanSweep>>

HubDispatchCommitted(j) ==
    /\ hubAlive
    /\ hubLeases[j] = "Active"
    /\ walLeases[j] = "Active"
    /\ walGen[j] = hubGen[j]
    /\ LET cmd == [job |-> j, gen |-> hubGen[j]] IN
       /\ cmd \notin wireDispatched
       /\ wireDispatched' = wireDispatched \cup {cmd}
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen,
                   spokeAlive, spokeLedger, runningSandboxes, needsOrphanSweep, nextGen>>

HubDispatchBeforeWalBug(j) ==
    /\ AllowDispatchBeforeWal
    /\ hubAlive
    /\ hubLeases[j] = "None"
    /\ walLeases[j] = "None"
    /\ nextGen <= MaxGen
    /\ hubLeases' = [hubLeases EXCEPT ![j] = "Active"]
    /\ hubGen' = [hubGen EXCEPT ![j] = nextGen]
    /\ wireDispatched' = wireDispatched \cup {[job |-> j, gen |-> nextGen]}
    /\ nextGen' = nextGen + 1
    /\ UNCHANGED <<hubAlive, walLeases, walGen, spokeAlive, spokeLedger,
                   runningSandboxes, needsOrphanSweep>>

HubCrash ==
    /\ hubAlive
    /\ hubAlive' = FALSE
    /\ hubLeases' = [j \in Jobs |-> "None"]
    /\ hubGen' = [j \in Jobs |-> 0]
    /\ UNCHANGED <<walLeases, walGen, wireDispatched, spokeAlive,
                   spokeLedger, runningSandboxes, needsOrphanSweep, nextGen>>

HubRestartReplay ==
    /\ ~hubAlive
    /\ hubAlive' = TRUE
    /\ hubLeases' = [j \in Jobs |->
                       IF walLeases[j] = "None" THEN "None" ELSE "Reclaiming"]
    /\ hubGen' = walGen
    /\ walLeases' = [j \in Jobs |->
                       IF walLeases[j] = "None" THEN "None" ELSE "Reclaiming"]
    /\ UNCHANGED <<walGen, wireDispatched, spokeAlive, spokeLedger,
                   runningSandboxes, needsOrphanSweep, nextGen>>

SpokeWriteLedger(cmd) ==
    /\ spokeAlive
    /\ ~needsOrphanSweep
    /\ cmd \in wireDispatched
    /\ cmd \notin spokeLedger
    /\ spokeLedger' = spokeLedger \cup {cmd}
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
                   spokeAlive, runningSandboxes, needsOrphanSweep, nextGen>>

SpokeBootSandbox(cmd) ==
    /\ spokeAlive
    /\ ~needsOrphanSweep
    /\ cmd \in spokeLedger
    /\ cmd \notin runningSandboxes
    /\ runningSandboxes' = runningSandboxes \cup {cmd}
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
                   spokeAlive, spokeLedger, needsOrphanSweep, nextGen>>

SpokeCrash ==
    /\ spokeAlive
    /\ spokeAlive' = FALSE
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
                   spokeLedger, runningSandboxes, needsOrphanSweep, nextGen>>

SpokeRestart ==
    /\ ~spokeAlive
    /\ spokeAlive' = TRUE
    /\ needsOrphanSweep' = TRUE
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
                   spokeLedger, runningSandboxes, nextGen>>

SpokeSweepOrphans ==
    /\ spokeAlive
    /\ needsOrphanSweep
    /\ runningSandboxes' = runningSandboxes \ spokeLedger
    /\ spokeLedger' = {}
    /\ needsOrphanSweep' = FALSE
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
                   spokeAlive, nextGen>>

HubReclaimLease(j) ==
    /\ hubAlive
    /\ spokeAlive
    /\ ~needsOrphanSweep
    /\ hubLeases[j] = "Reclaiming"
    /\ LET cmd == [job |-> j, gen |-> hubGen[j]] IN
       /\ hubLeases' = [hubLeases EXCEPT ![j] = "None"]
       /\ hubGen' = [hubGen EXCEPT ![j] = 0]
       /\ walLeases' = [walLeases EXCEPT ![j] = "None"]
       /\ walGen' = [walGen EXCEPT ![j] = 0]
       /\ wireDispatched' = wireDispatched \ {cmd}
       /\ spokeLedger' = spokeLedger \ {cmd}
       /\ runningSandboxes' = runningSandboxes \ {cmd}
    /\ UNCHANGED <<hubAlive, spokeAlive, needsOrphanSweep, nextGen>>

CompleteJob(j) ==
    /\ hubAlive
    /\ spokeAlive
    /\ ~needsOrphanSweep
    /\ hubLeases[j] = "Active"
    /\ LET cmd == [job |-> j, gen |-> hubGen[j]] IN
       /\ cmd \in runningSandboxes
       /\ hubLeases' = [hubLeases EXCEPT ![j] = "None"]
       /\ hubGen' = [hubGen EXCEPT ![j] = 0]
       /\ walLeases' = [walLeases EXCEPT ![j] = "None"]
       /\ walGen' = [walGen EXCEPT ![j] = 0]
       /\ wireDispatched' = wireDispatched \ {cmd}
       /\ spokeLedger' = spokeLedger \ {cmd}
       /\ runningSandboxes' = runningSandboxes \ {cmd}
    /\ UNCHANGED <<hubAlive, spokeAlive, needsOrphanSweep, nextGen>>

Next ==
    \/ \E j \in Jobs :
         \/ HubCommitWal(j)
         \/ HubDispatchCommitted(j)
         \/ HubDispatchBeforeWalBug(j)
         \/ HubReclaimLease(j)
         \/ CompleteJob(j)
    \/ \E cmd \in wireDispatched : SpokeWriteLedger(cmd)
    \/ \E cmd \in spokeLedger : SpokeBootSandbox(cmd)
    \/ HubCrash
    \/ HubRestartReplay
    \/ SpokeCrash
    \/ SpokeRestart
    \/ SpokeSweepOrphans

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ hubAlive \in BOOLEAN
    /\ hubLeases \in [Jobs -> LeaseStates]
    /\ hubGen \in [Jobs -> 0..MaxGen]
    /\ walLeases \in [Jobs -> LeaseStates]
    /\ walGen \in [Jobs -> 0..MaxGen]
    /\ spokeAlive \in BOOLEAN
    /\ needsOrphanSweep \in BOOLEAN
    /\ nextGen \in 1..(MaxGen + 1)

WalBeforeDispatch ==
    \A cmd \in wireDispatched :
        walLeases[cmd.job] # "None" /\ walGen[cmd.job] = cmd.gen

LedgerBeforeBoot ==
    runningSandboxes \subseteq spokeLedger

NoUntrackedSandbox ==
    \A vm \in runningSandboxes :
        vm \in spokeLedger /\ vm \in wireDispatched

HubMatchesWal ==
    hubAlive => (\A j \in Jobs :
        hubLeases[j] = walLeases[j] /\ hubGen[j] = walGen[j])

=============================================================================
