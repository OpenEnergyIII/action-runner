# SRS — AI-Agent Policy Mediation & OpenShell Layer (`v0.2.0`)

> **Doc ID:** `ACR-SRS-POL-002`  
> **Status:** Active (`v0.2.0` Target)  
> **Scope:** Host-side L7 egress policy enforcement, zero-secret-in-sandbox credential mediation (`packages/acr_policy` + `packages/acr_net/policy_proxy.blood`), fail-closed `proxy_only` `nftables` fencing, and first-class `OpenShellDriver` policy compilation.

---

## 1. Problem Statement & Threat Model

In `v0.1.0`, `action-runner` (`acr`) enforces strong **L3/L4 isolation**: hardware microVMs (`firecracker`, `darwin_vz`) isolate the host kernel, and `acr egress-fence` drops RFC1918, Tailscale CGNAT (`100.64.0.0/10`), cloud metadata (`169.254.0.0/16`), and lateral bridge traffic.

When CI runs **autonomous AI coding, review, or ops agents**, L3/L4 isolation alone is insufficient:
1. **Public `:443` Exfiltration:** An agent injected via malicious PR diffs, issue text, or dependency metadata can exfiltrate credentials or private source code over allowed public HTTPS to attacker domains.
2. **Raw Secret Exposure in Guest Env:** Passing real `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, or `GITHUB_TOKEN` values inside the guest lets any sub-process read, encode, and leak them.
3. **Path-Traversal & Authority Spoofing:** Naive URL prefix checks are bypassed by `..`, `%2e%2e`, `//`, `user@host`, or CRLF injection.
4. **Post-Fence / Cross-Lease Replay:** A zombie sandbox surviving a network partition or crash must never obtain host-injected credentials after lease revocation (`t >= 30s` self-fence / `t >= 45s` force-reclaim), nor use placeholders belonging to another lease.
5. **Upstream Secret Reflection:** An echo endpoint or misconfigured API reflecting request headers must not leak real secret bytes back into the sandbox.
6. **YAML Policy Injection:** Malicious `job_id`, endpoint, or filesystem rule values must never inject arbitrary YAML keys (`defaultAction: allow`, `directNic: true`) into generated `openshell.io/v1alpha1` policy manifests.

---

## 2. Two-Mode Opt-In Architecture

Normal deterministic CI builds (`cargo test`, `bun test`, Docker builds) do **not** enable `[agent_policy]` and keep **zero overhead**. Workflows running AI agents opt into one of two modes:

```mermaid
flowchart LR
    subgraph Sandbox["Isolated Guest Sandbox (Firecracker / DarwinVz / OCI / OpenShell)"]
        A["AI Agent Process\n(Holds ONLY placeholder tokens:\nacr_ph_<job>_g<gen>_<VAR>)"]
    end

    subgraph Fence["nftables proxy_only Fence"]
        F["DROP direct :80/:443, RFC1918, CGNAT, metadata\nALLOW ONLY Host Supervisor IP:Port"]
    end

    subgraph Host["Host-Side Mediation Layer"]
        P["Mode A: Native Blood Policy Proxy\n(packages/acr_policy + acr_net/policy_proxy)\n1. Parse & normalize target URL\n2. Fail-closed L7 rule evaluation\n3. Exfil scan (headers/query/path/body)\n4. Swap placeholder -> real secret\n5. Redact upstream response & audit"]
        O["Mode B: OpenShellDriver\n(openshell.io/v1alpha1 YAML compiler\n+ CNCF openshell supervisor)"]
    end

    subgraph Upstreams["Approved External APIs"]
        U1["api.anthropic.com / api.openai.com"]
        U2["api.github.com"]
    end

    A --> F
    F --> P
    A -. "driver = openshell" .-> O
    P -- "Real Secret Injected\nin Host Memory Only" --> U1
    P -- "Real Secret Injected\nin Host Memory Only" --> U2
    O --> U1
```

### 2.1 Mode A — Native Blood `acr_policy` + Host L7 Mediation Proxy
- **`packages/acr_policy` (`caps: []` Sans-I/O pure crate):**
  - Zero I/O, zero network, zero clock, zero RNG — enforced at compile time by `caps: []` in `packages/acr_policy/package.blood`.
  - Parses and validates declarative TOML policy (`AgentPolicy`), normalizes URLs/paths, evaluates L7 egress rules, mints/revokes lease-bound secret placeholders, detects placeholder exfiltration across headers/query/path/body, swaps placeholders for real credentials strictly for authorized `(host, method, path, header)`, redacts real secret occurrences from upstream responses, and compiles strict `openshell.io/v1alpha1` YAML.
- **`packages/acr_net/policy_proxy.blood` (Live Host-Side Supervisor):**
  - Pure Blood HTTP/1.1 L7 mediation server on `http.Reactor` + `http.ConnHandler` + `http.Client` (zero 3rd-party dependencies).
  - Accepts sandbox HTTP requests carrying an absolute target URL (`http://host:port/path` or `https://host/path`) or `X-ACR-Target-URL` header, validates the active `LeasePolicySession`, invokes `acr_policy.mediate_http_request(...)`, returns `403 Forbidden` with structured JSON receipt on any denial/exfiltration attempt, forwards allowed requests with host-injected credentials, redacts any echoed secret from the upstream response, and appends structured JSONL audit records (guaranteed zero raw secret bytes).
- **`acr egress-fence --proxy-only --proxy-endpoint <ip:port>`:**
  - Extends `EgressFence` with `proxy_only: bool` and `proxy_endpoint: str`. When `proxy_only = true`, the rendered `nftables` forward chain allows ONLY `proxy_endpoint` (plus explicit allowlist) and drops ALL other outbound bridge traffic (`iifname "<bridge>" drop`) — closing the direct public `:443` bypass.

### 2.2 Mode B — First-Class `OpenShellDriver`
- Uses `acr_policy.compile_openshell_policy_yaml(policy, spec)` to generate a complete, YAML-injection-safe `openshell.io/v1alpha1` `SandboxPolicy` containing:
  - `network.directNic: false`, `network.defaultAction: deny`, RFC1918/CGNAT/metadata drops, and explicit `l7Rules` (`hosts`, `methods`, `pathPrefixes`, `ports`).
  - `credentials.placeholders` binding each `envVar` placeholder prefix to exact `allowedHosts`, `allowedPathPrefixes`, and `injectHeader` (host-side injection, never raw secrets in container env).
  - `filesystem` rules (`readOnlyRootfs`, `allowRead`, `allowWrite`, `denyPaths`, `secretMounts`).
- Validates policy invariants **before** invoking `openshell sandbox create`; refuses launch if policy validation fails or raw secrets appear in sandbox env.
- Configurable via `acr.toml` (`[sandbox]` `openshell_binary`, `[agent_policy]` `policy_file`) and CLI (`acr spoke --driver openshell --policy-file <path>`).

---

## 3. Declarative Policy Schema (`acr-policy.toml`)

```toml
[policy]
name = "ai-pr-reviewer"
default_action = "deny"
require_proxy_only_egress = true
redact_response_secrets = true

[[policy.egress]]
id = "anthropic-messages"
action = "allow"
hosts = ["api.anthropic.com"]
ports = [443]
methods = ["POST"]
path_prefixes = ["/v1/messages"]
allow_private_destinations = false

[[policy.egress]]
id = "github-pr-read"
action = "allow"
hosts = ["api.github.com"]
ports = [443]
methods = ["GET"]
path_prefixes = ["/repos/example-org/example-repo/pulls"]
allow_private_destinations = false

[[policy.secrets]]
env_var = "ANTHROPIC_API_KEY"
inject_header = "x-api-key"
inject_scheme = ""
allowed_hosts = ["api.anthropic.com"]
allowed_path_prefixes = ["/v1/messages"]

[[policy.secrets]]
env_var = "GITHUB_TOKEN"
inject_header = "Authorization"
inject_scheme = "Bearer "
allowed_hosts = ["api.github.com"]
allowed_path_prefixes = ["/repos/example-org/example-repo/"]

[policy.filesystem]
read_only_rootfs = true
allow_read = ["/workspace", "/usr", "/lib", "/bin"]
allow_write = ["/workspace", "/tmp"]
deny_paths = ["/etc/shadow", "/root/.ssh", "/proc/kcore"]
```

### Mandatory Fail-Closed Validation Rules (`AgentPolicy.validate`)
1. `default_action` MUST be `"deny"` (any other value fails validation).
2. Every `[[policy.egress]]` rule MUST specify non-empty `id`, non-empty `hosts`, non-empty `methods`, and valid path prefixes starting with `/`.
3. Every `[[policy.secrets]]` binding MUST specify non-empty `env_var`, `inject_header`, non-empty `allowed_hosts`, and non-empty `allowed_path_prefixes`.
4. **No Wildcard Secret Hosts:** No entry in `secret.allowed_hosts` may contain `*` or empty hostnames.
5. **No Private-Destination Wildcards:** Any rule with `allow_private_destinations = true` MUST list explicit literal hosts (never `*` or `*.suffix`).
6. **No Duplicate Secret `env_var` Names** and no control characters/CRLF in any host, header, or path rule.

---

## 4. Formal Security Invariants (`P1`–`P7`)

| ID | Invariant | Enforced By | Formally Verified By |
| :--- | :--- | :--- | :--- |
| **P1** | **`SandboxNeverHoldsRawSecret`**: Sandbox env receives only opaque `acr_ph_<job>_g<gen>_<VAR>` placeholders; raw secrets live strictly in host `LeasePolicySession` memory. | `acr_policy.mint_lease_session`, `OpenShellDriver` | `AcrAgentPolicy.tla` + `mutant-raw-secret-in-env.cfg` + `pkg/verify` |
| **P2** | **`NoSecretSentToUnauthorizedHost`**: A real secret is substituted ONLY if `(host, port, method, normalized_path)` matches an `Allow` rule AND matches the secret's exact `allowed_hosts` + `allowed_path_prefixes` + `inject_header`. | `acr_policy.mediate_http_request` | `AcrAgentPolicy.tla` + `mutant-wildcard-secret-host.cfg` + Fuzz |
| **P3** | **`NoSecretExfilViaLeakChannel`**: If any active placeholder appears in the URL path, query string, request body, or a non-authorized header, mediation hard-denies with `SecretExfilBlocked` (`403`). | `acr_policy.mediate_http_request` | `pkg/verify` + Fuzz + Sim + E2E |
| **P4** | **`NoSecretLeakAfterLeaseRevocation`**: Once a lease completes, cancels, or self-fences (`revoke_lease(job_id, generation)`), all placeholders are invalidated and every subsequent request returns `RevokedLeaseDenied` (`403`). | `LeasePolicySession.revoke_lease` | `AcrAgentPolicy.tla` + `mutant-skip-revocation-check.cfg` + Sim |
| **P5** | **`NoCrossLeaseSecretSubstitution`**: Placeholders are bound to `(job_id, generation)`; lease A's placeholder cannot trigger lease B's secret or survive generation rollover. | `LeasePolicySession` + `acr_policy` | `AcrAgentPolicy.tla` + `pkg/verify` + Sim |
| **P6** | **`DefaultDenyUnmatchedEgress`**: Unmatched requests, malformed/spoofed URLs (`user@host`, `..`, `%2e%2e`, private IPs when disallowed), and direct guest egress are always denied. | `acr_policy.evaluate_egress` + `nftables proxy_only` | `AcrAgentPolicy.tla` + `mutant-allow-direct-egress.cfg` + Fuzz |
| **P7** | **`NoResponseSecretReflection` & `NoYamlPolicyInjection`**: Upstream responses echoing any real secret are redacted to `[REDACTED:ACR_SECRET]`; compiled OpenShell YAML escapes/rejects control characters and always locks `directNic: false` + `defaultAction: deny`. | `acr_policy.redact_response_bytes`, `compile_openshell_policy_yaml` | Fuzz + Unit + E2E |

---

## 5. CLI & Config Integration

### 5.1 New CLI Subcommands (`acr policy`)
- `acr policy validate --file <policy.toml>` — parses and validates fail-closed policy invariants (`exit 0` valid, `exit 1` violation).
- `acr policy test --file <policy.toml> --method <M> --url <URL> [--secret <ENV_VAR>] [--json]` — dry-run evaluates an L7 request against the policy and prints `ALLOW` / `DENY`, matched rule ID, normalized host/path, and whether secret injection is authorized.
- `acr policy compile-openshell --file <policy.toml> --job <id> [--gen <n>] [--cache-url <url>]` — compiles `AgentPolicy` into strict `openshell.io/v1alpha1` YAML on stdout.
- `acr policy proxy --file <policy.toml> --listen <host:port> --job <id> [--gen <n>] [--secret-env NAME=VALUE ...] [--secret-from-env NAME ...] [--audit-log <path>] [--max-requests <n>]` — runs the live host-side Blood L7 secret-mediation proxy, printing minted placeholder env vars (never real secrets) and mediating live HTTP requests until cancelled or `--max-requests` reached.

### 5.2 Extended Existing Commands & `acr.toml`
- `acr egress-fence --bridge <iface> [--allow <cidr>] [--proxy-only --proxy-endpoint <ip:port>]`
- `acr spoke ... [--policy-file <path>] [--openshell-bin <path>]`
- `[agent_policy]` table in `acr.toml`:
  - `enabled = false` (default — zero overhead on standard CI)
  - `mode = "native_proxy"` (`"native_proxy"` | `"openshell"`)
  - `policy_file = ""`
  - `proxy_listen = "127.0.0.1:18080"`
  - `openshell_binary = "openshell"`
  - `audit_log_path = ""`
