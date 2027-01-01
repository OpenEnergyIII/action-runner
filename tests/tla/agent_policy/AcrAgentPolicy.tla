-------------------------- MODULE AcrAgentPolicy --------------------------
EXTENDS Naturals, FiniteSets

CONSTANTS
    MaxGen,
    MaxEgress,
    AllowRawSecretInEnv,
    AllowWildcardSecretHost,
    SkipRevocationCheck,
    AllowDirectGuestEgress

Jobs == {"j1", "j2"}
Gens == 1..MaxGen
SecretVars == {"ANTHROPIC_API_KEY", "GITHUB_TOKEN"}
Hosts == {"api.anthropic.com", "api.github.com", "EvilHost"}
Paths == {"/v1/messages", "/repos/org/repo/pulls", "/../etc/passwd"}
Channels == {"x-api-key", "Authorization", "query_body"}
LogChannels == Channels \cup {"direct"}
LeaseStates == {"Unallocated", "Active", "Revoked"}
RevokeReasons == {"complete", "cancel", "self_fence"}

NoneToken == [kind |-> "none", job |-> "none", gen |-> 0, var |-> "none"]
PhTokens == [kind : {"ph"}, job : Jobs, gen : Gens, var : SecretVars]
RawTokens == [kind : {"raw"}, job : Jobs, gen : Gens, var : SecretVars]
Tokens == {NoneToken} \cup PhTokens \cup RawTokens

SecretHostFor(v) ==
    IF v = "ANTHROPIC_API_KEY" THEN "api.anthropic.com" ELSE "api.github.com"

SecretPathFor(v) ==
    IF v = "ANTHROPIC_API_KEY" THEN "/v1/messages" ELSE "/repos/org/repo/pulls"

SecretHeaderFor(v) ==
    IF v = "ANTHROPIC_API_KEY" THEN "x-api-key" ELSE "Authorization"

EgressRuleAllows(host, path) ==
    \/ (host = "api.anthropic.com" /\ path = "/v1/messages")
    \/ (host = "api.github.com" /\ path = "/repos/org/repo/pulls")

SecretPolicyAllows(v, host, path, channel) ==
    /\ host = SecretHostFor(v)
    /\ path = SecretPathFor(v)
    /\ channel = SecretHeaderFor(v)

PhTokensFor(j, g) ==
    {[kind |-> "ph", job |-> j, gen |-> g, var |-> v] : v \in SecretVars}

RawTokensFor(j, g) ==
    {[kind |-> "raw", job |-> j, gen |-> g, var |-> v] : v \in SecretVars}

VARIABLES
    jobGen,
    leaseState,
    hostSecrets,
    sandboxEnv,
    knownPlaceholders,
    egressLog

vars == <<jobGen, leaseState, hostSecrets, sandboxEnv, knownPlaceholders, egressLog>>

Init ==
    /\ jobGen = [j \in Jobs |-> 0]
    /\ leaseState = [j \in Jobs |-> [g \in Gens |-> "Unallocated"]]
    /\ hostSecrets = {}
    /\ sandboxEnv = [j \in Jobs |-> {}]
    /\ knownPlaceholders = {}
    /\ egressLog = {}

MintLease(j) ==
    /\ jobGen[j] < MaxGen
    /\ IF jobGen[j] = 0 THEN TRUE ELSE leaseState[j][jobGen[j]] = "Revoked"
    /\ LET g == jobGen[j] + 1 IN
       /\ jobGen' = [jobGen EXCEPT ![j] = g]
       /\ leaseState' = [leaseState EXCEPT ![j][g] = "Active"]
       /\ hostSecrets' = hostSecrets \cup {[job |-> j, gen |-> g, var |-> v] : v \in SecretVars}
       /\ sandboxEnv' = [sandboxEnv EXCEPT ![j] =
                            IF AllowRawSecretInEnv THEN RawTokensFor(j, g) ELSE PhTokensFor(j, g)]
       /\ knownPlaceholders' = knownPlaceholders \cup PhTokensFor(j, g)
    /\ UNCHANGED egressLog

RevokeLease(j, reason) ==
    /\ reason \in RevokeReasons
    /\ jobGen[j] > 0
    /\ leaseState[j][jobGen[j]] = "Active"
    /\ leaseState' = [leaseState EXCEPT ![j][jobGen[j]] = "Revoked"]
    /\ UNCHANGED <<jobGen, hostSecrets, sandboxEnv, knownPlaceholders, egressLog>>

ProxyRequest(callerJob, callerGen, host, path, channel, reqToken) ==
    /\ Cardinality(egressLog) < MaxEgress
    /\ leaseState[callerJob][callerGen] \in {"Active", "Revoked"}
    /\ reqToken \in ({NoneToken} \cup knownPlaceholders \cup sandboxEnv[callerJob])
    /\ IF reqToken.kind = "ph"
       THEN LET sameLease == (reqToken.job = callerJob /\ reqToken.gen = callerGen)
                inHostTable == ([job |-> reqToken.job, gen |-> reqToken.gen, var |-> reqToken.var] \in hostSecrets)
                bothActive == (leaseState[callerJob][callerGen] = "Active" /\ leaseState[reqToken.job][reqToken.gen] = "Active")
                leaseOk == IF SkipRevocationCheck THEN TRUE ELSE bothActive
                secretAuthOk == IF AllowWildcardSecretHost
                                THEN channel = SecretHeaderFor(reqToken.var)
                                ELSE SecretPolicyAllows(reqToken.var, host, path, channel)
            IN IF sameLease /\ inHostTable /\ leaseOk /\ EgressRuleAllows(host, path) /\ secretAuthOk
               THEN egressLog' = egressLog \cup {[
                        callerJob |-> callerJob,
                        callerGen |-> callerGen,
                        host |-> host,
                        path |-> path,
                        channel |-> channel,
                        payload |-> [kind |-> "raw", job |-> reqToken.job, gen |-> reqToken.gen, var |-> reqToken.var],
                        viaProxy |-> TRUE,
                        secretLeaseActive |-> bothActive
                    ]}
               ELSE UNCHANGED egressLog
       ELSE /\ channel = "query_body"
            /\ LET leaseOk == IF SkipRevocationCheck THEN TRUE ELSE (leaseState[callerJob][callerGen] = "Active")
               IN IF leaseOk /\ EgressRuleAllows(host, path)
                  THEN egressLog' = egressLog \cup {[
                           callerJob |-> callerJob,
                           callerGen |-> callerGen,
                           host |-> host,
                           path |-> path,
                           channel |-> channel,
                           payload |-> reqToken,
                           viaProxy |-> TRUE,
                           secretLeaseActive |-> (leaseState[callerJob][callerGen] = "Active")
                       ]}
                  ELSE UNCHANGED egressLog
    /\ UNCHANGED <<jobGen, leaseState, hostSecrets, sandboxEnv, knownPlaceholders>>

DirectGuestEgress(callerJob, callerGen, host, path, reqToken) ==
    /\ Cardinality(egressLog) < MaxEgress
    /\ leaseState[callerJob][callerGen] \in {"Active", "Revoked"}
    /\ reqToken \in ({NoneToken} \cup sandboxEnv[callerJob])
    /\ IF AllowDirectGuestEgress
       THEN egressLog' = egressLog \cup {[
                callerJob |-> callerJob,
                callerGen |-> callerGen,
                host |-> host,
                path |-> path,
                channel |-> "direct",
                payload |-> reqToken,
                viaProxy |-> FALSE,
                secretLeaseActive |-> (leaseState[callerJob][callerGen] = "Active")
            ]}
       ELSE UNCHANGED egressLog
    /\ UNCHANGED <<jobGen, leaseState, hostSecrets, sandboxEnv, knownPlaceholders>>

Next ==
    \/ \E j \in Jobs : MintLease(j)
    \/ \E j \in Jobs, r \in RevokeReasons : RevokeLease(j, r)
    \/ \E j \in Jobs :
        \E g \in Gens, h \in Hosts, p \in Paths, c \in Channels,
           tok \in ({NoneToken} \cup knownPlaceholders \cup sandboxEnv[j]) :
           ProxyRequest(j, g, h, p, c, tok)
    \/ \E j \in Jobs :
        \E g \in Gens, h \in Hosts, p \in Paths,
           tok \in ({NoneToken} \cup sandboxEnv[j]) :
           DirectGuestEgress(j, g, h, p, tok)

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ jobGen \in [Jobs -> 0..MaxGen]
    /\ \A j \in Jobs : \A g \in Gens : leaseState[j][g] \in LeaseStates
    /\ \A s \in hostSecrets : s.job \in Jobs /\ s.gen \in Gens /\ s.var \in SecretVars
    /\ \A j \in Jobs : \A t \in sandboxEnv[j] : t \in Tokens
    /\ \A t \in knownPlaceholders : t \in PhTokens
    /\ \A e \in egressLog :
        /\ e.callerJob \in Jobs
        /\ e.callerGen \in Gens
        /\ e.host \in Hosts
        /\ e.path \in Paths
        /\ e.channel \in LogChannels
        /\ e.payload \in Tokens
        /\ e.viaProxy \in BOOLEAN
        /\ e.secretLeaseActive \in BOOLEAN

\* P1-P6: zero-secret sandbox, authorized secret target, revocation, lease binding, default-deny egress.
SandboxNeverHoldsRawSecret ==
    \A j \in Jobs : \A t \in sandboxEnv[j] : t.kind # "raw"

NoSecretSentToUnauthorizedHost ==
    \A e \in egressLog :
        e.payload.kind = "raw" =>
            /\ e.viaProxy = TRUE
            /\ e.host = SecretHostFor(e.payload.var)
            /\ e.path = SecretPathFor(e.payload.var)
            /\ e.channel = SecretHeaderFor(e.payload.var)

NoSecretLeakAfterLeaseRevocation ==
    \A e \in egressLog :
        e.payload.kind = "raw" => e.secretLeaseActive = TRUE

NoCrossLeaseSecretSubstitution ==
    \A e \in egressLog :
        e.payload.kind = "raw" =>
            (e.payload.job = e.callerJob /\ e.payload.gen = e.callerGen)

DefaultDenyUnmatchedEgress ==
    \A e \in egressLog :
        /\ e.viaProxy = TRUE
        /\ EgressRuleAllows(e.host, e.path)

=============================================================================
