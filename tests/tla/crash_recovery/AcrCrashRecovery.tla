-------------------------- MODULE AcrCrashRecovery --------------------------
EXTENDS Naturals, FiniteSets

\* Action-Runner (acr) Hub & Spoke Crash-Recovery Specification
\*
\* Models durability ordering across sudden SIGKILL / power loss:
\*   1. Hub WAL-before-dispatch: Hub commits every lease allocation durably to
\*      SQLite WAL (`synchronous=FULL`) BEFORE emitting a dispatch command on the wire.
\*   2. Hub crash & replay: On restart after SIGKILL, Hub replays durable WAL state
\*      and transitions all recovered Active leases to Reclaiming for clean reconciliation.
\*   3. Spoke write-ledger-before-boot: Before starting any VMM/sandbox, Spoke writes
\*      `(job, gen)` durably to its local crash ledger.
\*   4. Spoke crash & startup orphan sweep: After an unexpected reboot/SIGKILL, Spoke
\*      runs `sweep_orphans()` against its durable crash ledger before accepting work.
\*
\* Planted-defect flag:
\*   - AllowDispatchBeforeWal (FALSE in ideal.cfg, TRUE in mutant-dispatch-before-wal.cfg)
\*     When TRUE, Hub dispatches a lease on the wire before committing to its WAL.

CONSTANTS
    MaxGen,
    AllowDispatchBeforeWal

Jobs == {"j1", "j2"}
LeaseStates == {"None", "Active", "Reclaiming"}

VARIABLES
    hubAlive,          \* BOOLEAN
    hubLeases,         \* [Jobs -> LeaseStates] (volatile Hub memory)
    hubGen,            \* [Jobs -> 0..MaxGen]
    walLeases,         \* [Jobs -> LeaseStates] (durable SQLite WAL)
    walGen,            \* [Jobs -> 0..MaxGen]
    wireDispatched,    \* Set of [job: Jobs, gen: 1..MaxGen]
    spokeAlive,        \* BOOLEAN
    spokeLedger,       \* Set of [job: Jobs, gen: 1..MaxGen] (durable local crash ledger)
    runningSandboxes,  \* Set of [job: Jobs, gen: 1..MaxGen] (physical VMs/processes)
    needsOrphanSweep,  \* BOOLEAN (TRUE on Spoke boot until sweep_orphans finishes)
    nextGen            \* 1..(MaxGen + 1)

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

\* 1. Hub durably commits a new lease to SQLite WAL (WAL-before-effect).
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

\* 2. Hub dispatches a WAL-committed lease command to the Spoke over the wire.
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

\* 2b. Planted defect: Hub dispatches a lease to the wire BEFORE committing to WAL!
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

\* 3. Hub suffers sudden SIGKILL; volatile memory is wiped, WAL survives.
HubCrash ==
    /\ hubAlive
    /\ hubAlive' = FALSE
    /\ hubLeases' = [j \in Jobs |-> "None"]
    /\ hubGen' = [j \in Jobs |-> 0]
    /\ UNCHANGED <<walLeases, walGen, wireDispatched, spokeAlive,
                   spokeLedger, runningSandboxes, needsOrphanSweep, nextGen>>

\* 4. Hub restarts, replays durable WAL, and moves all recovered leases to Reclaiming.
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

\* 5. Spoke receives dispatched lease and writes durable local crash ledger BEFORE boot.
SpokeWriteLedger(cmd) ==
    /\ spokeAlive
    /\ ~needsOrphanSweep
    /\ cmd \in wireDispatched
    /\ cmd \notin spokeLedger
    /\ spokeLedger' = spokeLedger \cup {cmd}
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
                   spokeAlive, runningSandboxes, needsOrphanSweep, nextGen>>

\* 6. Spoke boots sandbox ONLY after its handle is durably recorded in `spokeLedger`.
SpokeBootSandbox(cmd) ==
    /\ spokeAlive
    /\ ~needsOrphanSweep
    /\ cmd \in spokeLedger
    /\ cmd \notin runningSandboxes
    /\ runningSandboxes' = runningSandboxes \cup {cmd}
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
                   spokeAlive, spokeLedger, needsOrphanSweep, nextGen>>

\* 7. Spoke crashes (SIGKILL); durable ledger and any live VMM processes linger until reboot sweep.
SpokeCrash ==
    /\ spokeAlive
    /\ spokeAlive' = FALSE
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
                   spokeLedger, runningSandboxes, needsOrphanSweep, nextGen>>

\* 8. Spoke restarts and enters mandatory startup orphan-sweep gate.
SpokeRestart ==
    /\ ~spokeAlive
    /\ spokeAlive' = TRUE
    /\ needsOrphanSweep' = TRUE
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
                   spokeLedger, runningSandboxes, nextGen>>

\* 9. Spoke runs `sweep_orphans()`: kills all sandboxes recorded in its durable crash ledger.
SpokeSweepOrphans ==
    /\ spokeAlive
    /\ needsOrphanSweep
    /\ runningSandboxes' = runningSandboxes \ spokeLedger
    /\ spokeLedger' = {}
    /\ needsOrphanSweep' = FALSE
    /\ UNCHANGED <<hubAlive, hubLeases, hubGen, walLeases, walGen, wireDispatched,
                   spokeAlive, nextGen>>

\* 10. Hub reconciles a Reclaiming lease with a live Spoke and clears WAL + wire + sandbox.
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

\* 11. Normal job completion tears down sandbox, ledger, wire, Hub memory, and WAL atomically.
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

\* ============================================================================
\* SAFETY INVARIANTS
\* ============================================================================

TypeOK ==
    /\ hubAlive \in BOOLEAN
    /\ hubLeases \in [Jobs -> LeaseStates]
    /\ hubGen \in [Jobs -> 0..MaxGen]
    /\ walLeases \in [Jobs -> LeaseStates]
    /\ walGen \in [Jobs -> 0..MaxGen]
    /\ spokeAlive \in BOOLEAN
    /\ needsOrphanSweep \in BOOLEAN
    /\ nextGen \in 1..(MaxGen + 1)

\* Core durability invariant: every lease dispatched on the wire MUST already exist in Hub's WAL.
WalBeforeDispatch ==
    \A cmd \in wireDispatched :
        walLeases[cmd.job] # "None" /\ walGen[cmd.job] = cmd.gen

\* Spoke durability invariant: every running physical sandbox MUST be recorded in the crash ledger.
LedgerBeforeBoot ==
    runningSandboxes \subseteq spokeLedger

\* After Spoke crash + startup orphan sweep, no unrecorded ghost sandbox can survive.
NoUntrackedSandbox ==
    \A vm \in runningSandboxes :
        vm \in spokeLedger /\ vm \in wireDispatched

\* Hub live volatile state never diverges from durable WAL when Hub is online.
HubMatchesWal ==
    hubAlive => (\A j \in Jobs :
        hubLeases[j] = walLeases[j] /\ hubGen[j] = walGen[j])

=============================================================================
