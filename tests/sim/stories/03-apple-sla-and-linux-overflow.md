# Story 03 — Apple Silicon 2-VM Darwin SLA Cap & Surplus Linux ARM64 Overflow

## Scenario

An Apple Silicon Mac mini Spoke (`mac-mini-m4-01`) with 12 vCPU and 32 GiB RAM receives three macOS (`Darwin` / `Aarch64`) jobs followed by a Linux ARM64 (`Linux` / `Aarch64`) job. Per Apple's macOS Virtualization Framework SLA (`APPLE_MAX_DARWIN_VMS = 2`), at most 2 macOS guests may run concurrently on a single Apple Silicon host—even when free CPU and RAM remain—while surplus host capacity remains eligible for Linux ARM64 microVMs (`VZLinuxBootLoader`).

## Actors & Workload

- **Spoke:** `mac-mini-m4-01` (`OsFamily.Darwin`, `CpuArch.Aarch64`, driver `darwin_vz`, `supports_strict_vm = true`, `12000` mCPU, `32768` MB RAM, `200000` MB disk, advertised `max_darwin_vms = 5` clamped on registration to `2`).
- **Jobs (decoded via `acr_forge.parse_scaleset_messages` + `map_event_to_job`):**
  1. `darwin-ios-01` (`macos`, `arm64`, `size:medium` -> 4c / 8 GiB)
  2. `darwin-ios-02` (`macos`, `arm64`, `size:medium` -> 4c / 8 GiB)
  3. `darwin-ios-03` (`macos`, `arm64`, `size:small` -> 2c / 2 GiB)
  4. `linux-arm64-overflow-01` (`linux`, `arm64`, `size:small` -> 2c / 2 GiB)

## Deterministic Timeline

1. **Clamped registration:** `mac-mini-m4-01` registers with `max_darwin_vms = 5`; `ClusterState.register_or_update_spoke` clamps `max_darwin_vms` to `APPLE_MAX_DARWIN_VMS` (`2`).
2. **Saturate 2 Darwin VMs:**
   - `assign_one()` #1 schedules `darwin-ios-01` (`guest_os = .Darwin`, `gen = 1`); physical Darwin VM #1 boots.
   - `assign_one()` #2 schedules `darwin-ios-02` (`guest_os = .Darwin`, `gen = 2`); physical Darwin VM #2 boots.
   - `active_darwin_leases("mac-mini-m4-01") == 2`, with `4000` mCPU and `16384` MB RAM still free.
3. **3rd Darwin job queued; Linux ARM64 overflows without head-of-line blocking:**
   - `assign_one()` #3 evaluates `darwin-ios-03` (fits in remaining CPU/RAM, but blocked by `APPLE_MAX_DARWIN_VMS == 2`), keeps `darwin-ios-03` in `Queued`, and immediately schedules `linux-arm64-overflow-01` (`guest_os = .Linux`, `gen = 3`) onto `mac-mini-m4-01`!
   - Physical Linux ARM64 VM boots alongside the 2 Darwin VMs (3 total physical VMs: **2 Darwin + 1 Linux ARM64**).
   - `assign_one()` #4 returns `[]` while both Darwin slots remain occupied.
4. **Darwin slot release unblocks `darwin-ios-03`:**
   - `darwin-ios-01` completes (`gen = 1` -> `Done`), freeing 1 Darwin slot (`active_darwin_leases == 1`).
   - Next `assign_one()` schedules `darwin-ios-03` (`guest_os = .Darwin`, `gen = 4`), restoring 2 active Darwin VMs alongside the running Linux ARM64 VM.
5. **Drain to idle:** All remaining jobs finish cleanly and `free == total` is restored.

## Step Invariants Verified

- `ClusterState.check_invariants().is_empty()` at every step.
- Logical `active_darwin_leases` and physical Darwin VM count on `mac-mini-m4-01` **never exceed `2`** (`APPLE_MAX_DARWIN_VMS`).
- Non-blocking queue scan allows Linux ARM64 overflow without starving behind queued Darwin jobs.
