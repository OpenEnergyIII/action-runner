# Action-Runner (`acr`) — Empirical Deep Research, Zero-Friction Onboarding & Multi-Organization Architecture

> **Document ID:** `ACR-RES-002`  
> **Date:** `2026-12-13`  
> **Status:** `Deep Research & Architecture Re-Alignment (Pre-Decision Freeze)`  
> **Scope:** Synthesizes (1) existing `acr` formal specifications (`docs/spec/01`–`09`), (2) the enterprise commercialization & domestic data-sovereignty strategy, and (3) anonymized production telemetry from a real 16-repository, 4-host legacy Jenkins-to-GARM+Incus migration (`Reference Org-0`).  
> **Confidentiality Note:** All empirical telemetry, workload timings, resource metrics, and failure modes in this document are drawn from a real production engineering migration and are **strictly anonymized** (`Org-0`, generic service archetypes, documentation IP ranges).

---

## Executive Summary

A live production migration at **Reference Organization `Org-0`** (16 active repositories, 30 workflows, 9 production release pipelines, 4 heterogeneous hosts totaling 48 CPU threads / 84.5 GiB RAM) from legacy **Jenkins `2.580.3`** to **GARM `v0.2.2` + Incus `7.7`** empirically proved the value of ephemeral self-hosted GitHub Actions infrastructure:

- **`2.4x – 6.3x`** faster flagship PR wall-clock CI (`web-monorepo`: `217s -> 55s`; `api-monorepo`: `277s -> 61s–117s`; `mobile-monorepo`: `1,073s -> 170s–238s`).
- **`-94.1%`** controller RAM footprint (`1,260 MiB` JVM with 138 plugins -> `74 MiB` static binary with 0 plugins).
- **`-71.6%`** core CI/CD codebase size (`35,926` LOC -> `10,198` LOC) and **`~99%`** AI-agent CI triage token reduction (`34k–52k` tokens -> `~300` tokens).
- **`$0`** GitHub Actions compute minutes and **`~0 MB`** GitHub cloud storage reliance — proving that a **"Split-Plane Sovereign CI/CD"** model (GitHub orchestrates jobs; 100% of compute, build caches, base images, secrets, and QA artifacts stay on domestic infrastructure) works in production today.

**However, this migration exposed two decisive product and engineering truths that reshape `action-runner` (`acr`):**

1. **The "Setup & Stabilization Tax" Is the #1 Adoption Killer:** Going from "GARM installed" to "fast, secure, stable GitHub Actions across 16 repositories" was **not** a 1-hour setup. It required **5 intensive days across 4 architectural iterations**, a **custom Go multi-host fleet multiplexer binary**, complex **VPN ACL / HAProxy / `socat` / `nftables` debugging**, **4 manually stitched caching subsystems** (`bazel-remote`, an `nginx` WebDAV diode for `sccache`, `:ro` host seed directories, and an internal RO container registry mirror), **15+ manual GitHub App UI clicks + SCP steps**, and **still suffered a live zombie-slot deadlock** (`7` of `12` Scale Set slots stuck in `pending_delete` due to blank `Provider ID` / missing pool metadata).
2. **Multi-Organization Integration Must Be First-Class, Not Repetitive Click-Ops:** Both internal platform groups (multi-brand / multi-product holdings) and B2B consulting / VC-portfolio clients routinely operate **multiple GitHub Organizations**. Onboarding Org #2 through Org #20 cannot require repeating 15 manual GitHub UI steps, copying `.pem` files over SSH, duplicating provider TOMLs, and risking cross-organization cache or compute leakage.

### Redefined Product Wedge for `acr`

> **"10-Minute Sovereign, Multi-Org CI/CD Fabric"** — combining the **1-click GitHub App onboarding UX** of managed runners (Blacksmith / Namespace) with **100% domestic/on-prem data sovereignty**, **native Linux + macOS Apple Silicon virtualization**, a **unified 5-protocol zero-config cache & registry plane**, **Post-Quantum Zero-Trust transport**, and **TLA+ mathematically verified scheduling** that eliminates GARM's zombie-slot and OOM-placement failure classes by construction.

---

## 1. Empirical Production Analysis: Reference Migration (`Org-0`, Anonymized)

### 1.1. Headline Empirical Comparison: Legacy Jenkins vs. Stabilized GARM + Incus

All figures below reflect verified production measurements across `Org-0`'s 16 active repositories and 4-node bare-metal/datacenter fleet (1 Datacenter Control VM + 3 Gigabit LAN compute nodes at `0.43ms–0.73ms` RTT):

| Engineering Dimension | Legacy Jenkins (`Baseline`) | Stabilized GARM + Incus (`Live Production`) | Measured Net Impact |
| :--- | :--- | :--- | :--- |
| **Active CI & Release Coverage** | `14` repos (`Jenkinsfile`), `0` local execution | `16 / 16` active repos green on `main` + `9 / 9` release pipelines | `+2` repos onboarded; `100%` Groovy retired |
| **PR Queue Pickup Latency** | `5s – 30s` (`6s` quiet period; `13.4%` time queued, peak `16`) | `3s – 4s` steady-state across `14` slots (`4` pre-warmed idle) | `3x – 10x` faster pickup (after fixing v1 `55s–1,385s` queue!) |
| **Base Container Init Time** | `1s – 3s` (persistent host `dockerd`) | `1s – 3s` p95 (Btrfs CoW Golden Image + kernel `overlayfs`) | Parity with 100% per-job isolation (down from `103s–348s` v1) |
| **Flagship PR Wall-Clock** | Web `217s`, API `277s`, Mobile `1,003s–1,073s` | Web `55s`, API `61s–89s` (TS) / `117s` (Rust+DB), Mobile `170s–238s` | **`2.4x – 6.3x` faster** than Jenkins (`7x–25x` vs naive GARM) |
| **Controller Memory & Stability** | `1,260 MiB` JVM (`1,307 MiB` max, `119` threads, `138` plugins, `7` restarts/30d) | `74.0 MiB` RSS (`5.6 MiB` DB state, `0` plugins, `0` restarts) | **`-94.1%` (`17x` smaller)** controller RAM |
| **Fleet Compute Utilization** | `28` threads active (`20t` node untapped) | `48` threads / `84.5 GiB` RAM (`14` slots) with projected-RAM guard | **`+71%` compute unlocked** (`100%` fleet active) |
| **Idle Warm Fleet Overhead** | `~2,000 MiB` (`1,260 MiB` ctrl + `516 MiB` agents) | `~2.29 GiB` for `4` pre-warmed ephemeral runners (`~575 MiB` each, `2.7%` fleet RAM) | Shared-kernel containers avoid static `6–8 GiB` VM RAM pinning |
| **Disk Reclaimed & Drift** | `26 GB` stale workspaces (`91.6%` disk saturation) | `18.43 GiB` Docker GC reclaimed + `25.8 GiB` legacy data pending purge; `0` drift | `~44.2 GiB` reclaimable; `0` ongoing workspace drift |
| **Core CI Codebase (LOC)** | `35,926` LOC (`31,408` shared lib + `3,723` pipelines + `795` glue) | `10,198` LOC (`8,087` shared CI kit + `2,111` across `30` workflows) | **`-25,728` LOC (`-71.6%` total; `-50.4%` per repo)** |
| **Secret & Isolation Posture** | `18/19` static encrypted blobs; `root` agents; `-secret` in `ps aux`; shared `docker.sock` on Vault host | `9` least-privilege Vault OIDC roles (`5m–15m` TTL), RO internal mirrors, per-PR private `dockerd`, OIDC/`docker.sock` split, `:ro` seeds (`EROFS`) | Eliminated `3` P0 security defects + `7` secret-audit findings |
| **AI-Agent Triage Context** | `137 KB – 219 KB` (`~34k–52k` tokens) flat console dumps | Structured `$GITHUB_STEP_SUMMARY` (`~300` tokens) + failed-step logs | **`~99%` LLM token reduction** as build volume doubled (`~212/day`) |
| **Cloud Compute & Storage Cost** | `$0` self-hosted, Jenkins-locked | `$0` GitHub Actions compute, `~0 MB` GH storage, pure-Bash portable actions | `$0` cloud runner spend; zero Forge lock-in |

```mermaid
xychart-beta
    title "Org-0 Flagship PR CI Wall-Clock (Seconds): Jenkins vs Naive GARM v1 vs Tuned GARM v2/v3"
    x-axis ["web-mono", "api-TS", "api-Rust+DB", "mobile-mono", "design-sys", "portal-apps", "agent-cli"]
    y-axis "Wall-Clock Seconds" 0 --> 1950
    bar [217, 277, 277, 1073, 100, 75, 65]
    bar [1372, 945, 1917, 1922, 1196, 889, 716]
    bar [55, 77, 117, 170, 60, 52, 33]
```

*(Series 1: Legacy Jenkins baseline; Series 2: Naive GARM v1 right after initial setup — `3x–12x` SLOWER than Jenkins; Series 3: Fully tuned GARM v2/v3 after 4 rounds of custom infrastructure & cache engineering.)*

> **Critical Insight:** That middle bar (`Naive GARM v1`: `12m–35m` PR runs and `55s–1,385s` queueing) is the exact trap almost every team hits when adopting GARM or DIY self-hosted GitHub Actions runners. Without months of platform experience, teams deploy GARM, watch CI get **5x–12x slower than Jenkins**, and abandon self-hosting. **`acr` must ship "Series 3" performance out of the box on Day 1.**

---

### 1.2. Forensic Taxonomy of the 10 Real-World GARM Migration Friction Points

Analyzing `Org-0`'s complete migration history across 10+ engineering audit and forensic reports exposes **10 concrete friction classes** that consumed the vast majority of setup time, discussion cycles, and debugging effort:

| # | Real-World Failure / Pain Point Observed in `Org-0` | Empirical Symptom & Cost | Root Cause in GARM / DIY Stack | How `acr` Eliminates It Natively |
| :-: | :--- | :--- | :--- | :--- |
| **F-01** | **1:1 GitHub Scale Set ↔ Provider Lock** | `72.7%` of fleet CPU (`32/44` threads across 2 hosts) sat at **`0%` idle** while 1 host thrashed at load `18.66` with `3.3 GiB` swap and **`55s–1,385s` (`23m`) queues**. | GitHub Scale Sets match `runs-on: <name>` 1:1 and GARM binds each Scale Set to **1** provider. Forced writing & maintaining a custom Go fleet multiplexer binary. | `acr hub` decouples logical Scale Sets from physical Spokes inside `acr-fsm`: **1 Scale Set automatically bin-packs across N heterogeneous Spokes**. |
| **F-02** | **Zombie Runner DB Deadlock (`pending_delete`)** | Live production catch: **`7` of `12` (`58%`)** Scale Set slots wedged indefinitely in `pending_delete / pending` with blank `Provider ID` until manual `--force-remove-runner`. | Transient create error left blank `Provider ID` + missing `GARM_POOL_ID`, causing external provider `DeleteInstance` to fail in an infinite retry loop. | `acr-fsm` models `Minting -> ForgeJitMintFailed / LeaseBootFailed` rollback + idempotent `destroy_fenced()` + `ForceReclaimFencedLease` (proven by `AllReclaimingEventuallyCleaned` in TLA+). |
| **F-03** | **Inbound Provisioning & Callback Relay Gymnastics** | Copy-pasted provider TOMLs sent all 3 hosts' traffic to the smallest `15 GiB` node; required VPN ACL surgery, `root` `socat` (`backlog=5`), `iptables PREROUTING DNAT` lost on reboot, broken HAProxy (`503`), and broken Prometheus (`down`). | GARM connects *inbound* to Incus `:8443` over VPN and ephemeral containers must call *back* into GARM (`metadata/callbacks`). | **Zero-trust outbound-only PQC mTLS** from Spokes to Hub; zero inbound Spoke ports, zero `socat`, zero `PREROUTING DNAT`, zero manual provider IP TOMLs. |
| **F-04** | **15-Step Manual GitHub App & Org Click-Ops** | Onboarding **one** GitHub Org took 15+ manual UI clicks, hunting changed 2026 UI menus (`Credentials -> Key pairs`), downloading `.pem` to `~/Downloads`, `scp`/`chmod 0600`, and 6 `garm-cli` commands. | GARM has no GitHub App Manifest bootstrap and no multi-org installation auto-discovery. | **1-click GitHub App Manifest flow (`acr forge github bootstrap`)** + **automatic multi-org discovery (`GET /app/installations`)** with allowlist approval gate. |
| **F-05** | **Cold Runner Boot & Ephemeral Docker Amnesia (`103s–348s`)** | `74.3s` downloading `215 MB` `actions-runner` tarball + `325s` `apt` updates + `103s–348s` pulling `1.4–2.5 GB` base Docker images over WAN on every job; `fuse-overlayfs` on loop-Btrfs caused kernel **`D`-state hangs (`35m23s` FAIL)**. | Default runner template downloads binary on boot; ephemeral `/var/lib/docker` started empty on `fuse-overlayfs` over sparse loop files. | Pre-baked immutable EROFS/Btrfs/APFS Golden Images (`acr image`), built-in **local RO OCI registry mirror**, and **`acr spoke doctor`** kernel/FS preflight (`overlayfs` vs loop-file detector). |
| **F-06** | **4 Fragmented Caching Tiers & Silent No-Op Configs** | `bazel-remote` was a **`100%` no-op (`0` hits)** due to 4 simultaneous bugs (`.bazelrc.ci` vs `.bazelrc.user`, dead port `:19092` vs TLS `:9092`, missing Private CA, missing Remote Asset API). Required stitching `bazel-remote` + custom `nginx` WebDAV diode (`:9093`) + manual `2.3 GiB` `:ro` host seeds. | No runner orchestrator unifies GitHub Cache v2, Bazel REAPI v2 + Remote Asset API, `sccache` WebDAV, and `:ro` toolchain seeds with auto-injected guest config. | **Unified 5-Protocol `acr-cache`** (Cache v2 Twirp + Bazel REAPI v2 & Asset API + `sccache` WebDAV Diode + RO OCI Mirror + `:ro` EROFS Seeds) auto-injected via `vsock`/MMDS! |
| **F-07** | **Mixed-Host OOM Risk & External Process Blindness** | Co-located services (`bazel-remote`, local S3 object store, Vault, workstation apps) consume RAM outside runner accounting; without live free-RAM checks, concurrent `8 GiB` jobs risk host OOM. | Static slot limits ignore real host `MemAvailable` and concurrent in-flight bursts. | **Dual-Bound Admission in `acr`:** Formal static `BudgetConservation` PLUS fail-closed `ProjectedRamGuard` (`MemAvailable - incoming - safety_floor >= 0` with immediate Hub decrement). |
| **F-08** | **Nested Docker / Testcontainers + OIDC Separation Complexity** | `7 / 16` (`44%`) repos run Docker/Testcontainers (`postgres`/`redis`) inside CI. Securing private registries & separating `docker.sock` from `id-token: write` required 9 Vault roles, HAProxy/nginx RO mirrors, and YAML-AST contract linters across 16 repos. | Container runtime security and OIDC scrubbing were enforced only by fragile repo-level YAML conventions and external proxies. | **Spoke-level security enforcement:** automatic OIDC env scrubbing on container-socket profiles + built-in RO registry pull-through mirror holding pull creds server-side. |
| **F-09** | **Release Pipeline Parity & Boilerplate Proliferation** | Post-migration release freeze lasted 3 days due to `git safe.directory`, missing `shell: bash`, `.npmrc` overrides, and missing Vault role scopes; required an `8,087`-LOC shared CI kit + automated SHA pin-propagation bot. | Ephemeral runner guest environment lacked consistent shell/git/CA/cache bootstrap defaults and migration preflight auditing. | Standardized `acr` guest bootstrap defaults (`safe.directory`, local CA trust, cache env vars) + **`acr migrate audit`** preflight scanner for Jenkins/GHA repos. |
| **F-10** | **Host Disk Bloat & Unattended Maintenance Drift** | Host Docker waste grew to `18.43 GiB` reclaimable; legacy host workspaces hit `91.6%–93.3%` disk; required hand-crafted `host-gc.sh` + weekly systemd timers. | Orchestrator does not own host image GC, seed hydration, or storage watermark protection. | Built-in `acr spoke` automated CoW/image GC daemon, disk watermark pause (`PressureState::Critical`), and scheduled `:ro` seed/image sync. |

---

### 1.3. Five Empirical Realities That Must Reshape `acr`'s Architecture

Comparing `Org-0`'s production reality against `acr`'s original `docs/spec/01`–`08` reveals **five critical gaps** in our earlier spec drafts:

1. **Nested Docker / Testcontainers Is Not an Edge Case — It Is 44% of Enterprise CI:**
   In `Org-0`, 7 of 16 active repositories run `container:` jobs, Testcontainers (`postgres`, `redis`), or Docker image builds. A Linux runner that only boots bare rootfs microVMs without a pre-warmed, native kernel `overlayfs` (`containerd-snapshotter`) container runtime and local OCI layer cache will hit the exact same `103s–348s` `Initialize containers` penalty.
2. **`IncusDriver` Cannot Wait Until `v0.5` — Dual-Tier Linux Virtualization Is Essential for Day-1 Density & Strangler Fig Dogfooding:**
   `Org-0`'s 4-host fleet (`84.5 GiB` RAM) ran **14 concurrent slots** with `4` warm idle runners consuming just `2.29 GiB` total (`~575 MiB`/slot) because Incus system containers share the Linux kernel and host page cache dynamically. Pure KVM microVMs (`CloudHypervisorDriver`) pin guest RAM unless configured with virtio-balloon/CoW memory snapshots, reducing slot density on `16–32 GiB` nodes.
   - **Architectural Resolution:** Elevate **`IncusDriver`** to **co-primary MVP (`v0.1`)** alongside **`CloudHypervisorDriver`**:
     - `IncusDriver` = zero-downtime **Strangler Fig dogfooding** on existing Incus fleets + high-density trusted internal builds with native nested `dockerd`.
     - `CloudHypervisorDriver` = **mandatory hardware KVM isolation** (`strict_vm_isolation = true`) for untrusted fork PRs, shared multi-tenant clusters, and regulated FinTech/PCI-DSS/ISO-27001 workloads.
3. **GitHub Actions Cache v1 (`ACTIONS_CACHE_URL`) Is Deprecated — Cache v2 Twirp (`ACTIONS_RESULTS_URL`) + `sccache` WebDAV + Bazel Remote Asset API Are Mandatory:**
   Original `acr` specs referenced `ACTIONS_CACHE_URL` (legacy v1 REST). GitHub migrated `actions/cache@v4+` and Docker Buildx `type=gha` to **Cache v2 Twirp** (`POST /twirp/github.actions.results.api.v1.CacheService/{CreateCacheEntry,FinalizeCacheEntryUpload,GetCacheEntryDownloadURL}` via `ACTIONS_RESULTS_URL` + `ACTIONS_CACHE_SERVICE_V2=true`). Furthermore, `Org-0`'s `2.4x–6.3x` speedup depended directly on **Bazel Remote Asset API** (eliminating `207s` Bzlmod fetches), **`sccache` HTTP WebDAV Diode** (`100%` hit rate, `606/606` Rust crate hits), and **`:ro` Host Seeds** (`2.0 GiB` Bun + `280 MiB` Cargo/Bazel/Git mirrors).
4. **AI Coding Agents Double CI Churn and Demand Machine-Readable Diagnostics:**
   In `Org-0`, weekly build volume doubled (`1,484` builds / 7d vs `3,221` / 30d) due to AI-agent iterative PR loops. `acr` should expose structured, token-efficient JSON diagnostics (`acr ctl diagnose <job_id> --json`) covering queue wait, boot time, cache hit rate, OOM/pressure events, and egress denials in `< 500` tokens.
5. **The Sovereign Compliance Playbook Directly Validates `Org-0`'s Split-Plane Architecture:**
   Vietnam's **Law on Personal Data Protection No. 91/2025/QH15** and guiding **Decree No. 356/2025/ND-CP** entered into force on **`2026-01-01`**, imposing strict Cross-Border Transfer Impact Assessments (DTIA) to MPS/A05, fines up to **5% of annual revenue**, and a mandatory **72-hour breach reporting window** (Article 23 — including direct notification to affected individuals for biometric/location data). Keeping 100% of execution, build caches, base images, secrets, and QA artifacts inside domestic infrastructure while letting GitHub.com handle only workflow orchestration metadata is no longer just a FinOps optimization — it is a **legally defensible enterprise compliance architecture**.

---

## 2. Solving Pain Point #1: "10-Minute Production-Ready Setup"

To prevent users and enterprise consulting engagements from repeating `Org-0`'s 5-day stabilization journey, `acr` elevates **Day-0 / Day-1 Setup Ergonomics** to a P0 architectural requirement alongside PQC and TLA+.

### 2.1. Side-by-Side Onboarding Comparison: GARM + DIY vs. `acr`

| Setup Phase | GARM + Incus DIY (`Org-0` Real Experience) | `acr` Zero-Friction Target (`< 10 Minutes`) |
| :--- | :--- | :--- |
| **1. Hub Bootstrap & PKI** | Install Go binary, hand-write `garm.toml`, manually generate self-signed CA + cert SANs, configure HAProxy TLS backend + Prometheus CA trust. | **`acr hub init`** — generates PQC PKI, SQLite WAL, embedded metrics endpoint, and prints a 1-time bootstrap URL (`127.0.0.1`). |
| **2. GitHub Auth & Org Link** | 15+ manual UI clicks per org, hunt 2026 keypair menu, download `.pem`, `scp`, `chmod 0600`, `garm-cli credentials/org/scaleset add`. | **`acr forge github bootstrap`** — 1-click GitHub App Manifest flow; auto-exchanges `code -> app_id + pem` straight into AES-256-GCM SQLite. |
| **3. Joining Compute Nodes** | Configure mesh VPN ACLs, copy-paste `providers.d/*.toml` (error-prone!), exchange Incus mTLS client/server certs, write `garm-relay` / `socat` / `nftables` units. | **`acr pki issue-join-token`** -> **`acr spoke join --token <tok> --hub <url>`** (outbound PQC mTLS; zero inbound ports, zero VPN ACL surgery!). |
| **4. Kernel, FS & Firewall Validation** | Discovered `fuse-overlayfs` `D`-state hangs, `5.15` vs `6.8` `overlay2` mismatch, loop-on-Btrfs, `DOCKER-USER` `FORWARD DROP`, `ufw`, and `snap/lxd` traps *after* production failures. | **`acr spoke doctor`** — runs automated 5-second probe of kernel, KVM, `overlayfs`, Btrfs/ZFS/APFS loop traps, firewall conflicts, and outputs `--fix` remediation *before* joining. |
| **5. Multi-Host Pooling** | Had to write & deploy a custom Go external provider binary (`provider-incus-fleet`) with custom RAM cache files to pool 3 hosts behind 1 Scale Set. | **Built-in:** `acr hub` automatically pools every enrolled Spoke matching labels/OS/tenant policy behind any Scale Set. |
| **6. Golden Images & Base Containers** | Author `distrobuilder` templates, pre-bake `actions-runner`, pre-pull Docker images, set up HAProxy + `vault-agent` RO private registry mirror, write weekly systemd refresh timers. | **`acr image build --preset ubuntu-2404-ci`** + built-in **RO OCI pull-through mirror** inside `acr cache` + automated weekly image refresh & host GC. |
| **7. Shared Build Cache** | Deploy `bazel-remote` + CA cert + `nginx` WebDAV diode (`:9093`) + manual `:ro` seed Ansible playbooks + fix 4 `.bazelrc` bugs across 9 repos. | **Zero-config:** `acr-cache` starts embedded on Spokes / LAN cache node and **auto-injects** Cache v2 Twirp, Bazel REAPI/Asset, `sccache` WebDAV, and `:ro` seeds into every job. |
| **8. Legacy Repo Migration** | Manually audit 16 repos for `Jenkinsfile` images, static secrets, `id-token` vs `docker.sock` rules, and workflow contracts. | **`acr migrate audit --org <org>`** — scans repos via GitHub App, outputs base-image map, secret inventory, security lints, and starter workflow PRs. |

---

### 2.2. Concrete `acr` Day-0 Onboarding Flow (4 Commands to First Green PR)

```mermaid
flowchart LR
    S1["1. acr hub init\n(PQC PKI + SQLite WAL\n+ Localhost Setup Token)"] --> S2["2. acr forge github bootstrap\n(1-Click GitHub App Manifest\n-> Auto-Encrypted App PEM)"]
    S2 --> S3["3. acr spoke doctor && acr spoke join\n(Kernel/FS Preflight + Outbound\nPQC mTLS + Auto-Capability Advert)"]
    S3 --> S4["4. Push PR with runs-on: acr-linux\n(Auto-ScaleSet + <200ms/1s Boot\n+ Auto-Injected 5-Protocol Cache)"]
```

#### Deep Design of `acr spoke doctor` (Preventing Production Regressions Before Join)
Every Spoke runs `acr spoke doctor` automatically during `acr spoke join` (and on demand via `acr spoke doctor --json`):

1. **Kernel & Container Storage Probe:**
   - Detects Linux kernel version (`uname -r`): confirms native kernel `overlayfs` (`containerd-snapshotter`) support on Btrfs (`>= 6.6`) vs requiring `ext4`/`xfs` backing dir on legacy `5.15` kernels; **hard-warns or blocks** `fuse-overlayfs` when high-I/O Bazel/Rust workloads are expected.
   - Detects sparse loop-file storage (`/dev/loop*` underneath Btrfs/Incus pools) and recommends native partition/ZFS/Btrfs mount.
2. **Hypervisor & Virtualization Probe:**
   - Linux: validates `/dev/kvm` permissions, `vhost-vsock`, `virtiofsd`, `cgroups v2` delegation, and `incusd` Unix socket health (plus checks whether Ubuntu `lxd-installer` stub would hijack `lxc`).
   - macOS: validates Apple Silicon chip, macOS `>= 14`, `com.apple.security.virtualization` entitlement, APFS volume supporting `clonefile(2)`, and available NVMe free space.
3. **Host Firewall & Egress Conflict Probe:**
   - Checks for Docker `iptables -P FORWARD DROP`, `ufw` active rules, and `nftables` persistence (`/etc/nftables.conf` / systemd unit enabled across reboots) so a host reboot NEVER silently drops sandbox egress isolation or breaks container networking.
4. **Memory & Co-Located Service Safety Probe:**
   - Inspects `MemTotal`, `MemAvailable`, active swap, and co-located heavy processes (e.g., databases, object stores, build caches) to recommend safe `reserve_memory_mb` and `ram_safety_floor_mb` defaults automatically!

---

## 3. Solving Pain Point #2: Seamless Multi-Organization GitHub Architecture

### 3.1. Why Multi-Org Integration Fails in Legacy Self-Hosted Orchestrators

Organizations and managed-service / consulting operators frequently run multiple GitHub Organizations:
- **Founder / Engineering Group:** Org A (Core SaaS Product), Org B (Open-Source / DevTools), Org C (R&D / Labs / Internal Automation).
- **VC Portfolio / Enterprise Holding / Consulting Practice:** 5–20 distinct client or subsidiary GitHub Organizations sharing either a unified control plane with dedicated per-client Spokes or a shared hardware cluster with strict cryptographic & network isolation.

In **GARM** and raw **ARC**, multi-org setup breaks down because:
1. Each org requires repeating manual GitHub App creation/installation, copying numeric `App ID` + `Installation ID`, transporting `.pem` files, and running imperative CLI registration commands.
2. There is no built-in **Org Installation Auto-Discovery** or **Approval Workflow** — adding a new org requires SSHing into the controller and editing IaC.
3. Cache namespaces, concurrency quotas, and hardware pools lack a first-class **`tenant_id` (`org_id`)** boundary, creating noisy-neighbor starvation (one org's 13-repo PR burst blocks another org's hotfix) and cross-org cache side-channel risks.

---

### 3.2. Three First-Class Multi-Org Integration Modes in `acr`

`acr` solves multi-org GitHub integration natively via **three cleanly composable modes**, all using outbound-only GitHub Actions Runner Scale Sets (zero inbound public webhooks required on `acr hub`!):

#### Mode A — One-Click Multi-Org GitHub App Manifest + Auto-Discovery *(Recommended Default for Multi-Org Teams & Consultants)*
1. **One-Time Hub Bootstrap (`acr forge github bootstrap --mode multi-org`):**
   - `acr` starts a temporary loopback-only HTTP server (`http://127.0.0.1:<ephemeral-port>/setup?state=<csrf>`) and opens the user's browser (or prints a short URL for SSH port-forwarding).
   - Clicking **"Create GitHub App"** submits a pre-populated **GitHub App Manifest** (`POST https://github.com/settings/apps/new`) with:
     ```json
     {
       "name": "acr-ci-orchestrator",
       "url": "https://acr.example.internal",
       "redirect_url": "http://127.0.0.1:49152/callback",
       "public": true,
       "hook_attributes": { "active": false },
       "default_permissions": {
         "administration": "write",
         "organization_self_hosted_runners": "write",
         "metadata": "read"
       },
       "default_events": []
     }
     ```
   - GitHub redirects back with `?code=<temp_code>`. `acr` immediately calls `POST https://api.github.com/app-manifests/{code}/conversions`, retrieves `{id, slug, pem, client_id, client_secret}`, encrypts the private key in-memory with **AES-256-GCM** into Hub SQLite (`forge_apps` table), and shuts down the loopback server. **Zero `.pem` files ever touch `~/Downloads` or transit `scp`!**
2. **30-Second Onboarding for ANY New GitHub Organization (Org #2 .. Org #N):**
   - Any authorized Org Owner opens `https://github.com/apps/<slug>/installations/new`, picks their GitHub Organization (All or Selected repos), and clicks **Install**.
   - **Zero Hub SSH, zero `.pem` copying, zero manual `Installation ID` hunting!**
3. **Outbound Installation Auto-Discovery & Zero-Trust Approval Gate:**
   - `acr hub`'s `InstallationReconciler` authenticates as the App using a short-lived RS256 App JWT (`<= 10m`) and polls `GET /app/installations` every `30s` (or immediately on `acr ctl org sync` / optional `installation` webhook).
   - **Critical Security Control (`approval_mode`):** Because `"public": true` allows any GitHub user who guesses the app slug to click Install, `acr hub` **NEVER auto-grants compute to unknown organizations by default!** Every discovered installation passes through an explicit authorization gate:
     - `allowlist` *(Default)*: Only GitHub Org logins / numeric Account IDs matching `allowed_orgs = ["org-alpha", "org-beta"]` (or verified GitHub Enterprise slug) become `Active`; all others stay `Quarantined` and emit a `SecurityAlert` audit event.
     - `manual_approve`: Newly installed orgs appear as `PendingApproval` in `acr ctl org ls`; operator activates with a single command:
       ```bash
       acr ctl org approve org-gamma \
         --profile standard-linux-macos \
         --pool shared-home \
         --max-concurrent-jobs 6 \
         --residency strict-domestic
       ```
     - `closed_single_org`: App manifest created with `"public": false` (Mode B below).
4. **Automatic Per-Org Token Minting & Scale Set Provisioning:**
   - For every `Active` installation, Hub dynamically mints short-lived (1h, refreshed at 45m) per-org Installation Access Tokens (`POST /app/installations/{installation_id}/access_tokens`).
   - Hub instantiates a dedicated `GitHubScaleSetSession` task per configured Scale Set template (e.g., `acr-linux`, `acr-linux-heavy`, `acr-macos`, `acr-ops`) in that organization, using GitHub's official Runner Scale Set protocol (`actions/scaleset` semantics: register/reconcile scale set -> acquire message session -> long-poll `JobAssigned`/`JobCompleted`/`JobCancelled` -> `GenerateJitRunnerConfig`).

#### Mode B — Sovereign Single-Org Private GitHub App (`"public": false`)
- Designed for regulated financial institutions (banks, InsurTech, PCI-DSS) whose InfoSec policy prohibits public GitHub App listings.
- Uses the exact same 1-click Manifest flow targeting `https://github.com/organizations/<org>/settings/apps/new` with `"public": false`. Zero manual keypair downloading or `scp`.

#### Mode C — Multi-App & Multi-Forge Federation (Multiple Independent GitHub Apps + GHES + Forgejo)
- A single `acr hub` can hold **N distinct `forge_apps`** simultaneously (e.g., `app-client-a` on `github.com`, `app-bank-b` on `ghes.bank-b.internal`, and `forgejo-internal` on `git.internal`).
- Useful when legal contracts require each client organization to own its own private GitHub App key rather than installing a vendor's shared App.

---

### 3.3. End-to-End Multi-Org Onboarding & Execution Flow

```mermaid
sequenceDiagram
    autonumber
    participant Admin as Org Owner (Org B)
    participant GH as GitHub.com (Apps & Scale Sets API)
    participant Hub as acr hub (InstallationReconciler + HubReactor)
    participant FSM as acr-fsm (Tenant-Aware Scheduler)
    participant Spoke as acr spoke (Linux / macOS)
    participant Cache as acr-cache (Tenant-Scoped CAS)

    Note over Hub,GH: One-time bootstrap already stored encrypted App PEM via Manifest Flow
    Admin->>GH: Click "Install App" on Org B (All or Selected repos)
    Hub->>GH: GET /app/installations (Outbound App JWT poll)
    GH-->>Hub: New installation {id: 87654321, account: "org-b"}
    Hub->>Hub: Check approval_mode (allowlist / acr ctl org approve org-b)
    Hub->>GH: POST /app/installations/87654321/access_tokens
    GH-->>Hub: Scoped Org B Installation Token (1h TTL)
    Hub->>GH: Ensure Scale Sets ["acr-linux", "acr-macos"] on Org B + Open Message Session
    Note over Admin,GH: Org B workflow runs with `runs-on: acr-linux` (zero infra config!)
    GH-->>Hub: JobAssigned (org-b/repo-x, PR #12)
    Hub->>FSM: EnqueueJob(tenant="org-b", labels=["acr-linux"], ...)
    FSM->>FSM: Check TenantQuota("org-b"), Spoke affinity, ProjectedRAM, Apple SLA
    FSM-->>Hub: AssignLease(spoke=S2, gen=42, cache_ns="org-b/isolated/repo-x/pr-12")
    Hub->>GH: GenerateJitRunnerConfig(scaleSetId, Org B token)
    GH-->>Hub: Ephemeral single-job JIT config
    Hub->>Spoke: LaunchLease(SignedPqcLeaseToken + JIT + Tenant Policy)
    Spoke->>Spoke: Boot MicroVM/Incus/VZ + Enforce Org B Residency & Egress Policy
    Spoke->>Cache: Read org-b/protected/main, Write org-b/isolated/pr-12 (Tenant HKDF Key)
    Spoke->>Hub: ReportJobCompleted(gen=42) -> Destroy CoW + Zeroize Secrets
```

---

### 3.4. Multi-Org Persistence, Fairness & Cryptographic Isolation Upgrades

To support multi-org cleanly without bloating `acr Core`, four surgical additions are introduced across `acr-store`, `acr-fsm`, `acr-cache`, and `AcrScheduler.tla`:

1. **Normalized Forge Hierarchy in `acr-store` (`SQLite WAL` / future PostgreSQL):**
   Replace the flat `forges` table with a clean 3-level hierarchy:
   - `forge_apps` (`app_id`, `forge_type` [`github_app`, `ghes_app`, `forgejo`, `gitlab`], `base_url`, `encrypted_credentials`, `approval_mode`, `allowlist_json`)
   - `tenants` / `forge_installations` (`tenant_id`, `app_id FK`, `external_account_id`, `account_login`, `installation_id`, `status` [`pending_approval`, `active`, `suspended`, `revoked`], `max_concurrent_jobs`, `fair_share_weight`, `allowed_spoke_pools_json`, `strict_domestic_residency`, `require_strict_vm`, `egress_policy_json`)
   - `scale_sets` (`scale_set_id`, `tenant_id FK`, `name`, `runner_group`, `remote_scale_set_id`, `resource_profile`, `min_warm_slots`, `max_slots`)
2. **Hard Multi-Tenant Invariants in `acr-fsm` & `AcrScheduler.tla`:**
   - **`TenantAffinityIsolation`:** A job from `tenant_id = T` may ONLY be scheduled on Spokes whose `allowed_tenants` includes `T` (or `"*"` for explicitly shared pools) — allowing regulated clients to pin dedicated bare-metal nodes (`tenant:bank-a`) inside the same Hub!
   - **`TenantConcurrencyQuota`:** `active_leases(tenant = T) <= tenant_quota(T)` (hard cap) + **Deficit Round-Robin / Weighted Fair-Share** job selection order across tenants so a burst of 15 PRs in Org A never starves Org B's queued job.
   - **`CrossTenantHardwareIsolation`:** Whenever a Spoke serves `> 1` distinct tenant (`allowed_tenants.len() > 1` or `"*"`), `strict_vm_isolation = true` (KVM microVM or Apple VZ) is **enforced automatically** — never running two different organizations' jobs in shared-kernel containers on the same host!
3. **Cryptographic Multi-Tenant Cache Segregation (`AcrCacheIsolation.tla` Upgrade):**
   - Every cache namespace is prefixed with immutable `tenant_id`:
     - Protected write/read: `t/<tenant_id>/protected/<repo>/<branch>`
     - PR isolated write/read: `t/<tenant_id>/isolated/<repo>/<head_scope>`
   - **Zero Cross-Tenant Convergent Deduplication:** L2 S3 encryption keys are derived via `HKDF-SHA384(master_key, context="acr-l2-cache-v1:" || tenant_id || ":" || namespace)` with `AAD = tenant_id || namespace || digest`. Even if Org A and Org B build identical dependencies, their ciphertexts and CAS lookups are completely isolated, eliminating cross-tenant existence-oracle attacks.
4. **Multi-Org CLI Management (`acr ctl org`):**
   ```text
   acr forge github bootstrap [--mode multi-org|single-org] [--ghes-url <url>]
   acr ctl org ls                                      # Lists Active, PendingApproval, Quarantined orgs
   acr ctl org sync                                    # Immediately polls GET /app/installations
   acr ctl org approve <org> --pool <p> --quota <n>    # Activates org & auto-provisions Scale Sets
   acr ctl org policy <org> --residency strict --vm-only true
   acr ctl org suspend <org>                           # Drains & halts Scale Set polling for org
   acr migrate audit --org <org> [--output report.md]  # Scans repos for base images, secrets & contracts
   ```

---

## 4. Deep Architectural Upgrades Grounded in `Org-0` Telemetry & Enterprise Compliance

### 4.1. Unified 5-Protocol Zero-Config Cache & Registry Plane (`acr-cache` v2)

`Org-0`'s empirical benchmarks proved that **fast ephemeral runners without fast local caching are slower than legacy Jenkins**. Upgrading `acr-cache` from 2 protocols to **5 unified protocols over a single L1 NVMe (`zstd` + W-TinyLFU) + L2 Encrypted S3 CAS core** eliminates 4 separate daemons (`bazel-remote`, `nginx` WebDAV, custom registry mirror, manual Ansible seed cron):

```mermaid
flowchart TB
    subgraph Guest["Ephemeral Sandbox (MicroVM / Incus / Apple VZ)"]
        GHA["actions/cache@v4+ & Buildx gha\n(ACTIONS_RESULTS_URL + V2=true)"]
        BZL["Bazel / Buck2\n(REAPI v2 + Remote Asset API)"]
        SCC["sccache / Gradle / Ccache\n(HTTP WebDAV Diode)"]
        DOC["container: / Testcontainers\n(Local OCI Pull-Through Mirror)"]
        SEED[":ro Toolchain & Pkg Seeds\n(Bun / Cargo / Bazelisk / Git)"]
    end

    subgraph Cache["acr-cache (Embedded on Spoke via vsock/169.254.1.1 OR Shared LAN Tier)"]
        AUTH["ML-DSA-65 PQC Cache Capability Verifier\n(Tenant + Repo + Branch RO/RW Diode)"]
        F1["1. GitHub Cache v2 Twirp Proxy\n(/twirp/.../CacheService/*)"]
        F2["2. Bazel REAPI v2 + Remote Asset gRPC\n(CAS, ActionCache, ByteStream, FetchBlob)"]
        F3["3. HTTP WebDAV Diode\n(GET/HEAD PR-RO, PUT/MKCOL Auth-RW)"]
        F4["4. RO OCI Pull-Through Proxy\n(GET/HEAD /v2/<allowlist>/*, Hub-held Pull Creds)"]
        F5["5. EROFS / APFS :ro Seed Manager\n(Dual-Signed ML-DSA-87 + SLH-DSA Sync)"]
        CORE["Unified L1 NVMe CAS (zstd, W-TinyLFU)\n+ L2 Domestic S3 (AES-256-GCM Per-Tenant HKDF)"]
    end

    GHA & BZL & SCC & DOC --> AUTH
    AUTH --> F1 & F2 & F3 & F4
    F1 & F2 & F3 & F4 --> CORE
    F5 -.->|"EROFS virtiofs / APFS :ro mount"| SEED
```

| Frontend Protocol | Target Ecosystem | Real `Org-0` Metric Validating Need | Security / Anti-Poisoning Enforcement |
| :--- | :--- | :--- | :--- |
| **1. GitHub Cache v2 Twirp (`ACTIONS_RESULTS_URL`)** | `actions/cache@v4+`, `Swatinem/rust-cache`, `setup-node/bun`, Buildx `type=gha` | Replaces deprecated v1 `ACTIONS_CACHE_URL`; keeps GitHub cloud cache at `0 MB` (`100%` domestic residency). | ML-DSA-65 token mapped to `ACTIONS_RUNTIME_TOKEN`; PRs write only to `isolated/`, read `protected/` RO. |
| **2. Bazel REAPI v2 + Remote Asset API** | Bazel, Buck2, Pants, Bzlmod, `@maven`, `@npm` external downloads | `94,387` CAS objects (`5.71 GiB` zstd) at `0.45ms` LAN RTT cut `web-mono` from `1,372s` to `55s`; Remote Asset API prevents `207s` cold Bzlmod downloads. | Per-job bearer capability token; PR writes rejected (`PERMISSION_DENIED`) on `protected/` AC/Asset keys. |
| **3. HTTP WebDAV Diode (`sccache` / Gradle / Ccache)** | Rust (`sccache`), C/C++ (`ccache`), Android/Kotlin (Gradle Build Cache), Turborepo | Delivered **`100.00%` `sccache` hit rate (`606/606` hits)** on Rust+DB API PRs, cutting wall time from `15m45s` to `117s`. | Built-in unidirectional diode: `GET`/`HEAD` permitted for read namespaces; `PUT`/`MKCOL` requires ML-DSA write claim (`HTTP 401/403` on PRs). |
| **4. Read-Only OCI Pull-Through Registry Mirror** | GitHub Actions `container:` jobs, Testcontainers (`postgres`, `redis`), private base images | Eliminates `103s–348s` (`1.4–2.5 GB`) WAN Docker pulls AND eliminates storing private registry pull secrets in GitHub Org Secrets! | Only `GET`/`HEAD` on allowlisted image prefixes (`/v2/base/*`, `/v2/library/postgres/*`); upstream pull robot stays encrypted server-side on Hub/Cache. |
| **5. Immutable `:ro` Seed Volumes (EROFS / APFS)** | Bun (`2.0 GiB`), Cargo crates, Bazelisk binaries, bare Git mirrors | Eliminated cold package downloads across all 3 compute hosts with kernel-enforced `EROFS` immutability (`exit 1` on write). | Synced as dual-signed (`ML-DSA-87 + SLH-DSA`) EROFS/APFS snapshots; mounted strictly read-only (`ro`), zero cross-job contamination. |

> **Zero-Config Guest Injection:** Every sandbox receives pre-wired environment variables (`ACTIONS_RESULTS_URL`, `ACTIONS_CACHE_SERVICE_V2=true`, `SCCACHE_WEBDAV_ENDPOINT`, `BAZEL_REMOTE_CACHE`, local CA bundle in `/etc/ssl/certs/`, and `git config --system safe.directory '*'`) via `vsock`/MMDS on boot. Developers do **not** have to debug `.bazelrc.ci` vs `.bazelrc.user` or private CA certs across 16 repositories!

---

### 4.2. Dual-Tier Linux Execution & Projected-RAM Fail-Closed Scheduling

#### A. Re-Aligned Sandbox Driver Strategy
Based on `Org-0`'s production mix (44% nested Docker/Testcontainers, `16–32 GiB` bare-metal hosts, immediate Strangler Fig migration from Incus) AND the Enterprise Compliance Playbook (PCI-DSS / FinTech / Untrusted Forks + Mobile/Game macOS):

| Execution Tier | Driver | Target Workloads & Security Profile | Boot / Density Characteristics | Target Milestone |
| :--- | :--- | :--- | :--- | :---: |
| **Tier 1A: High-Density Trusted Linux** | **`IncusDriver`** (Unix socket + Btrfs/ZFS CoW + `containerd-snapshotter` kernel `overlayfs`) | Single-org trusted internal repos (incl. nested Docker / Testcontainers) + **zero-downtime Strangler Fig dogfooding** on existing Incus fleets. | `~1s` CoW boot; `~575 MiB` warm slot (dynamic shared host RAM, zero static RAM waste); `1s–3s` `Initialize containers`. | **`v0.1` (Co-Primary MVP)** |
| **Tier 1B: Hardware-Isolated Linux** | **`CloudHypervisorDriver`** (KVM microVM + EROFS `virtiofs` + OverlayFS + `netns`/`nftables`) | **Untrusted Fork PRs**, **Multi-Tenant Shared Hosts** (`>1` org on same server), and **Regulated FinTech/InsurTech/PCI-DSS** workloads (`strict_vm_isolation = true`). | `< 200 ms` boot; `5–15 MB` VMM overhead; hardware KVM kernel boundary; ephemeral RAM-only disk encryption key. | **`v0.1` (Co-Primary MVP)** |
| **Tier 2: Native Apple Silicon** | **`DarwinVzDriver`** (`objc2` + `Virtualization.framework` + APFS `clonefile(2)` + `VZLinuxBootLoader`) | **High-Compute Mobile / Game Studios** (iOS Xcode, Unity/Unreal) + surplus Linux ARM64 VMs on idle Mac capacity (`<= 2` Darwin VMs formally proven). | `< 50 ms` APFS clone (`0` initial bytes); eliminates cloud macOS runner bills. | **`v0.2` (Q2)** |
| **Tier 3: Enterprise Extensions** | **`FirecrackerDriver`**, **`KubeDriver`** (`kata`/`gvisor`), GPU Passthrough | Air-gapped K8s clusters, AWS bare-metal, AI/Game GPU build pipelines. | Cluster/hardware-dependent. | **`v0.5 – v1.0`** |

#### B. Dual-Bound Resource Admission: Formal `BudgetConservation` + `ProjectedRamGuard`
`Org-0` proved that self-hosted bare-metal hosts frequently co-locate other services (build caches, object stores, Vault, developer workstations). Pure static capacity accounting (`free_mem_mb = total_mem_mb - sum(leases)`) can still trigger host OOMs if an external process uses 8 GiB of RAM!

`acr` combines two complementary admission layers cleanly inside `acr-fsm`:
1. **Hard Logical Conservation (Formally Proven in `AcrScheduler.tla`):**
   $$\text{spoke.free\_mem\_mb} + \sum_{l \in \text{leases}(\text{spoke})} l.\text{alloc\_mem\_mb} = \text{spoke.total\_mem\_mb}$$
2. **Fail-Closed Projected-RAM Safety Floor (Telemetry-Driven Guard):**
   - Each `SpokeTelemetry` heartbeat reports `host_mem_available_mb` (Linux `/proc/meminfo` `MemAvailable`; macOS `vm_statistics64` free+inactive) and `host_disk_available_mb`, plus Linux PSI (`some avg10`).
   - Hub tracks `projected_avail_mem_mb = min(last_reported_avail_mb - newly_dispatched_mem_since_tick, spoke.free_mem_mb)`.
   - Admission predicate requires:
     $$\text{projected\_avail\_mem\_mb} - \text{job.req\_mem\_mb} \ge \text{spoke.safety\_floor\_mb} \quad (\text{default } 3{,}072\text{ MiB})$$
   - On `AssignLease`, Hub immediately decrements `projected_avail_mem_mb` atomically; on `ForgeJitMintFailed` or `LeaseBootFailed`, Hub immediately rolls it back! This reproduces `Org-0`'s battle-tested Velocity v3 fail-closed OOM protection natively inside `acr-fsm` without `.ram_cache.json` files!

---

### 4.3. Formally Eliminating GARM's Live Zombie-Slot Deadlock

On `2026-12-13`, `Org-0`'s production GARM controller suffered a real failure: **7 runner DB entries** created during a burst had blank `Provider ID`s and wedged permanently in `pending_delete / pending` because the external provider rejected `DeleteInstance` with `missing pool ID`, silently blocking **58% (`7/12`) of Scale Set capacity**.

Here is why that exact failure class is **mathematically impossible** in `acr`:

| Failure Stage | GARM + External Provider Behavior (`Org-0` Live Incident) | `acr` Formally Verified Behavior (`AcrScheduler.tla`) |
| :--- | :--- | :--- |
| **Pre-Boot / Mint Failure** | Partial DB runner record created with blank `Provider ID`; remains in active pool count until external provider confirms deletion. | `LeasePhase::Minting` transitions via `ForgeJitMintFailed` or `LeaseBootFailed` directly to **zero-leftover rollback** (budget restored, lease deleted, job re-queued with retry cap). |
| **Idempotent Teardown** | External provider throws fatal error when `Provider ID` is empty or metadata tags are missing -> infinite `pending_delete` wedge. | `SandboxDriver::destroy_fenced()` is strictly **idempotent**: missing handle/container returns `Ok(())` cleanly; Spoke always sends `ConfirmLeaseReclaimed(job_id, gen)`. |
| **Unreachable Node Recovery** | Stuck records require human SSH + `garm-cli runner delete --force-remove-runner`. | Spoke self-fences at `30s`; Hub automatically triggers `ForceReclaimFencedLease` at `45s` (`AllReclaimingEventuallyCleaned` liveness proof in `AcrScheduler.tla`). |
| **Post-Incident Verification** | Manual log archaeology across controller + host journals. | `acr verify export-trace` feeds real WAL window directly into `everystate conform` to prove zero invariant drift. |

---

### 4.4. Sovereign Data Residency & Regulated Enterprise Compliance Engine

Aligning the **Enterprise Commercialization Playbook** with `Org-0`'s proven zero-cloud-storage Split-Plane model and **Vietnam Law on Personal Data Protection No. 91/2025/QH15 + Decree No. 356/2025/ND-CP** (effective `2026-01-01`), plus **ISO/IEC 27001:2022**, **SOC 2 Type II**, and **PCI-DSS v4.0.1**:

```mermaid
flowchart TB
    subgraph Foreign["International Control Plane (GitHub.com / GHES Cloud)"]
        GH["GitHub Actions Orchestrator\n(Receives ONLY Job Metadata, Step Status & Redacted Logs)"]
    end

    subgraph Border["Domestic Sovereignty Boundary (On-Prem / Domestic IDC / Private Cloud)"]
        direction TB
        HUB["acr hub\n• Multi-Org App Tokens (AES-256-GCM)\n• ML-DSA-65 Lease & Provenance Signer\n• 72h Forensics & Audit Log Chain"]
        SPK["acr spoke (Cloud Hypervisor KVM / Apple VZ / Incus)\n• Geo-Fenced Egress Firewall (Blocks *.blob.core.windows.net)\n• Ephemeral RAM-Only Disk Encryption Key (Shredded on Exit)\n• In-Flight PII/PAN/Secret Log Redactor (Aho-Corasick)\n• Auto OIDC Env Scrubbing on docker.sock Profiles"]
        DATA["100% Domestic Data Plane\n• acr-cache L1 NVMe + L2 Domestic S3 (Per-Tenant HKDF AES-256-GCM)\n• Built-In RO OCI Pull-Through Registry Mirror\n• Customer Vault / KMS / HSM + Internal Trivy / Harbor"]
    end

    HUB <-->|"Outbound HTTPS Long-Poll ONLY\n(0 Bytes Cache/Artifacts Outbound)"| GH
    SPK ==>|"Outbound PQC mTLS\n(Hybrid ML-KEM + ML-DSA-65)"| HUB
    SPK <-->|"vsock / LAN PQC TLS"| DATA
```

#### Four Concrete Compliance Modules & Regulatory Mapping

| Compliance Module | Technical Implementation in `acr` | Regulatory / Audit Controls Satisfied | Automated Auditor Artifact |
| :--- | :--- | :--- | :--- |
| **1. Geo-Fenced Cache & Artifact Interceptor (`strict_domestic_residency = true`)** | Spoke netns/eBPF egress policy blocks `*.blob.core.windows.net`, `results-receiver.actions.githubusercontent.com`, and non-allowlisted cloud object stores; `acr-cache` intercepts `ACTIONS_RESULTS_URL` and routes 100% of caches/artifacts to domestic L1 NVMe + L2 S3 (BYOK/HSM). | **VN PDP Law 91/2025/QH15** (eliminates unauthorized cross-border transfer DTIA & up to 5% revenue penalty); **PCI-DSS v4.0.1 Req 3.5/4.2**. | **Data Residency Attestation Report** (ML-DSA-65 signed) proving `0 bytes` cache/artifact egress outside domestic S3. |
| **2. Cryptographic Ephemeral Shredding & OIDC/Socket Fence** | Hardware microVMs mount ephemeral CoW scratch volumes encrypted with a per-job RAM-only AES-256-GCM key (`dm-crypt`) zeroized + block-discarded on `destroy_fenced()`. Jobs requesting nested container sockets automatically have `ACTIONS_ID_TOKEN_REQUEST_*` scrubbed at the Spoke boundary. | **ISO/IEC 27001:2022 A.8.31 & A.8.24**; **PCI-DSS v4.0.1 Req 6.3/6.4**; **VN PDP Law** data minimization/erasure. | Per-job **`Reclaimed` Cryptographic Destruction Receipt** + Spoke isolation capability log. |
| **3. In-Flight PII / PAN / Secret Log Redactor** | Optional high-throughput Rust log proxy (`aho-corasick` + Luhn-validated PAN + national ID/CCCD + phone/email + token patterns) redacts sensitive strings *before* runner logs stream out to GitHub.com. | **VN PDP Law Art. 23 & Decree 356** (prevents accidental PII/location/ID leakage in CI logs); **PCI-DSS v4.0.1 Req 3.5** (PAN masking). | Redaction counter metrics & sanitized log integrity hash per `job_id`. |
| **4. 72-Hour Forensics Pack & SLSA Level 3 Provenance** | Every job records immutable hash-chained (BLAKE3 + **ML-DSA-65**) DNS + IP egress flows, exact image dual-signatures (`ML-DSA-87 + SLH-DSA`), and **SLSA Build Level 3 Provenance JSON** exported via `acr ctl audit export --window 72h`. | **VN PDP Law Art. 23** (72-hour breach investigation & A05/subject notification); **SOC 2 Type II CC6.1/CC6.6/CC8.1**; **PCI-DSS Req 10.2**. | Self-contained **Compliance Evidence Bundle** (JSON + PDF/MD summary + `verify-pqc.sh` + TLA+ trace check). |

---

### 4.5. AI-Agent-Native Diagnostics & Control Plane Ergonomics

`Org-0` demonstrated that AI coding agents double CI throughput and cut triage cost by `99%` when CI exposes structured summaries instead of flat console logs. `acr` builds this directly into `acr ctl` and `acr hub`:
- **`acr ctl diagnose <job_id> --json`:** Emits a compact (`< 400` tokens) causal breakdown: `queue_wait_ms`, `jit_mint_ms`, `sandbox_boot_ms`, `image_init_ms`, `cache_hit_ratio` (by protocol), `peak_mem_mb`, `psi_stall_ms`, `egress_blocked_domains`, and `fencing_events`.
- **Optional Read-Only Local Web UI (Light Embedded UI in `v1.0` or `v1.5`):** While day-to-day automation stays CLI/Prometheus/OTel-first, an **ephemeral localhost setup wizard** is essential in `v0.1` for the 1-click GitHub App Manifest redirect flow, and a lightweight read-only status dashboard is high-value for Enterprise CTO/CISO demos.

---

## 5. Strategic & Commercial Re-Alignment (Competitive Moat, Open-Core & 12-Month Plan)

### 5.1. Competitive Landscape Positioning (Late 2026)

| Capability | GARM + Incus | `runner-up` | GitHub ARC (K8s) | Blacksmith / Namespace | RunsOn (BYOC AWS) | **`action-runner` (`acr`)** |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **10-Min Setup & 1-Click GitHub App** | No (days + manual) | Partial (`gh` CLI) | No (K8s/Helm) | **Yes** | **Yes** (CFN) | **Yes (Manifest + `doctor`)** |
| **Multi-Org Auto-Discovery & Quotas** | Manual per-org | Single-org focus | Manual Helm/org | Org-level SaaS | Single AWS stack | **Native Multi-Org + Quotas** |
| **On-Prem Bare-Metal + Hybrid Cloud** | Yes (plugin DIY) | Yes (SSH/QEMU) | K8s only | No (SaaS Cloud) | AWS EC2 only | **Yes (Single Binary, 0 Inbound)** |
| **Native Apple Silicon macOS VZ** | No | External `tart` CLI | No | Managed macOS | AWS Mac (24h min) | **Direct `objc2` VZ + APFS `<50ms`** |
| **Unified 5-Protocol Local Cache + OCI Mirror** | No (4 DIY tools) | No | No | Managed cloud cache | S3 cache (AWS) | **Built-In (V2 Twirp + REAPI + WebDAV + OCI + Seeds)** |
| **100% Domestic Data Residency Lock** | Partial DIY | No | Partial DIY | No (Foreign SaaS) | AWS Regions only | **Native (VN PDP Law / ISO / PCI)** |
| **Post-Quantum Crypto (CNSA 2.0)** | No | No | No | No | No | **Mandatory (ML-KEM + ML-DSA + SLH-DSA)** |
| **Formal Verification (TLA+ / `everystate`)** | No (zombie bug live) | No | No | No | No | **4 TLA+ Specs + Runtime Trace Conformance** |

### 5.2. Sharpened Open-Core vs. Enterprise Packaging

Principle: **Never paywall developer speed, basic multi-org integration, PQC, or formal correctness.** Monetize **Enterprise Governance, Multi-Org Quotas/HA, Regulatory Compliance Automation, Verified Golden Images, and Turnkey Consulting**.

| Capability Area | `acr Core` (Open-Source: Apache-2.0) | `acr Enterprise & Sovereign Edition` (Commercial License) |
| :--- | :--- | :--- |
| **Onboarding & Multi-Org** | `acr hub init`, 1-click GitHub App Manifest (`single-org` or `multi-org` up to N orgs), `acr spoke doctor`, `acr migrate audit`, Forgejo/Gitea. | **Enterprise Multi-Org Governance:** Unlimited orgs, Weighted Fair-Share Quotas, dedicated per-tenant Spoke pools, SSO/OIDC/RBAC, GitHub Enterprise Server + GitLab Self-Managed, Read-Only/Admin Web Console. |
| **Scheduling & HA** | Single-node SQLite WAL Hub, `acr-fsm` (`everystate` TLA+ verified), `ProjectedRamGuard`, PQC mTLS default. | **High-Availability Multi-Hub Cluster** (PostgreSQL / Raft HA), multi-region DC failover, GPU passthrough scheduling. |
| **Virtualization** | `IncusDriver`, `CloudHypervisorDriver`, `DarwinVzDriver` (`<=2` Apple SLA + Linux ARM64 surplus), `FirecrackerDriver`, `KubeDriver`. | **Managed Verified Golden Images** (automated CVE-patched Linux + latest Xcode/Android/Unity images dual-signed with `ML-DSA-87 + SLH-DSA`). |
| **5-Protocol Remote Cache** | Full `acr-cache` (Cache v2 Twirp, Bazel REAPI v2 + Asset API, `sccache` WebDAV diode, RO OCI mirror, `:ro` EROFS seeds, L1 NVMe + single L2 S3). | **P2P Cross-Spoke Cache Clustering**, BYOK/HSM domestic encryption, FinOps Cache Hit & Egress Savings Analytics per org/repo. |
| **Compliance & Sovereignty** | Hardware VM fork isolation, branch/tenant cache anti-poisoning, hash-chained local audit log. | **Data Residency Lock** (geo-fenced egress eBPF/netns), **Cryptographic Ephemeral Shredding**, **In-Flight PII/PAN Log Redactor**, **SLSA Level 3 & 72-Hour ML-DSA Compliance Evidence Packs**. |

#### High-Margin Consulting & Services Engine (Accelerated by `acr migrate audit` + `acr spoke doctor`)
1. **Package 1 — CI/CD Sovereign & FinOps Audit (1–2 Weeks):** Uses `acr migrate audit` + `acr-cache` benchmark probe to deliver quantified ROI + compliance gap report (ISO 27001 / PCI-DSS / VN PDP Law 91/2025/QH15). Fee credited toward Package 2.
2. **Package 2 — Turnkey Sovereign Build Fabric Setup (2–4 Weeks — cut down from 3–6 weeks thanks to 10-minute bootstrap & `doctor`!):** Full bare-metal Linux + Mac mini M4 deployment, domestic S3/Vault/Harbor wiring, multi-org cutover, Compliance Evidence Pack handover.
3. **Package 3 — Annual Enterprise Subscription & Managed Golden Images (ARR):** Per-Spoke licensing, automated CVE/Xcode verified base images, SLA support, and VC Portfolio standardization channel (1 flagship portfolio company -> recommended DevSecOps standard across 10–20 portfolio startups).

---

### 5.3. Updated 12-Month Execution Roadmap (Dogfooding-Driven)

- **Q1 (Months 1–3) — MVP Core, Zero-Friction Setup & Zero-Downtime Dogfooding on `Org-0`:**
  - Deliver `acr-fsm` (TLA+ verified + `tenant_id` + `ProjectedRamGuard`), `acr-crypto` (100% PQC gate), `acr hub init` + **1-click Multi-Org GitHub App Manifest + Auto-Discovery**, **`acr spoke doctor`**, **`IncusDriver` + `CloudHypervisorDriver`**, and **`acr-cache`** (Cache v2 Twirp + Bazel REAPI/Asset + `sccache` WebDAV + RO OCI mirror + `:ro` seeds).
  - Execute 4-week **Strangler Fig cutover** on `Org-0`'s live 4-host Incus cluster (Week 1: parallel `IncusDriver` alongside GARM -> Week 2: route 2 flagship monorepos via new labels + `acr-cache` -> Week 3: `everystate conform` live WAL validation + multi-org test on secondary org -> Week 4: retire GARM).
  - **KPI:** `>= 1,000` live production jobs, `0` zombie slots (eliminating GARM's `pending_delete` class), `< 10 min` fresh org onboarding, matching or beating `Org-0`'s `55s` web / `117s` Rust+DB PR benchmarks.
- **Q2 (Months 4–6) — Apple Silicon `DarwinVzDriver`, Open-Source Launch & 2 Founding Design Partners:**
  - Ship `DarwinVzDriver` (`objc2` + APFS `clonefile < 50ms` + hybrid Linux ARM64 surplus).
  - Public Apache-2.0 launch of `acr Core` backed by anonymized `Org-0` empirical benchmarks + formal verification (`everystate`) + PQC engineering deep dive.
  - Close 2 Founding Design Partners: **Partner 1** (High-Compute Mobile/Game/Product Studio with Mac mini fleet) & **Partner 2** (Regulated FinTech/InsurTech preparing ISO 27001 / PCI-DSS / VN PDP Law audit).
- **Q3 (Months 7–9) — `acr Enterprise & Sovereign Edition` Compliance Suite:**
  - Ship **Data Residency Lock**, eBPF/netns domain egress firewall, **Cryptographic Ephemeral Shredding**, **In-Flight PII/PAN Log Redactor**, **SLSA Level 3 + 72h Forensics Pack**, and Multi-Org Fair-Share Quotas + RBAC.
  - Compress Turnkey Setup consulting playbook to `< 2–3` weeks using `acr migrate audit` and automated golden-image pipelines.
- **Q4 (Months 10–12) — VC Portfolio & Security Auditor Channel Scaling:**
  - Partner with ISO 27001 / PCI-DSS QSA consultancies and VC CTO/CISO networks to standardize `acr` across portfolio companies.
  - **KPI:** `3–5` annual Enterprise ARR contracts + cash-flow positive consulting pipeline.

---

## 6. Impact on `ACR-DEC-001` Open Questions (`Q1`–`Q15`) & New Questions (`Q16`–`Q20`)

Before freezing ADRs and scaffolding the Cargo workspace, here is how the **Enterprise Playbook + `Org-0` Real Engineering Telemetry** updates the original 15 open questions (`docs/spec/09-open-questions.md`) and introduces **5 new critical decisions**:

### 6.1. Re-Evaluated Recommendations for Existing Questions (`Q1`–`Q15`)

| Q# | Topic | Original Recommendation | **Updated Recommendation (Post-Playbook & `Org-0` Telemetry)** |
| :-: | :--- | :--- | :--- |
| **Q1** | Positioning & Business Model | Option A: Pure OSS single-org tool | **Updated -> Open-Core from Day 1:** Keep `acr Core` Apache-2.0 (zero friction), but include clean `tenant_id` / compliance hook points in the data model so `acr Enterprise & Sovereign Edition` plugs in cleanly without a v2 rewrite. |
| **Q2** | MVP Driver & Forge Pair (`v0.1`) | Option A: GitHub Scale Sets + Forgejo + Cloud Hypervisor + DarwinVZ | **Updated -> GitHub Scale Sets (Multi-Org App) + `IncusDriver` + `CloudHypervisorDriver` in `v0.1`; `DarwinVzDriver` + Forgejo in `v0.2` (Q2).** Enables immediate Strangler Fig dogfooding on `Org-0`'s live Incus fleet + strict VM isolation for untrusted/regulated jobs first, then unlocks macOS Mobile/Game ICP in Q2. |
| **Q3** | Management UX | Option A: Strictly CLI + Grafana | **Updated -> CLI (`acr ctl`) + OTel/Grafana PLUS an ephemeral localhost-only HTML bootstrap callback (`acr forge github bootstrap`) in `v0.1`** (mandatory for 1-click GitHub App Manifest flow!); full read-only/admin Web UI remains `v1.0/v1.5` (Enterprise). |
| **Q4** | Hub HA (`v1.0`) | Option A: Single-node SQLite WAL behind `StateStore` trait | **Confirmed (Option A):** SQLite WAL + `StateStore` trait is proven (`5.6 MiB` DB state on `Org-0`), with PostgreSQL/Raft HA cleanly positioned as an Enterprise `v1.5` feature. |
| **Q5** | Resource Profile Mapping | Option A: Declarative TOML label-to-profile | **Confirmed + Enhanced:** Declarative label-to-profile rules PLUS `ProjectedRamGuard` (`safety_floor_mb`) to protect mixed-use hosts from external-process OOMs. |
| **Q6** | Primary Linux MicroVM | Option A: Cloud Hypervisor first | **Confirmed (Option A):** Cloud Hypervisor (`virtiofs` EROFS support!) for Tier 1B hardware isolation, paired with `IncusDriver` (Tier 1A) for high-density trusted internal builds & nested Docker. |
| **Q7** | Egress Filtering Default | Option A: Deny RFC1918/LAN/metadata, allow public HTTPS | **Updated -> Option A default in `acr Core` + Option B (`strict_domestic_residency = true` allowlist + cloud-cache domain blocklist) as configurable per-tenant Enterprise policy.** |
| **Q8** | Control Transport | Option A: gRPC/HTTP2 first, QUIC opt-in `v0.5` | **Confirmed (Option A):** gRPC/H2 traverses corporate firewalls/proxies cleanly (critical for enterprise/bank networks); add QUIC in `v0.5`. |
| **Q9** | macOS Warm Pool | Option A: Pre-cloned APFS `.raw` (`0` active VZ slots) | **Confirmed (Option A):** Preserves full 2-VM Apple SLA capacity while delivering `< 50 ms` clone + fast boot. |
| **Q10** | PQC X.509 vs Dual-Layer | Dual-Layer Crypto-Agile | **Confirmed:** Immediate Hybrid ML-KEM + channel-bound ML-DSA-65 mutual auth with zero `rustls-webpki` fragility. |
| **Q11** | Fork PR Cache & Dedup | Isolated PR namespace (2 GB / 24h) + strict AAD isolation | **Confirmed + Upgraded for Multi-Org:** Strictly per-tenant + per-namespace HKDF AES-256-GCM keys, zero cross-org dedup; plus PR read-only diode on Bazel/WebDAV (`HTTP 401/403` on PR writes). |
| **Q12** | Hub Master KEK | Option A: Local sealed key / `systemd-creds` + `KeyProvider` trait | **Confirmed (Option A):** Ship `systemd-creds` / Keychain / sealed file in `v0.1`, wire HashiCorp Vault / Domestic KMS `KeyProvider` in `v0.5` for FinTech/Enterprise setups. |
| **Q13** | Dead Spoke Auto-Eviction | Option A: `auto_force_reclaim_dead_spokes = true` | **Strongly Confirmed (Option A):** Directly prevents `Org-0`'s real `pending_delete` burst-capacity starvation bug without manual operator intervention. |
| **Q14** | Formal Verification Depth | `everystate` PR gate + optional nightly TLC | **Confirmed:** Keep fast Rust-native `everystate` on every PR; expand `AcrScheduler.tla` and `AcrCacheIsolation.tla` to cover `tenant_id` and `ProjectedRamGuard`. |
| **Q15** | Production Trace Auditing | Yes (`acr verify export-trace`) | **Strongly Confirmed:** Doubles as a high-trust compliance artifact for FinTech/Enterprise auditors. |

---

### 6.2. Five New Critical Decisions Surfaced by This Research (`Q16`–`Q20`)

#### Q16. Multi-Org GitHub App Integration Strategy (Default Mode)
How should `acr` connect to multiple GitHub Organizations for both your own multi-org portfolio and future clients?
- **Option A (Recommended):** Support **both** seamlessly via `acr forge github bootstrap`:
  1. **Multi-Org Public App Manifest + Outbound Auto-Discovery (`GET /app/installations`) + Mandatory Allowlist/Approval Gate** (`acr ctl org approve`) for multi-org teams, agencies, and VC portfolios (`30s` per new org, zero inbound webhooks!).
  2. **Private Single-Org App Manifest (`"public": false`)** & **Multi-App Federation** for regulated clients whose InfoSec demands an isolated, org-owned private App.
- **Option B:** Strictly 1 private GitHub App per org (no `"public": true` auto-discovery; each org runs `acr forge github bootstrap` individually).

#### Q17. Zero-Friction Onboarding Surface & `acr spoke doctor` Scope
To eliminate the multi-day GARM stabilization pain point, how much setup automation should ship in **`v0.1`**?
- **Option A (Recommended):** Ship all three in `v0.1`: (1) `acr hub init` + ephemeral localhost Manifest bootstrap, (2) `acr spoke doctor` (kernel `overlayfs`, loop-file, KVM, firewall/UFW/`DOCKER-USER`, `snap/lxd` preflight), and (3) zero-touch guest env injection (Cache v2, Bazel, `sccache`, CA cert, `git safe.directory`). Defer `acr migrate audit` (Jenkins/GHA repo scanner) to `v0.2`.
- **Option B:** Defer `acr spoke doctor` and localhost Manifest bootstrap to `v0.5`; stay pure TOML/CLI in `v0.1`.

#### Q18. Unified `acr-cache` Scope: 2 Protocols vs. Full 5-Protocol Data Plane
`Org-0`'s `2.4x–6.3x` speedup relied on Bazel REAPI + Remote Asset API + `sccache` WebDAV diode + `:ro` package seeds + RO OCI registry mirror (to avoid `103s–348s` pulls and zero GitHub secrets). Which cache frontends should be part of `acr-cache` (`v0.1–v0.5`)?
- **Option A (Recommended):** Build the **full 5-protocol unified `acr-cache`**:
  - `v0.1` (Dogfooding parity): **GitHub Cache v2 Twirp (`ACTIONS_RESULTS_URL`)** + **Bazel REAPI v2 & Remote Asset API** + **`sccache` HTTP WebDAV Diode** + **`:ro` EROFS/host seed mounting**.
  - `v0.2–v0.5`: **Built-In Read-Only OCI Pull-Through Registry Mirror** (eliminating external HAProxy/nginx registry proxy plumbing!) + L2 encrypted domestic S3 tiering.
- **Option B:** Keep `acr-cache` strictly to GitHub Cache v2 Twirp + Bazel REAPI v2; leave `sccache` WebDAV, OCI registry mirroring, and `:ro` seeds as external host services.

#### Q19. Nested Docker / Testcontainers Strategy on Linux (`IncusDriver` vs. `CloudHypervisorDriver`)
Since `44%` of `Org-0`'s repositories require Docker/Testcontainers inside CI jobs:
- **Option A (Recommended):** Ship **both `IncusDriver`** (co-primary for trusted internal orgs needing instant Strangler Fig migration, shared-RAM density, and native nested `containerd-snapshotter` `overlayfs`) **and `CloudHypervisorDriver`** (mandatory for untrusted fork PRs, multi-tenant shared Spokes, and regulated FinTech/PCI-DSS builds — running rootless/private `dockerd` inside the microVM) in **`v0.1`**.
- **Option B:** Build **`IncusDriver` ONLY** in `v0.1` (fastest path to replace GARM at `Org-0` in weeks), then add `CloudHypervisorDriver` in `v0.2` before public OSS launch.
- **Option C:** Build **`CloudHypervisorDriver` ONLY** in `v0.1` (accepting higher RAM footprint / virtio-balloon tuning and skipping direct Incus compatibility).

#### Q20. Multi-Tenant & Sovereign Compliance Hooks in `v0.1` Core Schema
Should `tenant_id` (organization isolation, per-tenant cache encryption context, residency flags) be baked into `acr-fsm` (`AcrScheduler.tla`), `acr-store` SQLite DDL, and `PqcLeaseClaimsV1` from **`v0.1`**, even if Enterprise compliance modules (PII log redactor, eBPF domain firewall, SLSA L3 pack) ship in Q3?
- **Option A (Recommended):** **Yes — bake `tenant_id` and `residency_mode` into `v0.1` core schema, `PqcLeaseClaimsV1`, and TLA+ specs.** Adding 2 fields early costs almost zero complexity and prevents a painful schema/protocol/TLA+ breaking rewrite when onboarding multiple GitHub orgs or launching Enterprise compliance in Q3.
- **Option B:** Keep `v0.1` single-tenant and refactor `acr-fsm`, `acr-store`, and PQC token claims later in `v1.0`.
