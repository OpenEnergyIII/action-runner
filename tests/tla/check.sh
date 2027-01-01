#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if ! command -v everystate >/dev/null 2>&1; then
    if [[ -x "${HOME}/.local/share/mise/shims/everystate" ]]; then
        export PATH="${HOME}/.local/share/mise/shims:${PATH}"
    else
        echo "ERROR: 'everystate' TLA+ model checker not found in PATH." >&2
        echo "Install everystate (https://github.com/drealecs/everystate) or ensure it is on PATH." >&2
        exit 1
    fi
fi

START_TS=$(date +%s)
PASS_COUNT=0
FAIL_COUNT=0

extract_stats() {
    local output="$1"
    local stats
    stats="$(printf '%s\n' "$output" | grep -E 'states generated, [0-9]+ distinct states found' | tail -n 1 || true)"
    if [[ -n "$stats" ]]; then
        printf '%s' "$stats"
    else
        printf 'no state summary'
    fi
}

run_ideal() {
    local name="$1"
    local spec="$2"
    local cfg="$3"
    local out rc=0

    out="$(everystate -deadlock -workers auto -config "$cfg" "$spec" 2>&1)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        echo "[FAIL] ideal/${name}: expected exit 0, got ${rc}" >&2
        printf '%s\n' "$out" >&2
        FAIL_COUNT=$((FAIL_COUNT + 1))
        return
    fi

    local stats
    stats="$(extract_stats "$out")"
    echo "[PASS] ideal/${name}: 0 violations (${stats})"
    PASS_COUNT=$((PASS_COUNT + 1))
}

run_mutant() {
    local name="$1"
    local spec="$2"
    local cfg="$3"
    local expected_inv="$4"
    local out rc=0

    out="$(everystate -deadlock -workers auto -config "$cfg" "$spec" 2>&1)" || rc=$?
    if [[ "$rc" -ne 12 ]]; then
        echo "[FAIL] mutant/${name}: expected safety violation exit 12, got ${rc}" >&2
        printf '%s\n' "$out" >&2
        FAIL_COUNT=$((FAIL_COUNT + 1))
        return
    fi

    if ! printf '%s\n' "$out" | grep -q "Error: Invariant ${expected_inv} is violated\."; then
        echo "[FAIL] mutant/${name}: exited 12 but did not violate expected invariant '${expected_inv}'" >&2
        printf '%s\n' "$out" >&2
        FAIL_COUNT=$((FAIL_COUNT + 1))
        return
    fi

    local stats
    stats="$(extract_stats "$out")"
    echo "[PASS] mutant/${name}: caught ${expected_inv} violation (${stats})"
    PASS_COUNT=$((PASS_COUNT + 1))
}

echo "=== Action-Runner (acr) TLA+ Formal Verification Suite ==="
echo "Checker: $(everystate --help | head -n 1)"
echo ""

echo "--- Ideal Models (MUST PASS: exit 0, 0 invariant violations) ---"
run_ideal "scheduler" \
    "${SCRIPT_DIR}/scheduler/AcrScheduler.tla" \
    "${SCRIPT_DIR}/scheduler/ideal.cfg"

run_ideal "cache" \
    "${SCRIPT_DIR}/cache/AcrCacheIsolation.tla" \
    "${SCRIPT_DIR}/cache/ideal.cfg"

run_ideal "crash_recovery" \
    "${SCRIPT_DIR}/crash_recovery/AcrCrashRecovery.tla" \
    "${SCRIPT_DIR}/crash_recovery/ideal.cfg"

run_ideal "pki_rotation" \
    "${SCRIPT_DIR}/pki_rotation/AcrPkiRotation.tla" \
    "${SCRIPT_DIR}/pki_rotation/ideal.cfg"

run_ideal "agent_policy" \
    "${SCRIPT_DIR}/agent_policy/AcrAgentPolicy.tla" \
    "${SCRIPT_DIR}/agent_policy/ideal.cfg"

echo ""
echo "--- Planted-Defect Mutants (MUST FAIL: exit 12 on exact target invariant) ---"
run_mutant "scheduler/skip-self-fence" \
    "${SCRIPT_DIR}/scheduler/AcrScheduler.tla" \
    "${SCRIPT_DIR}/scheduler/mutant-skip-self-fence.cfg" \
    "NoPhysicalSplitBrain"

run_mutant "scheduler/allow-3-darwin" \
    "${SCRIPT_DIR}/scheduler/AcrScheduler.tla" \
    "${SCRIPT_DIR}/scheduler/mutant-allow-3-darwin.cfg" \
    "AppleDarwinSlaLimit"

run_mutant "scheduler/fork-on-oci" \
    "${SCRIPT_DIR}/scheduler/AcrScheduler.tla" \
    "${SCRIPT_DIR}/scheduler/mutant-fork-on-oci.cfg" \
    "UntrustedForkHardwareIsolation"

run_mutant "cache/fork-writes-main" \
    "${SCRIPT_DIR}/cache/AcrCacheIsolation.tla" \
    "${SCRIPT_DIR}/cache/mutant-fork-writes-main.cfg" \
    "ProtectedBranchNeverPoisoned"

run_mutant "crash_recovery/dispatch-before-wal" \
    "${SCRIPT_DIR}/crash_recovery/AcrCrashRecovery.tla" \
    "${SCRIPT_DIR}/crash_recovery/mutant-dispatch-before-wal.cfg" \
    "WalBeforeDispatch"

run_mutant "pki_rotation/drop-old-key-early" \
    "${SCRIPT_DIR}/pki_rotation/AcrPkiRotation.tla" \
    "${SCRIPT_DIR}/pki_rotation/mutant-drop-old-key-early.cfg" \
    "ZeroDowntimeActiveTokensVerify"

run_mutant "agent_policy/raw-secret-in-env" \
    "${SCRIPT_DIR}/agent_policy/AcrAgentPolicy.tla" \
    "${SCRIPT_DIR}/agent_policy/mutant-raw-secret-in-env.cfg" \
    "SandboxNeverHoldsRawSecret"

run_mutant "agent_policy/wildcard-secret-host" \
    "${SCRIPT_DIR}/agent_policy/AcrAgentPolicy.tla" \
    "${SCRIPT_DIR}/agent_policy/mutant-wildcard-secret-host.cfg" \
    "NoSecretSentToUnauthorizedHost"

run_mutant "agent_policy/skip-revocation-check" \
    "${SCRIPT_DIR}/agent_policy/AcrAgentPolicy.tla" \
    "${SCRIPT_DIR}/agent_policy/mutant-skip-revocation-check.cfg" \
    "NoSecretLeakAfterLeaseRevocation"

run_mutant "agent_policy/allow-direct-egress" \
    "${SCRIPT_DIR}/agent_policy/AcrAgentPolicy.tla" \
    "${SCRIPT_DIR}/agent_policy/mutant-allow-direct-egress.cfg" \
    "DefaultDenyUnmatchedEgress"

END_TS=$(date +%s)
ELAPSED=$((END_TS - START_TS))

echo ""
echo "=== Summary: ${PASS_COUNT} passed, ${FAIL_COUNT} failed (${ELAPSED}s) ==="
if [[ "$FAIL_COUNT" -ne 0 ]]; then
    exit 1
fi
