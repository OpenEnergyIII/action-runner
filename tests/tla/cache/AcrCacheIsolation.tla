------------------------- MODULE AcrCacheIsolation -------------------------
EXTENDS Naturals, FiniteSets

\* Action-Runner (acr) Cache Anti-Poisoning & Capability Token Isolation Spec
\*
\* Models per-lease signed cache capability tokens across Spokes, trust tiers,
\* branch/fork namespaces, token revocation, and logical clock expiration:
\*   - Protected branch jobs write `protected_main` and read `protected_main`
\*   - Internal PR jobs write `isolated_pr` and read {`isolated_pr`, `protected_main`}
\*   - Untrusted fork PR jobs write `isolated_fork` and read {`isolated_fork`, `protected_main`}
\*   - Every token is strictly bound to `(spoke, writeNs, exp, revoked)`
\*
\* Planted-defect flag:
\*   - AllowForkWriteProtected (FALSE in ideal.cfg, TRUE in mutant-fork-writes-main.cfg)
\*     When TRUE, an untrusted fork token is permitted to write `protected_main`.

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
    clock,          \* 0..MaxClock
    tokens,         \* Set of [id, spoke, kind, writeNs, exp, revoked]
    nextTokenId,    \* 1..(MaxTokens + 1)
    cacheState,     \* [Namespaces -> CacheStates]
    acceptedWrites  \* Set of [tokenSpoke, callerSpoke, kind, targetNs, writeTime, tokenExp, wasRevoked]

vars == <<clock, tokens, nextTokenId, cacheState, acceptedWrites>>

Init ==
    /\ clock = 0
    /\ tokens = {}
    /\ nextTokenId = 1
    /\ cacheState = [ns \in Namespaces |-> "Empty"]
    /\ acceptedWrites = {}

\* 1. Hub mints a lease-scoped capability token bound to Spoke `s` and trust tier `kind`.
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

\* 2. A Spoke presents token `tok` to write into `targetNs`.
\*    Cache server enforces: spoke binding, not revoked, not expired, and write namespace scope.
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

\* 3. Hub immediately revokes an issued token (e.g., on lease completion, cancel, or spoke revocation).
RevokeToken(tok) ==
    /\ tok \in tokens
    /\ ~tok.revoked
    /\ tokens' = (tokens \ {tok}) \cup {[tok EXCEPT !.revoked = TRUE]}
    /\ UNCHANGED <<clock, nextTokenId, cacheState, acceptedWrites>>

\* 4. Logical clock advances.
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

\* ============================================================================
\* SAFETY INVARIANTS
\* ============================================================================

TypeOK ==
    /\ clock \in 0..MaxClock
    /\ nextTokenId \in 1..(MaxTokens + 1)
    /\ cacheState \in [Namespaces -> CacheStates]

\* Core anti-poisoning theorem: protected branch cache can NEVER be written by an untrusted fork.
ProtectedBranchNeverPoisoned ==
    cacheState["protected_main"] # "Untrusted"

\* Policy derivation invariant: only trusted tokens receive write access to `protected_main`.
TokenWriteScopeIsolation ==
    \A tok \in tokens : (tok.kind # "trusted") => (tok.writeNs # "protected_main")

\* A token bound to Spoke A can never authorize a write from Spoke B.
NoCrossSpokeTokenForwarding ==
    \A w \in acceptedWrites : w.callerSpoke = w.tokenSpoke

\* Expired or revoked tokens can never authorize a cache write.
ExpiredOrRevokedTokenRejected ==
    \A w \in acceptedWrites : w.writeTime < w.tokenExp /\ ~w.wasRevoked

=============================================================================
