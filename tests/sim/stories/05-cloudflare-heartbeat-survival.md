# Story 05 — Cloudflare One 120s Heartbeat Survival & Mid-Flight Key Rotation

## Scenario

A remote Spoke connects outbound to the Hub through a Cloudflare One tunnel (`network.preset = "cloudflare_one"`, where idle connections are dropped by the edge proxy after `100s` of silence). Over `120s` of simulated wall clock driven by `std.tasks.Tasks.Deterministic` and `std.tasks.SimClock`, the Spoke's `5s` heartbeat races against the `100s` proxy idle cutoff with zero false disconnects, while the Hub performs a zero-downtime overlapping Ed25519 key rotation mid-flight.

## Actors & Configuration

- **Config (`acr_config.parse_toml`):**
  - Validated `network.preset = "cloudflare_one"` with `heartbeat_interval_secs = 5` (`< 45s` safety ceiling), `hub_disconnect_timeout_secs = 15`, `spoke_self_fence_timeout_secs = 30`, `hub_force_reclaim_timeout_secs = 45`.
  - Misconfigured `cloudflare_one` TOML with `heartbeat_interval_secs = 60` is verified to fail `acr_config.parse_toml`.
- **Deterministic Runtime:** `provide { std.tasks.Tasks.Deterministic, std.tasks.SimClock, crypto.Unaudited }` executing `24` ticks x `5s` = `120s` virtual duration (`race` + `with_timeout` between `5s` Spoke heartbeat sleep and `100s` Cloudflare idle cutoff).
- **PKI Rotation:** `KeyRing` rotating from `hub_key_1` (`key_id = 1`) -> `hub_key_2` (`key_id = 2`) at `t = 60s`, then retiring `key_id = 1` at `t = 100s` after `job-cf-long-1` completes.

## Deterministic Timeline

1. **`t = 0s` (`wall = 1000s`):** `spoke-cf-tunnel-01` enrolls under `hub_key_1` (`key_id = 1`).
2. **`t = 10s` (`wall = 1010s`):** `job-cf-long-1` is leased (`generation = 1`), signed with `hub_key_1`, verified by `spoke-cf-tunnel-01`, and enters `Active`.
3. **`t = 5s .. 120s` (24 deterministic 5s ticks):**
   - Each tick races the Spoke's `5s` outbound HTTP keepalive (`std.tasks.sleep(std.time.seconds(5))`) against the `100s` Cloudflare idle timeout (`std.tasks.sleep(std.time.seconds(100))`).
   - Every heartbeat wins cleanly, resetting proxy idle time (`max_idle_s == 5 < 100`) and Hub silence (`max_hub_silence_s == 5 < 15`) with **zero disconnects** across the entire `120s` span (crossing the `100s` mark seamlessly).
4. **`t = 60s` (`wall = 1060s`, mid-flight key rotation):**
   - Hub rotates `KeyRing` to `hub_key_2` (`key_id = 2`) via `ring.rotate_to(...)` while `job-cf-long-1` (`key_id = 1`) is still `Running`.
   - `job-cf-overlap-2` is leased (`generation = 2`) and signed with `hub_key_2` (`key_id = 2`).
   - **Both** `tok_1` (`key_id = 1`) and `tok_2` (`key_id = 2`) verify simultaneously during the overlap window.
5. **`t = 95s` (`wall = 1095s`):** `job-cf-long-1` completes cleanly (`Done`).
6. **`t = 100s` (`wall = 1100s`, old key retirement across the 100s tunnel horizon):**
   - Hub retires `key_id = 1` (`ring.retire_key(1) == true`); `tok_1` immediately fails with `.UnknownKeyId` while `tok_2` (`key_id = 2`) continues verifying without interruption.
7. **`t = 120s` (`wall = 1120s`):** `job-cf-overlap-2` completes cleanly (`Done`) with `0` false disconnects across `24/24` ticks.

## Step Invariants Verified

- `ClusterState.check_invariants().is_empty()` at all 24 heartbeat ticks and every job/key transition.
- `ZeroFalseDisconnects`: `spoke.online == true` throughout all `120s` of simulated wall clock.
- `ZeroDowntimeOverlap` & `RetiredKeyRejected`: in-flight `key_id = 1` lease survives rotation to `key_id = 2`, and `key_id = 1` is rejected immediately once retired.
