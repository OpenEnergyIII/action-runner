# Story 04 — Untrusted Fork Containment & Cache-Poisoning Denial

## Scenario

An external pull request from an untrusted fork arrives while the cluster's only online Linux runner uses a shared-kernel OS container (`systemd_nspawn`, `supports_strict_vm = false`). The fork job must refuse shared-kernel execution, wait until a hardware-virtualized KVM `firecracker` Spoke joins, execute with `strict_vm_isolation = true` under an isolated fork cache namespace, and have any attempt to write into `protected/<repo>/main` cryptographically rejected.

## Actors & Security Boundaries

- **Spoke #1 (Shared-kernel container):** `spoke-nspawn-01` (`driver_id = "systemd_nspawn"`, `supports_strict_vm = false`).
- **Spoke #2 (Hardware microVM):** `spoke-fc-kvm-01` (`driver_id = "firecracker"`, `supports_strict_vm = true`), enrolled with Ed25519 key `spoke_fc_sk`.
- **Cache Proxy Verifier:** `acr_crypto.verify_lease_token`, `acr_crypto.verify_cache_access`, and `acr_crypto.verify_cache_request` (`DOMAIN_CACHE_V1`).

## Deterministic Timeline

1. **Container-only cluster:** `spoke-nspawn-01` registers online with `16384` MB free RAM.
2. **External fork PR arrives:** `acr_forge.parse_scaleset_messages` decodes a cross-repository `pull_request` (`OpenEnergyIII/action-runner` <- `external-contributor/action-runner`, `refs/pull/42/merge`, `isForkPullRequest: true`) into `job-fork-pr-42` (`is_untrusted_fork = true`, `base_branch = "main"`, `head_scope = "pr-42"`).
3. **Refusal on non-VM Spoke:** `assign_one()` returns `[]`; `job-fork-pr-42` stays `Queued`. A trusted main-branch job (`job-trusted-main`) enqueued right after **is** scheduled onto `spoke-nspawn-01`, runs, and writes to `protected/OpenEnergyIII/action-runner/main` cleanly while `job-fork-pr-42` remains held.
4. **KVM Firecracker Spoke joins:** `spoke-fc-kvm-01` attests and registers (`supports_strict_vm = true`). `assign_one()` immediately schedules `job-fork-pr-42` onto `spoke-fc-kvm-01` with:
   - `strict_vm_isolation == true`
   - `cache_policy.read_namespaces == ["isolated/OpenEnergyIII/action-runner/fork/pr-42", "protected/OpenEnergyIII/action-runner/main"]`
   - `cache_policy.write_namespace == "isolated/OpenEnergyIII/action-runner/fork/pr-42"`
5. **Cryptographic token & cache access enforcement:**
   - Hub mints `SignedLeaseToken` via `LeaseTokenClaimsV1.from_lease`; `spoke-fc-kvm-01` verifies it and boots a strict hardware microVM.
   - Read from `protected/OpenEnergyIII/action-runner/main` -> **ALLOWED** (`verify_cache_access == true`, `verify_cache_request` `Ok`).
   - Write to `isolated/OpenEnergyIII/action-runner/fork/pr-42` -> **ALLOWED** (`verify_cache_access == true`, `verify_cache_request` `Ok`).
   - Poisoning attempt: write to `protected/OpenEnergyIII/action-runner/main` -> **DENIED** (`verify_cache_access == false`, `verify_cache_request == .Err(.InvalidSignature)`).
   - Cross-PR write to `isolated/OpenEnergyIII/action-runner/fork/pr-99` -> **DENIED**.
6. **Ephemeral teardown:** MicroVM is destroyed and `complete_job` marks `job-fork-pr-42` `Done`.

## Step Invariants Verified

- `ClusterState.check_invariants().is_empty()` (`UntrustedForkHardwareIsolation`) at every step.
- Physical VM tracker asserts no fork job ever boots on a Spoke with `!supports_strict_vm`.
- `ProtectedBranchNeverPoisoned`: `acr_crypto` rejects both raw policy checks and validly signed `DOMAIN_CACHE_V1` write requests targeting `protected/.../main`.
