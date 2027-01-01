--------------------------- MODULE AcrPkiRotation ---------------------------
EXTENDS Naturals, FiniteSets

CONSTANTS
    MaxKeyVer,
    MaxClock,
    DropOldKeyEarly

Spokes == {"s1", "s2"}

VARIABLES
    clock,
    activeKeyVer,
    trustedKeyVers,
    revokedSpokes,
    issuedTokens

vars == <<clock, activeKeyVer, trustedKeyVers, revokedSpokes, issuedTokens>>

Verifies(tok) ==
    /\ tok.keyVer \in trustedKeyVers
    /\ tok.spoke \notin revokedSpokes
    /\ clock < tok.exp

Init ==
    /\ clock = 0
    /\ activeKeyVer = 1
    /\ trustedKeyVers = {1}
    /\ revokedSpokes = {}
    /\ issuedTokens = {}

IssueToken(s) ==
    /\ s \notin revokedSpokes
    /\ clock < MaxClock
    /\ LET tok == [spoke |-> s, keyVer |-> activeKeyVer, exp |-> clock + 1] IN
       /\ tok \notin issuedTokens
       /\ issuedTokens' = issuedTokens \cup {tok}
    /\ UNCHANGED <<clock, activeKeyVer, trustedKeyVers, revokedSpokes>>

RotateKey ==
    /\ activeKeyVer < MaxKeyVer
    /\ LET nextVer == activeKeyVer + 1 IN
       /\ activeKeyVer' = nextVer
       /\ trustedKeyVers' = IF DropOldKeyEarly
                            THEN {nextVer}
                            ELSE trustedKeyVers \cup {nextVer}
    /\ UNCHANGED <<clock, revokedSpokes, issuedTokens>>

RetireExpiredKey(k) ==
    /\ k \in trustedKeyVers
    /\ k # activeKeyVer
    /\ \A tok \in issuedTokens : (tok.keyVer = k) => (tok.exp <= clock)
    /\ trustedKeyVers' = trustedKeyVers \ {k}
    /\ UNCHANGED <<clock, activeKeyVer, revokedSpokes, issuedTokens>>

RevokeSpoke(s) ==
    /\ s \notin revokedSpokes
    /\ revokedSpokes' = revokedSpokes \cup {s}
    /\ UNCHANGED <<clock, activeKeyVer, trustedKeyVers, issuedTokens>>

AdvanceClock ==
    /\ clock < MaxClock
    /\ clock' = clock + 1
    /\ UNCHANGED <<activeKeyVer, trustedKeyVers, revokedSpokes, issuedTokens>>

Next ==
    \/ \E s \in Spokes : IssueToken(s)
    \/ RotateKey
    \/ \E k \in trustedKeyVers : RetireExpiredKey(k)
    \/ \E s \in Spokes : RevokeSpoke(s)
    \/ AdvanceClock

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ clock \in 0..MaxClock
    /\ activeKeyVer \in 1..MaxKeyVer
    /\ trustedKeyVers \subseteq (1..MaxKeyVer)
    /\ revokedSpokes \subseteq Spokes

ActiveKeyAlwaysTrusted ==
    activeKeyVer \in trustedKeyVers

ZeroDowntimeActiveTokensVerify ==
    \A tok \in issuedTokens :
        (tok.spoke \notin revokedSpokes /\ clock < tok.exp) => Verifies(tok)

RevokedSpokeImmediatelyRejected ==
    \A tok \in issuedTokens :
        (tok.spoke \in revokedSpokes) => ~Verifies(tok)

ExpiredTokenRejected ==
    \A tok \in issuedTokens :
        (clock >= tok.exp) => ~Verifies(tok)

=============================================================================
