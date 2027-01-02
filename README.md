# Action-Runner (`acr`) `v0.2.0`

Self-hosted GitHub Actions runners for 1 to N home servers, Mac minis, bare metal, or Kubernetes—packaged as one zero-dependency native binary written in [Blood](https://github.com/anomalyco/blood).

## Why `acr`?

- **No public ports, no extra web UI:** GitHub is your console via outbound Runner Scale Sets.
- **Works on any private network:** Connects over local LAN, Tailscale, or Cloudflare One using outbound TLS 1.3 and `5s` heartbeats.
- **Fast native sandboxes:** Auto-picks `darwin_vz` on Apple Silicon (up to 2 macOS VMs + Linux ARM64 overflow) and `firecracker`, `oci`, `incus`, `systemd_nspawn`, or `openshell` on Linux, with LAN egress blocked by default.
- **Safe for AI coding agents (opt-in):** Sandboxes only see opaque placeholder tokens (`acr_ph_...`). A host-side L7 proxy (`acr policy proxy`) or `OpenShell` injects real API keys strictly for allowlisted endpoints and redacts echoed secrets.
- **Formally verified & easy to deploy:** Core scheduling, fencing, and policy rules are proven with TLA+ and `pkg/verify`. Deploy via binary, Docker, Ansible, OpenTofu/Terraform, Pulumi, or Kubernetes.

---

## Architecture

```mermaid
flowchart TB
    GH["GitHub Actions / Forgejo\n(Console & Runner Scale Sets API)"]

    subgraph Control["Control Plane (acr hub)"]
        HUB["Hub Scheduler + Ed25519 PKI\nSQLite WAL · Zero Split-Brain"]
    end

    GH <-->|"Outbound HTTPS\n(0 inbound ports)"| HUB

    subgraph Workers["Worker Nodes — LAN / Tailscale / Cloudflare One (Outbound 5s Heartbeat)"]
        MAC["Mac mini (acr spoke)\ndarwin_vz (<=2 macOS + Linux ARM64)"]
        LIN["Linux Server (acr spoke)\nfirecracker / oci / openshell"]
    end

    HUB <-->|"Signed Leases &\n30s Self-Fence"| MAC
    HUB <-->|"Signed Leases &\n30s Self-Fence"| LIN

    subgraph AgentLayer["Opt-In AI-Agent Policy Layer (v0.2.0)"]
        SB["Isolated Sandbox\n(Placeholders only: acr_ph_...)"]
        FENCE["nftables --proxy-only\n(Drops direct :80/:443 & LAN)"]
        PROXY["Host L7 Policy Proxy / OpenShell\n(Host-side secret swap & redaction)"]
        API["Allowlisted APIs\n(Anthropic / OpenAI / GitHub)"]

        SB --> FENCE --> PROXY -->|"Real secret injected\nin host memory only"| API
    end

    LIN -. "Optional [agent_policy]" .-> SB
```

> Single machine? Run `acr up` (Solo mode) to combine Hub and Spoke in one process.

---

## Quickstart

### Install (`linux-x64`, `linux-arm64`, `macos-arm64`)
```sh
curl -fsSL https://raw.githubusercontent.com/OpenEnergyIII/action-runner/main/install.sh | sh
acr doctor
acr verify
```

### Docker (`linux/amd64`, `linux/arm64`)
```sh
docker run --rm ghcr.io/openenergyiii/action-runner:0.2.0 verify
```

### Opt-In AI-Agent Policy (`v0.2.0`)
```sh
# Validate and test an L7 + secret policy
acr policy validate --file config/acr-agent-policy.example.toml
acr policy test --file config/acr-agent-policy.example.toml \
  --method POST --url https://api.anthropic.com/v1/messages --secret ANTHROPIC_API_KEY

# Run host-side secret-mediation proxy (or use --driver openshell on acr spoke)
ANTHROPIC_API_KEY=sk-... acr policy proxy \
  --file config/acr-agent-policy.example.toml \
  --listen 127.0.0.1:18080 --job ai-1 --gen 1 --secret-from-env ANTHROPIC_API_KEY
```

### Build & Test from Source (Blood `v0.0.30`)
```sh
blood check && blood test && blood lint
bash tests/tla/check.sh && bash tests/fuzz/run.sh && bash tests/sim/run.sh
blood build acr_cli.main -o .build/acr && bun test tests/e2e/
```

---

## Explore Further

| Where | What's Inside |
| :--- | :--- |
| [config/](./config/) | Ready-to-use `acr-solo`, `acr-hub`, `acr-spoke`, and `acr-agent-policy` TOML templates |
| [deploy/](./deploy/) | Docker, Ansible, OpenTofu/Terraform, Pulumi, and Kubernetes manifests |
| [docs/specs/README.md](./docs/specs/README.md) | Full architecture, networking, security, AI-agent policy, and formal verification specs |
| [CHANGELOG.md](./CHANGELOG.md) | Release notes (`v0.2.0`, `v0.1.0`) |
| [AGENTS.md](./AGENTS.md) & [tests/AGENTS.md](./tests/AGENTS.md) | AI agent guide: package boundaries, invariants, SHA-256 Git setup, and test/PR gates |
