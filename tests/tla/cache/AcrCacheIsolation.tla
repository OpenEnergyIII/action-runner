------------------------- MODULE AcrCacheIsolation -------------------------
EXTENDS Naturals, FiniteSets

CONSTANTS
    MaxClock,
    MaxTokens,
    AllowForkWriteProtected

Spokes == {"s1", "s2"}
Namespaces == {"protected_main", "isolated_pr", "isolated_fork"}
TokenKinds == {"trusted", "pr", "fork"}
CacheStates == {"Empty", "Trusted", "Untrusted"}

WriteNsFor(kind) ==
    CASE kind = "trusted" -> "protected_main"
      [] kind = "pr"      -> "isolated_pr"
      [] kind = "fork"    -> "isolated_fork"

ReadNsFor(kind) ==
    CASE kind = "trusted" -> {"protected_main"}
      [] kind = "pr"      -> {"isolated_pr", "protected_main"}
      [] kind = "fork"    -> {"isolated_fork", "protected_main"}

VARIABLES
    clock,
    tokens,
    nextTokenId,
    cacheState,
    acceptedWrites

vars == <<clock, tokens, nextTokenId, cacheState, acceptedWrites>>

Init ==
    /\ clock = 0
    /\ tokens = {}
    /\ nextTokenId = 1
    /\ cacheState = [ns \in Namespaces |-> "Empty"]
    /\ acceptedWrites = {}

IssueToken(s, kind) ==
    /\ nextTokenId <= MaxTokens
    /\ LET tok == [
           id |-> nextTokenId,
           spoke |-> s,
           kind |-> kind,
           writeNs |-> WriteNsFor(kind),
           exp |-> clock + 1,
           revoked |-> FALSE
       ] IN
       /\ tokens' = tokens \cup {tok}
       /\ nextTokenId' = nextTokenId + 1
    /\ UNCHANGED <<clock, cacheState, acceptedWrites>>

WriteAllowed(tok, callerSpoke, targetNs) ==
    /\ callerSpoke = tok.spoke
    /\ ~tok.revoked
    /\ clock < tok.exp
    /\ (targetNs = tok.writeNs
        \/ (AllowForkWriteProtected /\ tok.kind = "fork" /\ targetNs = "protected_main"))

AttemptWrite(tok, callerSpoke, targetNs) ==
    /\ tok \in tokens
    /\ IF WriteAllowed(tok, callerSpoke, targetNs)
       THEN /\ cacheState' = [cacheState EXCEPT ![targetNs] =
                                IF tok.kind = "fork" \/ @ = "Untrusted"
                                THEN "Untrusted"
                                ELSE "Trusted"]
            /\ acceptedWrites' = acceptedWrites \cup {[
                   tokenSpoke |-> tok.spoke,
                   callerSpoke |-> callerSpoke,
                   kind |-> tok.kind,
                   targetNs |-> targetNs,
                   writeTime |-> clock,
                   tokenExp |-> tok.exp,
                   wasRevoked |-> tok.revoked
               ]}
       ELSE UNCHANGED <<cacheState, acceptedWrites>>
    /\ UNCHANGED <<clock, tokens, nextTokenId>>

RevokeToken(tok) ==
    /\ tok \in tokens
    /\ ~tok.revoked
    /\ tokens' = (tokens \ {tok}) \cup {[tok EXCEPT !.revoked = TRUE]}
    /\ UNCHANGED <<clock, nextTokenId, cacheState, acceptedWrites>>

AdvanceClock ==
    /\ clock < MaxClock
    /\ clock' = clock + 1
    /\ UNCHANGED <<tokens, nextTokenId, cacheState, acceptedWrites>>

Next ==
    \/ \E s \in Spokes, k \in TokenKinds : IssueToken(s, k)
    \/ \E tok \in tokens, s \in Spokes, ns \in Namespaces : AttemptWrite(tok, s, ns)
    \/ \E tok \in tokens : RevokeToken(tok)
    \/ AdvanceClock

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ clock \in 0..MaxClock
    /\ nextTokenId \in 1..(MaxTokens + 1)
    /\ cacheState \in [Namespaces -> CacheStates]

ProtectedBranchNeverPoisoned ==
    cacheState["protected_main"] # "Untrusted"

TokenWriteScopeIsolation ==
    \A tok \in tokens : (tok.kind # "trusted") => (tok.writeNs # "protected_main")

NoCrossSpokeTokenForwarding ==
    \A w \in acceptedWrites : w.callerSpoke = w.tokenSpoke

ExpiredOrRevokedTokenRejected ==
    \A w \in acceptedWrites : w.writeTime < w.tokenExp /\ ~w.wasRevoked

=============================================================================
