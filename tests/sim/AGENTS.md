# Deterministic Whole-Story Simulator (`tests/sim/`)

Inspired by [`vercel-labs/fx/tests/sim`](https://github.com/vercel-labs/fx/tree/main/tests), this suite tests Action-Runner (`acr` `v0.2.0`) through **multi-actor whole-story fault simulations** implemented in `packages/acr_sim`.

## Philosophy

Unit tests verify isolated functions; formal TLA+ models (`tests/tla/`) verify abstract protocol transitions; shrinking fuzzers (`tests/fuzz/`) hammer parser and security boundaries. The **whole-story simulator** bridges those layers by driving the real Blood production packages (`acr_core`, `acr_policy`, `acr_sandbox`, `acr_crypto`, `acr_store`, `acr_config`, `acr_forge`) together across realistic cluster and prompt-injection incidents from `t = 0s` to terminal recovery:

1. **Ground-Truth Physical World vs. Logical Hub State:** Every simulation models physical running VMs/sandboxes on each Spoke independently from the Hub's `ClusterState`. Network partitions, delayed zombie reports, and sudden Hub `SIGKILL` crashes must never allow two physical VMs for the same job (`NoPhysicalSplitBrain`) or an untracked physical VM.
2. **Invariant Checking at Every Single Step:** `ClusterState.check_invariants().is_empty()`, physical-world cross-actor invariants (`NoPhysicalSplitBrain`, `PhysicalAppleSlaLimit`, `PhysicalForkHardwareIsolation`, `NoStaleGenerationVm`), and policy/secret-mediation invariants (`NoSecretSentToUnauthorizedHost`, `NoSecretLeakAfterLeaseRevocation`) are asserted after **every** state transition and clock tick.
3. **Zero Wall-Clock Flakiness:** Multi-minute failure horizons (15s disconnect, 30s Spoke self-fence, 45s Hub force-reclaim, 120s Cloudflare Tunnel idle survival) execute in milliseconds using explicit logical clocks, in-memory SQLite WAL recovery (`sql.sqlite.Memory`), and deterministic fiber scheduling (`std.tasks.Tasks.Deterministic` + `std.tasks.SimClock`).

## Story Catalog (8 Stories)

| Story Spec | Blood Test (`packages/acr_sim/sim_tests.blood`) | Core Fault / Guarantee Exercised |
| :--- | :--- | :--- |
| [`stories/01-partition-self-fence.md`](./stories/01-partition-self-fence.md) | `story 01: partition self-fence, force-reclaim, gen=2 reschedule, stale gen=1 rejected` | `15s` disconnect -> `30s` Spoke self-fence kills physical VM -> `45s` Hub force-reclaim -> `gen=2` re-lease -> stale `gen=1` report rejected |
| [`stories/02-hub-sigkill-wal-recovery.md`](./stories/02-hub-sigkill-wal-recovery.md) | `story 02: hub sqlite wal commit, sigkill restart recovery, and spoke teardown reconciliation` | Durable SQLite checkpoint -> sudden Hub `SIGKILL` -> `acr_store.load_recovery_state()` marks Spokes offline & leases `Reclaiming` -> teardown & zero split-brain |
| [`stories/03-apple-sla-and-linux-overflow.md`](./stories/03-apple-sla-and-linux-overflow.md) | `story 03: apple silicon 2-vm darwin sla cap with surplus linux arm64 overflow` | Apple Silicon Mac mini saturates `APPLE_MAX_DARWIN_VMS = 2` -> 3rd Darwin job stays queued -> Linux ARM64 job overflows onto remaining CPU/RAM |
| [`stories/04-untrusted-fork-containment.md`](./stories/04-untrusted-fork-containment.md) | `story 04: untrusted fork pr containment on kvm microvm and cache poisoning denial` | External fork PR refuses `systemd_nspawn` -> waits for `firecracker` KVM Spoke (`strict_vm_isolation=true`) -> `acr_crypto.verify_cache_access` blocks `protected/.../main` write |
| [`stories/05-cloudflare-heartbeat-survival.md`](./stories/05-cloudflare-heartbeat-survival.md) | `story 05: cloudflare one 120s deterministic heartbeat survival and key rotation overlap` | `cloudflare_one` 5s heartbeat over 120s virtual clock (`Tasks.Deterministic` + `SimClock`) beats 100s tunnel idle cutoff + zero-downtime `KeyRing` rotation |
| [`stories/06-agent-exfil-storm.md`](./stories/06-agent-exfil-storm.md) | `sim: prompt-injected AI agent exfiltration storm blocked across all channels and redacted` | 7-vector prompt-injection attack (attacker domain, cross-secret body leak, query leak, path traversal, wrong header, cloud metadata & Tailscale SSRF) + upstream echo redaction + secret-free audit log |
| [`stories/07-partition-policy-revocation.md`](./stories/07-partition-policy-revocation.md) | `sim: spoke partition 30s self-fence and 45s reclaim revoke agent policy session and block gen-1 zombie replay` | Partition -> `30s` self-fence revokes `gen=1` `LeasePolicySession` (`DeniedRevokedLease`) -> `45s` force-reclaim -> `gen=2` on healthy Spoke blocks `gen=1` placeholder replay (`DeniedCrossLease`) |
| [`stories/08-openshell-fork-crash-sweep.md`](./stories/08-openshell-fork-crash-sweep.md) | `sim: OpenShell driver policy compilation, untrusted fork isolation, crash ledger and orphan sweep` | Fork PR skips non-VM Spoke -> wins `openshell` Spoke -> strict `openshell.io/v1alpha1` YAML + `proxy_only` nftables + raw-secret env refusal + SQLite crash-ledger orphan sweep |

## Running the Simulator

Run all 8 stories via the suite entrypoint:

```sh
bash tests/sim/run.sh
```

Run a single story or replay a specific deterministic seed directly with `blood test`:

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood test packages/acr_sim -k "story 01"
blood test packages/acr_sim --seed 42
```

## Authoring New Stories

1. Write a concise specification under `tests/sim/stories/NN-<slug>.md` stating the actors, timeline milestones, injected faults, and step invariants.
2. Add the corresponding test in `packages/acr_sim/sim_tests.blood`, calling the step-invariant checker after **every** actor action and clock advance.
3. Keep all fixtures, hostnames, and identifiers 100% generic (`example.com`, `acme/...`, synthetic keys) and offline.
