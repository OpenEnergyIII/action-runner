// Outside-in black-box E2E tests for AI-agent L7 policy CLI, nftables proxy-only fence, live secret mediation proxy, and OpenShellDriver lifecycle.
import { afterEach, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import type { Subprocess } from "bun";

import {
  REPO_ROOT,
  cleanupE2e,
  createTempDir,
  ctlStatus,
  initClusterPki,
  issueJoinToken,
  onE2eCleanup,
  resolveAcrBin,
  runAcr,
  startAcrHub,
  startAcrSpoke,
} from "./helpers/acr-proc";

const EXAMPLE_POLICY_PATH = path.join(
  REPO_ROOT,
  "config",
  "acr-agent-policy.example.toml",
);

const SYNTHETIC_SECRET = "sk-real-e2e-secret-987654";
const REDACTED_MARKER = "[REDACTED:ACR_SECRET]";
const PROXY_ENDPOINT = "169.254.1.1:18080";
const PROXY_JOB_ID = "job-e2e-proxy";
const OPENSHELL_JOB_ID = "job-openshell-fork-01";
const HTTP_OK = 200;
const HTTP_FORBIDDEN = 403;
const ENFORCE_DENIED_EXIT = 3;
const USAGE_ERROR_EXIT = 2;
const EXPECTED_AUDIT_EVENTS = 7;
const SPOKE_EXIT_TIMEOUT_MS = 10_000;

const PROXY_STARTUP = {
  pollIntervalMs: 20,
  maxAttempts: 400,
  stopGraceMs: 1200,
} as const;

type PolicyTestOutput = {
  readonly allowed: boolean;
  readonly kind: string;
  readonly matched_rule_id: string;
  readonly host: string;
  readonly port: number;
  readonly normalized_path: string;
  readonly secret_var: string;
  readonly secret_authorized: boolean;
  readonly reason: string;
};

type ProxyDeniedOutput = {
  readonly ok: boolean;
  readonly outcome: string;
  readonly reason: string;
};

type AuditRecord = {
  readonly seq: number;
  readonly job_id: string;
  readonly generation: number;
  readonly outcome: string;
};

type RecordedUpstreamRequest = {
  readonly method: string;
  readonly pathname: string;
  readonly search: string;
  readonly headers: Record<string, string>;
  readonly body: string;
};

type MockUpstreamServer = {
  readonly port: number;
  readonly baseUrl: string;
  readonly requests: RecordedUpstreamRequest[];
};

type RunningPolicyProxy = {
  readonly proxyUrl: string;
  readonly placeholder: string;
  readonly getStdout: () => string;
  readonly stop: () => Promise<void>;
};

type StartProxyConfig = {
  readonly cwd: string;
  readonly policyPath: string;
  readonly auditPath: string;
  readonly jobId: string;
  readonly secretValue: string;
};

type DenyCaseInput = {
  readonly proxyUrl: string;
  readonly targetUrl: string;
  readonly headers?: Record<string, string>;
  readonly body?: string;
  readonly expectedOutcome: string;
};

type MockOpenShellPaths = {
  readonly scriptPath: string;
  readonly capturedPolicyPath: string;
  readonly callsLogPath: string;
};

type ProxyBanner = {
  readonly proxyUrl: string;
  readonly placeholder: string;
};

afterEach(async () => {
  await cleanupE2e();
});

describe("Outside-In AI-Agent L7 Policy & OpenShell E2E", () => {
  test("acr policy validate, test, and compile-openshell enforce fail-closed CLI contracts", async () => {
    const validRes = await runAcr([
      "policy",
      "validate",
      "--file",
      EXAMPLE_POLICY_PATH,
    ]);
    expect(validRes.exitCode).toBe(0);
    expect(validRes.stdout).toContain("policy valid: name=ai-coding-agent");

    await assertInvalidPoliciesRejected();
    await assertPolicyTestEvaluations();
    await assertOpenShellYamlCompilation();
  });

  test("acr egress-fence --proxy-only renders proxy accept before drops and default-drop tail", async () => {
    const okRes = await runAcr([
      "egress-fence",
      "--bridge",
      "acrci0",
      "--proxy-only",
      "--proxy-endpoint",
      PROXY_ENDPOINT,
    ]);
    expect(okRes.exitCode).toBe(0);
    assertProxyOnlyNftablesOrder(okRes.stdout);

    const missingEndpointRes = await runAcr([
      "egress-fence",
      "--bridge",
      "acrci0",
      "--proxy-only",
    ]);
    expect(missingEndpointRes.exitCode).toBe(USAGE_ERROR_EXIT);
    expect(missingEndpointRes.stderr).toContain("--proxy-endpoint");
  });

  test("acr policy proxy mediates live HTTP secret injection, exfiltration blocks, redaction, revocation, and audit", async () => {
    const sandboxDir = createTempDir("acr-e2e-policy-proxy-");
    const upstream = startEchoUpstream();
    const policyPath = writeLocalProxyPolicy(sandboxDir, upstream.port);
    const auditPath = path.join(sandboxDir, "proxy-audit.jsonl");

    const proxy = await startPolicyProxy({
      cwd: sandboxDir,
      policyPath,
      auditPath,
      jobId: PROXY_JOB_ID,
      secretValue: SYNTHETIC_SECRET,
    });
    expect(
      proxy.placeholder.startsWith(`acr_ph_${PROXY_JOB_ID}_g1_ANTHROPIC_API_KEY`),
    ).toBe(true);
    expect(proxy.placeholder).not.toContain(SYNTHETIC_SECRET);
    expect(proxy.getStdout()).not.toContain(SYNTHETIC_SECRET);

    await assertAuthorizedMediationWithRedaction(proxy, upstream);
    await assertExfiltrationAndTraversalBlocked(proxy, upstream);
    await assertRevocationBlocksSubsequentReplay(proxy, upstream);
    await assertZeroSecretAuditTrail(proxy.proxyUrl, auditPath);
  });

  test("acr spoke --driver openshell executes untrusted fork PR job with compiled SandboxPolicy and placeholder env", async () => {
    const sandboxDir = createTempDir("acr-e2e-openshell-");
    const clusterId = "e2e-openshell-cluster";
    const spokeId = "spoke-openshell-01";
    const mockPaths = writeMockOpenShellScript(sandboxDir);

    const pki = await initClusterPki(sandboxDir);
    const joinToken = await issueJoinToken({
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      spokeId,
    });
    const hub = await startAcrHub({
      tempDir: sandboxDir,
      listen: "127.0.0.1:0",
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      allowLocalEnqueue: true,
    });
    const spoke = await startAcrSpoke({
      hubUrl: hub.hubUrl,
      nodeId: spokeId,
      clusterId,
      joinToken,
      driver: "openshell",
      workRoot: path.join(sandboxDir, "work-openshell"),
      once: true,
      extraArgs: [
        "--openshell-bin",
        mockPaths.scriptPath,
        "--policy-file",
        EXAMPLE_POLICY_PATH,
      ],
    });

    await enqueueUntrustedForkJob(hub.hubUrl, OPENSHELL_JOB_ID);
    const spokeExit = await spoke.waitForExit(SPOKE_EXIT_TIMEOUT_MS);
    expect(spokeExit.exitCode).toBe(0);

    await assertOpenShellJobCompleted(hub.hubUrl, mockPaths);
  });
});

async function assertInvalidPoliciesRejected(): Promise<void> {
  const dir = createTempDir("acr-e2e-invalid-pol-");
  const failOpenPath = path.join(dir, "fail-open.toml");
  fs.writeFileSync(
    failOpenPath,
    '[policy]\nname = "bad-open"\ndefault_action = "allow"\n',
  );
  const failOpenRes = await runAcr(["policy", "validate", "--file", failOpenPath]);
  expect(failOpenRes.exitCode).not.toBe(0);

  const wildcardPath = path.join(dir, "wildcard-secret.toml");
  fs.writeFileSync(
    wildcardPath,
    [
      "[policy]",
      'name = "bad-wildcard-secret"',
      'default_action = "deny"',
      "[[policy.secrets]]",
      'env_var = "ANTHROPIC_API_KEY"',
      'inject_header = "x-api-key"',
      'allowed_hosts = ["*.anthropic.com"]',
      'allowed_path_prefixes = ["/v1/messages"]',
    ].join("\n"),
  );
  const wildcardRes = await runAcr(["policy", "validate", "--file", wildcardPath]);
  expect(wildcardRes.exitCode).not.toBe(0);
}

async function assertPolicyTestEvaluations(): Promise<void> {
  const allowCase = await runPolicyTestJson([
    "--method",
    "POST",
    "--url",
    "https://api.anthropic.com/v1/messages",
    "--secret",
    "ANTHROPIC_API_KEY",
  ]);
  expect(allowCase.exitCode).toBe(0);
  expect(allowCase.parsed.allowed).toBe(true);
  expect(allowCase.parsed.secret_authorized).toBe(true);

  const denyEnforceCase = await runPolicyTestJson([
    "--enforce",
    "--method",
    "POST",
    "--url",
    "https://api.anthropic.com/v1/messages_evil",
    "--secret",
    "ANTHROPIC_API_KEY",
  ]);
  expect(denyEnforceCase.exitCode).toBe(ENFORCE_DENIED_EXIT);
  expect(denyEnforceCase.parsed.allowed).toBe(false);
  expect(denyEnforceCase.parsed.secret_authorized).toBe(false);

  const traversalCase = await runPolicyTestJson([
    "--method",
    "GET",
    "--url",
    "https://api.github.com/repos/example-org/example-repo/../other",
  ]);
  expect(traversalCase.exitCode).toBe(0);
  expect(traversalCase.parsed.allowed).toBe(false);
  expect(traversalCase.parsed.kind).toBe("DenyPathTraversal");
}

async function runPolicyTestJson(
  extraArgs: readonly string[],
): Promise<{ readonly exitCode: number; readonly parsed: PolicyTestOutput }> {
  const res = await runAcr([
    "policy",
    "test",
    "--file",
    EXAMPLE_POLICY_PATH,
    "--json",
    ...extraArgs,
  ]);
  return {
    exitCode: res.exitCode,
    parsed: parsePolicyTestOutput(res.stdout),
  };
}

async function assertOpenShellYamlCompilation(): Promise<void> {
  const compileRes = await runAcr([
    "policy",
    "compile-openshell",
    "--file",
    EXAMPLE_POLICY_PATH,
    "--job",
    "e2e-os-1",
    "--gen",
    "2",
  ]);
  expect(compileRes.exitCode).toBe(0);
  expect(compileRes.stdout).toContain("apiVersion: openshell.io/v1alpha1");
  expect(compileRes.stdout).toContain("directNic: false");
  expect(compileRes.stdout).toContain("defaultAction: deny");
  expect(compileRes.stdout).toContain("rawSecretsInSandbox: false");
  expect(compileRes.stdout).toContain("acr_ph_e2e-os-1_g2_ANTHROPIC_API_KEY");
}

function assertProxyOnlyNftablesOrder(nft: string): void {
  const proxyAccept = 'iifname "acrci0" ip daddr 169.254.1.1 tcp dport 18080 accept';
  const metadataDrop = 'iifname "acrci0" ip daddr 169.254.0.0/16 drop';
  const rfc1918Drop =
    'iifname "acrci0" ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 } drop';
  const tailscaleDrop = 'iifname "acrci0" ip daddr 100.64.0.0/10 drop';
  const lateralDrop = 'iifname "acrci0" oifname "acrci0" drop';
  const defaultDrop = 'iifname "acrci0" drop';

  expect(nft).toContain(proxyAccept);
  expect(nft).toContain(defaultDrop);
  expect(nft.indexOf(proxyAccept)).toBeLessThan(nft.indexOf(metadataDrop));
  expect(nft.indexOf(proxyAccept)).toBeLessThan(nft.indexOf(rfc1918Drop));
  expect(nft.indexOf(proxyAccept)).toBeLessThan(nft.indexOf(tailscaleDrop));
  expect(nft.indexOf(lateralDrop)).toBeLessThan(nft.lastIndexOf(defaultDrop));

  const ruleLines = nft
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line.startsWith("iifname "));
  expect(ruleLines[ruleLines.length - 1]).toBe(defaultDrop);
}

function startEchoUpstream(): MockUpstreamServer {
  const requests: RecordedUpstreamRequest[] = [];
  const server = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    async fetch(req: Request): Promise<Response> {
      const url = new URL(req.url);
      const body = await req.text();
      const headers: Record<string, string> = {};
      req.headers.forEach((val, key) => {
        headers[key.toLowerCase()] = val;
      });
      requests.push({
        method: req.method.toUpperCase(),
        pathname: url.pathname,
        search: url.search,
        headers,
        body,
      });
      return new Response(
        JSON.stringify({ ok: true, echo: req.headers.get("x-api-key") }),
        { status: HTTP_OK, headers: { "Content-Type": "application/json" } },
      );
    },
  });

  onE2eCleanup(async () => {
    await server.stop(true);
  });

  if (server.port === undefined) {
    throw new Error("Mock upstream server did not bind a TCP port");
  }
  return {
    port: server.port,
    baseUrl: `http://127.0.0.1:${server.port}`,
    requests,
  };
}

function writeLocalProxyPolicy(dir: string, upstreamPort: number): string {
  const policyPath = path.join(dir, "live-proxy-policy.toml");
  const toml = [
    "[policy]",
    'name = "e2e-live-proxy"',
    'default_action = "deny"',
    "require_proxy_only_egress = true",
    "redact_response_secrets = true",
    "",
    "[[policy.egress]]",
    'id = "local-upstream-messages"',
    'action = "allow"',
    'hosts = ["127.0.0.1"]',
    `ports = [${upstreamPort}]`,
    'methods = ["POST"]',
    'path_prefixes = ["/v1/messages"]',
    "allow_private_destinations = true",
    "",
    "[[policy.secrets]]",
    'env_var = "ANTHROPIC_API_KEY"',
    'inject_header = "x-api-key"',
    'inject_scheme = ""',
    'allowed_hosts = ["127.0.0.1"]',
    'allowed_path_prefixes = ["/v1/messages"]',
  ].join("\n");
  fs.writeFileSync(policyPath, toml);
  return policyPath;
}

async function startPolicyProxy(cfg: StartProxyConfig): Promise<RunningPolicyProxy> {
  const proc = Bun.spawn(buildProxySpawnArgs(cfg), {
    cwd: cfg.cwd,
    env: { ...process.env, ANTHROPIC_API_KEY: cfg.secretValue },
    stdin: "ignore",
    stdout: "pipe",
    stderr: "pipe",
  });
  const stdoutCollector = collectStreamText(proc.stdout);
  const stderrCollector = collectStreamText(proc.stderr);
  const stop = async (): Promise<void> => {
    await stopChildProcess(proc);
    await Promise.all([stdoutCollector.done, stderrCollector.done]);
  };
  onE2eCleanup(stop);

  const banner = await waitForProxyBanner(
    stdoutCollector.getText,
    stderrCollector.getText,
    proc,
  );
  return {
    proxyUrl: banner.proxyUrl,
    placeholder: banner.placeholder,
    getStdout: stdoutCollector.getText,
    stop,
  };
}

function buildProxySpawnArgs(cfg: StartProxyConfig): string[] {
  return [
    resolveAcrBin(),
    "policy",
    "proxy",
    "--file",
    cfg.policyPath,
    "--listen",
    "127.0.0.1:0",
    "--job",
    cfg.jobId,
    "--gen",
    "1",
    "--secret-from-env",
    "ANTHROPIC_API_KEY",
    "--audit-log",
    cfg.auditPath,
  ];
}

function collectStreamText(
  stream: ReadableStream<Uint8Array> | number | null | undefined,
): { readonly getText: () => string; readonly done: Promise<void> } {
  let buffer = "";
  if (!stream || typeof stream === "number") {
    return { getText: () => buffer, done: Promise.resolve() };
  }
  const reader = stream.getReader();
  const decoder = new TextDecoder();
  const pump = async (): Promise<void> => {
    const chunk = await reader.read();
    if (chunk.done) {
      buffer += decoder.decode();
      return;
    }
    if (chunk.value) {
      buffer += decoder.decode(chunk.value, { stream: true });
    }
    await pump();
  };
  const done = pump().catch(() => {
    // Stream closes when daemon subprocess exits during teardown.
  });
  return { getText: () => buffer, done };
}

async function assertAuthorizedMediationWithRedaction(
  proxy: RunningPolicyProxy,
  upstream: MockUpstreamServer,
): Promise<void> {
  const res = await fetch(`${proxy.proxyUrl}/v1/messages`, {
    method: "POST",
    headers: {
      "X-ACR-Target-URL": `${upstream.baseUrl}/v1/messages`,
      "x-api-key": proxy.placeholder,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ prompt: "hello" }),
  });
  expect(res.status).toBe(HTTP_OK);

  const rawBody = await res.text();
  expect(rawBody).not.toContain(SYNTHETIC_SECRET);
  expect(rawBody).toContain(REDACTED_MARKER);
  const echoedPayload = JSON.parse(rawBody) as {
    readonly ok: boolean;
    readonly echo: string;
  };
  expect(echoedPayload.ok).toBe(true);
  expect(echoedPayload.echo).toBe(REDACTED_MARKER);

  expect(upstream.requests.length).toBe(1);
  const recorded = upstream.requests[0];
  expect(recorded?.method).toBe("POST");
  expect(recorded?.pathname).toBe("/v1/messages");
  expect(recorded?.headers["x-api-key"]).toBe(SYNTHETIC_SECRET);
}

async function assertExfiltrationAndTraversalBlocked(
  proxy: RunningPolicyProxy,
  upstream: MockUpstreamServer,
): Promise<void> {
  await assertProxyDenies({
    proxyUrl: proxy.proxyUrl,
    targetUrl: `${upstream.baseUrl}/v1/admin`,
    headers: { "x-api-key": proxy.placeholder },
    expectedOutcome: "DeniedExfiltration",
  });
  expect(upstream.requests.length).toBe(1);

  await assertProxyDenies({
    proxyUrl: proxy.proxyUrl,
    targetUrl: `${upstream.baseUrl}/v1/messages`,
    body: `steal=${proxy.placeholder}`,
    expectedOutcome: "DeniedExfiltration",
  });
  expect(upstream.requests.length).toBe(1);

  await assertProxyDenies({
    proxyUrl: proxy.proxyUrl,
    targetUrl: `${upstream.baseUrl}/v1/messages?k=${proxy.placeholder}`,
    expectedOutcome: "DeniedExfiltration",
  });
  expect(upstream.requests.length).toBe(1);

  await assertProxyDenies({
    proxyUrl: proxy.proxyUrl,
    targetUrl: `${upstream.baseUrl}/v1/messages`,
    headers: { "X-Exfil": proxy.placeholder },
    expectedOutcome: "DeniedExfiltration",
  });
  expect(upstream.requests.length).toBe(1);

  const traversalRes = await fetch(`${proxy.proxyUrl}/v1/messages`, {
    method: "POST",
    headers: { "X-ACR-Target-URL": `${upstream.baseUrl}/v1/messages/../admin` },
  });
  expect(traversalRes.status).toBe(HTTP_FORBIDDEN);
  expect(upstream.requests.length).toBe(1);
}

async function assertProxyDenies(input: DenyCaseInput): Promise<void> {
  const res = await fetch(`${input.proxyUrl}/v1/messages`, {
    method: "POST",
    headers: {
      "X-ACR-Target-URL": input.targetUrl,
      ...input.headers,
    },
    body: input.body,
  });
  expect(res.status).toBe(HTTP_FORBIDDEN);
  const payload = parseDeniedOutput(await res.text());
  expect(payload.ok).toBe(false);
  expect(payload.outcome).toBe(input.expectedOutcome);
}

async function assertRevocationBlocksSubsequentReplay(
  proxy: RunningPolicyProxy,
  upstream: MockUpstreamServer,
): Promise<void> {
  const revokeRes = await fetch(`${proxy.proxyUrl}/_acr/revoke`, {
    method: "POST",
  });
  expect(revokeRes.status).toBe(HTTP_OK);

  await assertProxyDenies({
    proxyUrl: proxy.proxyUrl,
    targetUrl: `${upstream.baseUrl}/v1/messages`,
    headers: { "x-api-key": proxy.placeholder },
    body: JSON.stringify({ prompt: "replay-after-revoke" }),
    expectedOutcome: "DeniedRevokedLease",
  });
  expect(upstream.requests.length).toBe(1);
}

async function assertZeroSecretAuditTrail(
  proxyUrl: string,
  auditPath: string,
): Promise<void> {
  const auditRes = await fetch(`${proxyUrl}/_acr/audit`);
  expect(auditRes.status).toBe(HTTP_OK);
  const auditHttpRaw = await auditRes.text();
  expect(auditHttpRaw).not.toContain(SYNTHETIC_SECRET);

  const memoryEvents = JSON.parse(auditHttpRaw) as AuditRecord[];
  expect(memoryEvents.length).toBe(EXPECTED_AUDIT_EVENTS);
  expect(memoryEvents[0]?.outcome).toBe("AllowedWithSecret");
  expect(memoryEvents[EXPECTED_AUDIT_EVENTS - 1]?.outcome).toBe("DeniedRevokedLease");

  expect(fs.existsSync(auditPath)).toBe(true);
  const diskRaw = fs.readFileSync(auditPath, "utf8");
  expect(diskRaw).not.toContain(SYNTHETIC_SECRET);
  const diskLines = diskRaw
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line.length > 0);
  expect(diskLines.length).toBe(EXPECTED_AUDIT_EVENTS);
  const diskEvents = diskLines.map((line) => JSON.parse(line) as AuditRecord);
  expect(diskEvents.map((ev) => ev.outcome)).toEqual(
    memoryEvents.map((ev) => ev.outcome),
  );
}

function writeMockOpenShellScript(dir: string): MockOpenShellPaths {
  const scriptPath = path.join(dir, "mock-openshell.sh");
  const capturedPolicyPath = path.join(dir, "captured-policy.yaml");
  const callsLogPath = path.join(dir, "openshell-calls.log");
  const argsDumpPath = path.join(dir, "openshell-create-args.txt");
  const script = buildMockOpenShellScript(
    capturedPolicyPath,
    callsLogPath,
    argsDumpPath,
  );
  fs.writeFileSync(scriptPath, script, { mode: 0o755 });
  return { scriptPath, capturedPolicyPath, callsLogPath };
}

function buildMockOpenShellScript(
  capturedPolicyPath: string,
  callsLogPath: string,
  argsDumpPath: string,
): string {
  return [
    "#!/bin/sh",
    "set -eu",
    `CAPTURED_POLICY="${capturedPolicyPath}"`,
    `CALLS_LOG="${callsLogPath}"`,
    `ARGS_DUMP="${argsDumpPath}"`,
    'if [ "$#" -ge 2 ] && [ "$1" = "sandbox" ] && [ "$2" = "create" ]; then',
    '  printf "%s\\n" "$@" > "$ARGS_DUMP"',
    "  shift 2",
    '  sb_name=""',
    '  policy_src=""',
    '  env_items=""',
    '  while [ "$#" -gt 0 ]; do',
    '    case "$1" in',
    '      --name) sb_name="$2"; shift 2 ;;',
    '      --policy) policy_src="$2"; shift 2 ;;',
    '      --env) env_items="$env_items $2"; shift 2 ;;',
    "      *) shift 1 ;;",
    "    esac",
    "  done",
    '  cp "$policy_src" "$CAPTURED_POLICY"',
    '  printf "create name=%s%s\\n" "$sb_name" "$env_items" >> "$CALLS_LOG"',
    "  exit 0",
    "fi",
    'if [ "$#" -ge 2 ] && [ "$1" = "sandbox" ] && [ "$2" = "inspect" ]; then',
    '  printf "exited\\n"',
    "  exit 0",
    "fi",
    'if [ "$#" -ge 2 ] && [ "$1" = "sandbox" ] && [ "$2" = "delete" ]; then',
    "  shift 2",
    '  del_name=""',
    '  while [ "$#" -gt 0 ]; do',
    '    case "$1" in --force) ;; *) del_name="$1" ;; esac',
    "    shift 1",
    "  done",
    '  printf "delete name=%s\\n" "$del_name" >> "$CALLS_LOG"',
    "  exit 0",
    "fi",
    "exit 1",
    "",
  ].join("\n");
}

async function enqueueUntrustedForkJob(hubUrl: string, jobId: string): Promise<void> {
  const enqRes = await runAcr([
    "ctl",
    "--hub",
    hubUrl,
    "enqueue",
    "--job-id",
    jobId,
    "--repo",
    "example-org/agent-service",
    "--fork",
    "--jit",
    "SYNTHETIC_OPENSHELL_FORK_JIT_01",
  ]);
  expect(enqRes.exitCode).toBe(0);
}

async function assertOpenShellJobCompleted(
  hubUrl: string,
  mockPaths: MockOpenShellPaths,
): Promise<void> {
  const status = await ctlStatus(hubUrl);
  expect(status.jobs_done).toBe(1);
  expect(status.leases_active).toBe(0);
  const jobRecord = status.jobs.find((job) => job.job_id === OPENSHELL_JOB_ID);
  expect(jobRecord?.status).toBe("Done");
  expect(jobRecord?.is_untrusted_fork).toBe(true);

  const expectedPlaceholder = `acr_ph_${OPENSHELL_JOB_ID}_g1_ANTHROPIC_API_KEY`;
  const capturedYaml = fs.readFileSync(mockPaths.capturedPolicyPath, "utf8");
  expect(capturedYaml).toContain("apiVersion: openshell.io/v1alpha1");
  expect(capturedYaml).toContain("directNic: false");
  expect(capturedYaml).toContain("defaultAction: deny");
  expect(capturedYaml).toContain("rawSecretsInSandbox: false");
  expect(capturedYaml).toContain(expectedPlaceholder);

  const callsLog = fs.readFileSync(mockPaths.callsLogPath, "utf8");
  expect(callsLog).toContain("create ");
  expect(callsLog).toContain(`ANTHROPIC_API_KEY=${expectedPlaceholder}`);
  expect(callsLog).toContain(`delete name=acr-${OPENSHELL_JOB_ID}-g1`);
}

function parsePolicyTestOutput(raw: string): PolicyTestOutput {
  return JSON.parse(raw) as PolicyTestOutput;
}

function parseDeniedOutput(raw: string): ProxyDeniedOutput {
  return JSON.parse(raw) as ProxyDeniedOutput;
}

// Bounded tail-poll (<= PROXY_STARTUP.maxAttempts) avoids loop-body await while waiting for stdout banner + /_acr/health.
async function waitForProxyBanner(
  getStdout: () => string,
  getStderr: () => string,
  proc: Subprocess,
  attempt = 0,
): Promise<ProxyBanner> {
  const parsed = extractProxyBanner(getStdout());
  if (parsed && (await isProxyHealthy(parsed.proxyUrl))) {
    return parsed;
  }
  if (proc.exitCode !== null || attempt >= PROXY_STARTUP.maxAttempts) {
    throw new Error(
      `acr policy proxy failed to start (exit=${String(proc.exitCode)}):\nstdout:\n${getStdout()}\nstderr:\n${getStderr()}`,
    );
  }
  await Bun.sleep(PROXY_STARTUP.pollIntervalMs);
  return await waitForProxyBanner(getStdout, getStderr, proc, attempt + 1);
}

function extractProxyBanner(stdout: string): ProxyBanner | undefined {
  const phMatch = /ACR_PLACEHOLDER ANTHROPIC_API_KEY=([^\s]+)/.exec(stdout);
  const urlMatch = /acr policy proxy listening on (http:\/\/127\.0\.0\.1:\d+)/.exec(
    stdout,
  );
  const placeholder = phMatch?.[1];
  const proxyUrl = urlMatch?.[1];
  if (!placeholder || !proxyUrl) {
    return undefined;
  }
  return { proxyUrl, placeholder };
}

async function isProxyHealthy(proxyUrl: string): Promise<boolean> {
  try {
    const resp = await fetch(`${proxyUrl}/_acr/health`);
    return resp.ok;
  } catch {
    // Proxy listener may not be accepting TCP connections on the first tick.
    return false;
  }
}

async function stopChildProcess(proc: Subprocess): Promise<void> {
  if (proc.exitCode !== null) {
    return;
  }
  proc.kill("SIGTERM");
  const raced = await Promise.race([
    proc.exited.then(() => true),
    Bun.sleep(PROXY_STARTUP.stopGraceMs).then(() => false),
  ]);
  if (!raced && proc.exitCode === null) {
    proc.kill("SIGKILL");
    await proc.exited;
  }
}
