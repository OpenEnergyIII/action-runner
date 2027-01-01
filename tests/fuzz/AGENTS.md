# Fuzz Testing Guide (`tests/fuzz/`)

Property-based shrinking fuzzers live in `packages/acr_fuzz` and execute via Blood's built-in `blood test --trials` engine. The machine-readable manifest is [targets.json](./targets.json).

## Targets

- `toml_config_parser` — malformed, truncated, and adversarial `acr.toml` inputs against `acr_config.parse_toml`
- `wire_json_decode` — arbitrary JSON and mutated control-plane frames against `acr_net` decoders
- `scaleset_json_decode` — GitHub Runner Scale Set payloads and fork-detection edge cases
- `token_verify_tamper` — bit-flipped, expired, revoked, and cross-spoke capability tokens
- `cache_namespace_policy` — branch/PR/fork cache isolation invariants ensuring forks never write protected namespaces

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

- Place minimal TOML seeds under `corpus/toml/` and JSON seeds under `corpus/json/`.
- Never add real secrets, tokens, internal hostnames, or local user paths to any corpus file.
