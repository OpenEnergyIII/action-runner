--------------------------- MODULE AcrPkiRotation ---------------------------
EXTENDS Naturals, FiniteSets

\* Action-Runner (acr) Zero-Downtime PKI Key Rotation & Immediate Revocation Spec
\*
\* Models Hub signing-key rotation with an overlapping trust window (`trustedKeyVers`)
\* alongside immediate Spoke revocation (`acr pki revoke --spoke <id>`):
\*   - Hub mints lease capability tokens signed with `activeKeyVer` and TTL = 1 tick.
\*   - During rotation, Hub introduces `activeKeyVer + 1` while keeping previous
\*     key version(s) in `trustedKeyVers` until all tokens signed by an older key expire.
\*   - Revoking a Spoke takes effect immediately regardless of key version or token TTL.
\*
\* Planted-defect flag:
\*   - DropOldKeyEarly (FALSE in ideal.cfg, TRUE in mutant-drop-old-key-early.cfg)
\*     When TRUE, Hub drops the previous signing key immediately on rotation while
\*     unexpired tokens signed by that key are still active.

CONSTANTS
    MaxKeyVer,
    MaxClock,
    DropOldKeyEarly

Spokes == {"s1", "s2"}

VARIABLES
    clock,           \* 0..MaxClock
    activeKeyVer,    \* 1..MaxKeyVer (current Hub signing key)
    trustedKeyVers,  \* SUBSET (1..MaxKeyVer) (keys accepted for verification)
    revokedSpokes,   \* SUBSET Spokes
    issuedTokens     \* Set of [spoke: Spokes, keyVer: 1..MaxKeyVer, exp: 1..(MaxClock + 1)]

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

\* 1. Hub issues a capability token to a non-revoked Spoke using the current active key.
IssueToken(s) ==
    /\ s \notin revokedSpokes
    /\ clock < MaxClock
    /\ LET tok == [spoke |-> s, keyVer |-> activeKeyVer, exp |-> clock + 1] IN
       /\ tok \notin issuedTokens
       /\ issuedTokens' = issuedTokens \cup {tok}
    /\ UNCHANGED <<clock, activeKeyVer, trustedKeyVers, revokedSpokes>>

\* 2. Hub rotates to a new signing key version.
\*    In ideal mode, keeps previous key versions in `trustedKeyVers` for zero-downtime overlap.
\*    When DropOldKeyEarly = TRUE (planted defect), drops previous keys immediately!
RotateKey ==
    /\ activeKeyVer < MaxKeyVer
    /\ LET nextVer == activeKeyVer + 1 IN
       /\ activeKeyVer' = nextVer
       /\ trustedKeyVers' = IF DropOldKeyEarly
                            THEN {nextVer}
                            ELSE trustedKeyVers \cup {nextVer}
    /\ UNCHANGED <<clock, revokedSpokes, issuedTokens>>

\* 3. Hub retires an old non-active key ONLY once all tokens signed by it have expired.
RetireExpiredKey(k) ==
    /\ k \in trustedKeyVers
    /\ k # activeKeyVer
    /\ \A tok \in issuedTokens : (tok.keyVer = k) => (tok.exp <= clock)
    /\ trustedKeyVers' = trustedKeyVers \ {k}
    /\ UNCHANGED <<clock, activeKeyVer, revokedSpokes, issuedTokens>>

\* 4. Operator runs `acr pki revoke --spoke <s>`: takes effect immediately.
RevokeSpoke(s) ==
    /\ s \notin revokedSpokes
    /\ revokedSpokes' = revokedSpokes \cup {s}
    /\ UNCHANGED <<clock, activeKeyVer, trustedKeyVers, issuedTokens>>

\* 5. Logical clock advances.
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

\* ============================================================================
\* SAFETY INVARIANTS
\* ============================================================================

TypeOK ==
    /\ clock \in 0..MaxClock
    /\ activeKeyVer \in 1..MaxKeyVer
    /\ trustedKeyVers \subseteq (1..MaxKeyVer)
    /\ revokedSpokes \subseteq Spokes

\* The active signing key must always be trusted for verification.
ActiveKeyAlwaysTrusted ==
    activeKeyVer \in trustedKeyVers

\* Zero-downtime guarantee: every unexpired token belonging to a non-revoked Spoke
\* MUST verify seamlessly across key rotations.
ZeroDowntimeActiveTokensVerify ==
    \A tok \in issuedTokens :
        (tok.spoke \notin revokedSpokes /\ clock < tok.exp) => Verifies(tok)

\* Immediate revocation: no token belonging to a revoked Spoke may ever verify.
RevokedSpokeImmediatelyRejected ==
    \A tok \in issuedTokens :
        (tok.spoke \in revokedSpokes) => ~Verifies(tok)

\* Expiration enforcement: expired tokens never verify.
ExpiredTokenRejected ==
    \A tok \in issuedTokens :
        (clock >= tok.exp) => ~Verifies(tok)

=============================================================================
