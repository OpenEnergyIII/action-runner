import { afterEach, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import {
  REPO_ROOT,
  cleanupE2e,
  createTempDir,
  runAcr,
} from "./helpers/acr-proc";

afterEach(async () => {
  await cleanupE2e();
});

describe("Outside-In CLI: doctor, verify, up, pki, and egress-fence", () => {
  test("acr --version and --help print release metadata and usage", async () => {
    const ver = await runAcr(["--version"]);
    expect(ver.exitCode).toBe(0);
    expect(ver.stdout).toContain("acr 0.1.0");
    expect(ver.stdout).toContain("Blood + AWS-LC");

    const help = await runAcr(["--help"]);
    expect(help.exitCode).toBe(0);
    expect(help.stdout).toContain("USAGE:");
    expect(help.stdout).toContain("acr doctor");
    expect(help.stdout).toContain("acr verify");
    expect(help.stdout).toContain("acr hub");
    expect(help.stdout).toContain("acr spoke");
    expect(help.stdout).toContain("acr ctl");
    expect(help.stdout).toContain("acr pki");
    expect(help.stdout).toContain("acr egress-fence");
  });

  test("acr doctor and acr doctor --json inspect the local host", async () => {
    const human = await runAcr(["doctor"]);
    expect(human.exitCode).toBe(0);
    expect(human.stdout).toContain("acr doctor (0.1.0)");
    expect(human.stdout).toContain("Host OS / Arch");
    expect(human.stdout).toContain("Recommended driver");

    const jsonRes = await runAcr(["doctor", "--json"]);
    expect(jsonRes.exitCode).toBe(0);
    const probe = JSON.parse(jsonRes.stdout) as {
      host_os: string;
      arch: string;
      has_kvm: boolean;
      has_apple_virtualization: boolean;
      has_docker: boolean;
    };
    expect(["Darwin", "Linux"]).toContain(probe.host_os);
    expect(["Aarch64", "X86_64"]).toContain(probe.arch);
    expect(typeof probe.has_kvm).toBe("boolean");
    expect(typeof probe.has_apple_virtualization).toBe("boolean");
    expect(typeof probe.has_docker).toBe("boolean");
  });

  test("acr verify runs built-in scheduler invariants, SQLite WAL, and Ed25519 self-checks", async () => {
    const res = await runAcr(["verify"]);
    expect(res.exitCode).toBe(0);
    expect(res.stdout).toContain("OK:");
    expect(res.stdout).toContain("0 violations");
    expect(res.stdout).toContain("bsqlite WAL ok");
    expect(res.stdout).toContain("Ed25519 sign+verify ok");
  });

  test("acr up --config config/acr-solo.example.toml --dry-run validates canonical solo config", async () => {
    const soloCfg = path.join(REPO_ROOT, "config", "acr-solo.example.toml");
    const res = await runAcr(["up", "--config", soloCfg, "--dry-run"]);
    expect(res.exitCode).toBe(0);
    expect(res.stdout).toContain("acr up (solo) initialized");
    expect(res.stdout).toContain("dry-run complete: config valid");
  });

  test("acr pki init + issue-join-token + verify-token accepts valid tokens and rejects tampered claims or signatures", async () => {
    const tmp = createTempDir("acr-e2e-pki-");
    const pkiDir = path.join(tmp, "pki");

    const initRes = await runAcr(["pki", "init", "--out-dir", pkiDir]);
    expect(initRes.exitCode).toBe(0);
    expect(initRes.stdout).toContain("acr pki initialized");

    const keyPath = path.join(pkiDir, "hub.key");
    const pubPath = path.join(pkiDir, "hub.pub.json");
    expect(fs.existsSync(keyPath)).toBe(true);
    expect(fs.existsSync(pubPath)).toBe(true);

    // Verify private seed file has strict 0600 permissions on POSIX
    const keyStat = fs.statSync(keyPath);
    expect(keyStat.mode & 0o777).toBe(0o600);

    const issueRes = await runAcr([
      "pki",
      "issue-join-token",
      "--key",
      keyPath,
      "--cluster",
      "e2e-pki-cluster",
      "--spoke",
      "spoke-01",
      "--ttl",
      "600",
    ]);
    expect(issueRes.exitCode).toBe(0);

    const validTokenJson = issueRes.stdout.trim();
    const parsedToken = JSON.parse(validTokenJson) as {
      claims: {
        version: number;
        cluster_id: string;
        spoke_id: string;
        nonce: string;
      };
      alg_id: string;
      signature_hex: string;
    };
    expect(parsedToken.claims.cluster_id).toBe("e2e-pki-cluster");
    expect(parsedToken.claims.spoke_id).toBe("spoke-01");
    expect(parsedToken.signature_hex.length).toBe(128);

    const validTokenFile = path.join(tmp, "valid-join-token.json");
    fs.writeFileSync(validTokenFile, validTokenJson, { mode: 0o600 });

    // 1. Untampered token verifies with exit code 0
    const verifyOk = await runAcr([
      "pki",
      "verify-token",
      "--pub",
      pubPath,
      "--token",
      validTokenFile,
    ]);
    expect(verifyOk.exitCode).toBe(0);
    expect(verifyOk.stdout.trim()).toBe("OK");

    // 2. Tampered claims JSON (privilege escalation to spoke-02) MUST fail with exit code 1
    const tamperedClaims = {
      ...parsedToken,
      claims: {
        ...parsedToken.claims,
        spoke_id: "spoke-02-unauthorized",
      },
    };
    const tamperedClaimsFile = path.join(tmp, "tampered-claims.json");
    fs.writeFileSync(tamperedClaimsFile, JSON.stringify(tamperedClaims));

    const verifyBadClaims = await runAcr([
      "pki",
      "verify-token",
      "--pub",
      pubPath,
      "--token",
      tamperedClaimsFile,
    ]);
    expect(verifyBadClaims.exitCode).toBe(1);
    expect(verifyBadClaims.stdout.trim()).toBe("INVALID");

    // 3. Tampered Ed25519 signature MUST fail with exit code 1
    const firstChar = parsedToken.signature_hex[0] === "a" ? "b" : "a";
    const tamperedSig = {
      ...parsedToken,
      signature_hex: firstChar + parsedToken.signature_hex.slice(1),
    };
    const tamperedSigFile = path.join(tmp, "tampered-sig.json");
    fs.writeFileSync(tamperedSigFile, JSON.stringify(tamperedSig));

    const verifyBadSig = await runAcr([
      "pki",
      "verify-token",
      "--pub",
      pubPath,
      "--token",
      tamperedSigFile,
    ]);
    expect(verifyBadSig.exitCode).toBe(1);
    expect(verifyBadSig.stdout.trim()).toBe("INVALID");
  });

  test("acr egress-fence renders allowlisted endpoint before RFC1918, metadata, and Tailscale drop rules", async () => {
    const res = await runAcr([
      "egress-fence",
      "--bridge",
      "acrci0",
      "--allow",
      "192.168.10.2",
    ]);
    expect(res.exitCode).toBe(0);

    const nft = res.stdout;
    expect(nft).toContain("table inet acr_egress");

    const allowRule = 'iifname "acrci0" ip daddr 192.168.10.2 accept';
    const metadataDrop = 'iifname "acrci0" ip daddr 169.254.0.0/16 drop';
    const rfc1918Drop =
      'iifname "acrci0" ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 } drop';
    const ipv6UlaDrop = 'iifname "acrci0" ip6 daddr fc00::/7 drop';
    const tailscaleDrop = 'iifname "acrci0" ip daddr 100.64.0.0/10 drop';
    const lateralDrop = 'iifname "acrci0" oifname "acrci0" drop';

    expect(nft).toContain(allowRule);
    expect(nft).toContain(metadataDrop);
    expect(nft).toContain(rfc1918Drop);
    expect(nft).toContain(ipv6UlaDrop);
    expect(nft).toContain(tailscaleDrop);
    expect(nft).toContain(lateralDrop);

    // Explicit allowlist rule MUST be evaluated prior to the broad RFC1918 drop rule
    expect(nft.indexOf(allowRule)).toBeLessThan(nft.indexOf(rfc1918Drop));
  });
});
