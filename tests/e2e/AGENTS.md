# Outside-In Black-Box E2E Suite (`tests/e2e/`)

This suite exercises the **real compiled `acr` (`v0.2.0`) release binary** from the outside as an opaque OS process — no internal Blood modules or functions are mocked.

## Running

Build the release binary first, then run Bun's test runner (`16` tests across `5` files):

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood build acr_cli.main -o .build/acr
bun test tests/e2e/
```

To test a custom binary location (for example, a release archive artifact in CI), set `ACR_BIN`:

```sh
ACR_BIN=/path/to/acr bun test tests/e2e/
```

## Layout

| File | Responsibility |
| :--- | :--- |
| `helpers/acr-proc.ts` | Resolves `ACR_BIN` (default `<repo>/.build/acr`), spawns one-shot `acr` CLI commands and background `acr hub` / `acr spoke` daemons in isolated temp dirs, and tears down all child processes and directories in `afterEach` |
| `helpers/mock-github.ts` | Local `Bun.serve` (`127.0.0.1:0`) implementing the GitHub Actions Runner Scale Sets HTTP API (`sessions`, `messages`, `DELETE messages/:id`, `generate-jitconfig`) |
| `doctor-and-verify.test.ts` | CLI surface: `--version` (`0.2.0`), `--help` (incl. `acr policy`), `doctor --json`, `verify`, `up --dry-run`, `pki` Ed25519 lifecycle + tamper rejection, `egress-fence` nftables output |
| `hub-spoke-lifecycle.test.ts` | End-to-end job execution over live TCP: direct `acr ctl enqueue` flow and full Mock GitHub Scale Set poll + JIT mint + message ACK + signed lease execution + ephemeral workspace cleanup |
| `crash-and-fencing.test.ts` | `SIGKILL` Hub mid-lease + SQLite WAL zero-split-brain recovery (`spokes_online: 0`, preserved `next_generation`) and operator `acr ctl` `drain`/`cancel`/`undrain`/`evict` lifecycle |
| `security-and-egress.test.ts` | Untrusted fork PR hardware-isolation enforcement (`--strict-vm false` refuses fork jobs; `--strict-vm true` executes them) and invalid TOML / fencing config rejection |
| `agent-policy.test.ts` | `acr policy validate/test/compile-openshell` CLI contracts, `acr egress-fence --proxy-only`, live `.build/acr policy proxy` secret injection/exfil blocking/upstream echo redaction/`/_acr/revoke`/JSONL audit, and live `acr spoke --driver openshell` untrusted fork PR lifecycle with mock `openshell` CLI |

## Rules

1. **Always spawn the real binary.** Every test must execute `.build/acr` via `helpers/acr-proc.ts`.
2. **Ephemeral ports & isolated temp directories only.** Bind Hub, `acr policy proxy`, and mock servers on `127.0.0.1:0` and store all SQLite databases, keys, policies, audit logs, tokens, and `work_root` directories inside per-test `mkdtemp` directories.
3. **Zero leaked processes.** Register every background daemon (`acr hub`, `acr spoke`, `acr policy proxy`) and server with the test harness so `afterEach` reliably terminates child processes and removes temporary files even on assertion failures.
4. **Synthetic fixtures only.** Use generic placeholder domains (`example.com`, `example.invalid`, `example-org`) and synthetic test tokens — never real credentials or internal hostnames.
