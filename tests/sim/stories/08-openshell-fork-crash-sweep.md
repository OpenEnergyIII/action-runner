# Story 08 — OpenShell Driver Policy Compilation, Fork Isolation & Crash-Ledger Orphan Sweep

## Scenario

An untrusted fork PR job (`job-os-fork`) arrives in a mixed cluster with one non-VM `systemd_nspawn` Spoke and one `openshell` Spoke (`supports_strict_vm = true`). The `openshell` Spoke compiles strict `SandboxPolicy` YAML, validates placeholder-only CLI args, records its lease in the SQLite crash ledger, crashes abruptly, and cleans up via ledger sweep.

## Actors

- **Hub & Spokes:** `SimWorld` with `spoke-oci-only` (`supports_strict_vm = false`) and `spoke-openshell-01` (`openshell`, `supports_strict_vm = true`).
- **Driver & Ledger:** `acr_sandbox.OpenShellDriver`, `acr_sandbox.render_nftables_egress_fence` (`proxy_only = true`), and in-memory SQLite `acr_store` crash ledger.

## Deterministic Sequence

1. **Fork isolation routing:** `job-os-fork` (`is_untrusted_fork = true`) skips `spoke-oci-only` and assigns to `spoke-openshell-01` (`strict_vm_isolation = true`).
2. **Proxy-only egress fence:** `render_nftables_egress_fence` allows `169.254.1.1:18080` and appends default-drop `iifname "acrci0" drop`.
3. **Policy compilation & secret guard:** `render_openshell_policy_with_agent_policy` emits `directNic: false`, `defaultAction: deny`, `rawSecretsInSandbox: false`, and `acr_ph_` placeholder. `OpenShellDriver.build_create_args` hard-refuses a raw secret (`sk-raw-secret-must-fail`) and accepts the minted `acr_ph_` placeholder.
4. **Crash & orphan sweep:** Lease is recorded in SQLite crash ledger (`ledger_record_boot`), Spoke disconnects/crashes, recovery inspects ledger entry `acr-job-os-fork-g1`, destroys physical sandbox, clears ledger, marks Spoke fenced, and force-reclaims lease.

## Invariants Verified

- `UntrustedForkHardwareIsolation`, `SandboxNeverHoldsRawSecret`, `LedgerBeforeBoot`, and `ClusterState.check_invariants().is_empty()`.
