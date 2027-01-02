# Fuzz Testing Guide (`tests/fuzz/`)

Property-based shrinking fuzzers live in `packages/acr_fuzz` and execute via Blood's built-in `blood test --trials` engine (`11` total tests: `8` property fuzzers + `3` corpus replay tests). The machine-readable manifest is [targets.json](./targets.json).

## Targets (8)

- `toml_config_parser` — malformed, truncated, and adversarial `acr.toml` inputs against `acr_config.parse_toml`
- `wire_json_decode` — arbitrary JSON and mutated control-plane frames against `acr_net` decoders
- `scaleset_json_decode` — GitHub Runner Scale Set payloads and fork-detection edge cases
- `token_verify_tamper` — bit-flipped, expired, revoked, and cross-spoke capability tokens
- `cache_namespace_policy` — branch/PR/fork cache isolation invariants ensuring forks never write protected namespaces
- `agent_policy_toml_parser` — fail-closed `acr_policy.parse_policy_toml` invariants (`default_action == .Deny`, no wildcard secret hosts, no duplicate env vars)
- `policy_url_and_mediation` — URL spoofing (`@`, `..`, `%2e%2e`, private/metadata/CGNAT IPs), header/body/query exfiltration channels, cross-lease replay, lease revocation, and response secret redaction
- `openshell_yaml_compiler` — multi-byte UTF-8 and YAML-injection fuzzing on `acr_policy.compile_openshell_policy_yaml` ensuring `directNic: false`, `defaultAction: deny`, and `rawSecretsInSandbox: false` always hold

## Running

```sh
bash tests/fuzz/run.sh
```

Override trial count with `ACR_FUZZ_TRIALS`:

```sh
ACR_FUZZ_TRIALS=1024 bash tests/fuzz/run.sh
```

## Reproducing Failures

When a trial fails, Blood prints a deterministic seed or replay token:

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood test packages/acr_fuzz --seed <SEED>
blood test packages/acr_fuzz --replay <TOKEN>
```

## Seed Corpus Rules

- Place minimal seeds under `corpus/toml/`, `corpus/json/`, and `corpus/policy/`.
- Never add real secrets, tokens, internal hostnames, or local user paths to any corpus file.
