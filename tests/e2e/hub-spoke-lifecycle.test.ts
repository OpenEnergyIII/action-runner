import { afterEach, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import {
  cleanupE2e,
  createTempDir,
  ctlStatus,
  initClusterPki,
  issueJoinToken,
  runAcr,
  startAcrHub,
  startAcrSpoke,
} from "./helpers/acr-proc";
import { startMockGitHubServer } from "./helpers/mock-github";

afterEach(async () => {
  await cleanupE2e();
});

describe("Outside-In Hub + Spoke Lifecycle E2E", () => {
  test("Direct Control Plane E2E: Hub + Spoke exec_sandbox + ctl enqueue executes job and cleans ephemeral workspace", async () => {
    const tmp = createTempDir("acr-e2e-direct-");
    const clusterId = "e2e-direct-cluster";
    const spokeId = "spoke-direct-01";
    const pki = await initClusterPki(tmp);
    const joinToken = await issueJoinToken({
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      spokeId,
    });

    const hub = await startAcrHub({
      tempDir: tmp,
      listen: "127.0.0.1:0",
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      allowLocalEnqueue: true,
      pollMs: 40,
    });

    const workRoot = path.join(tmp, "spoke-work");
    const proofFile = path.join(tmp, "runner-proof.txt");
    const runnerCmd = `printf '%s|%s|%s|' "$ACR_JOB_ID" "$ACR_GENERATION" "$ACR_JIT_FILE" > "${proofFile}" && cat "$ACR_JIT_FILE" >> "${proofFile}"`;

    const spoke = await startAcrSpoke({
      hubUrl: hub.hubUrl,
      nodeId: spokeId,
      clusterId,
      joinToken,
      driver: "exec_sandbox",
      workRoot,
      runnerCmd,
      pollMs: 30,
      once: true,
    });

    const enqRes = await runAcr([
      "ctl",
      "--hub",
      hub.hubUrl,
      "enqueue",
      "--job-id",
      "job-direct-01",
      "--repo",
      "example-org/demo-project",
      "--jit",
      "DIRECT_E2E_JIT_SECRET_777",
    ]);
    expect(enqRes.exitCode).toBe(0);

    const spokeExit = await spoke.waitForExit(10_000);
    expect(spokeExit.exitCode).toBe(0);

    // 1. Verify real runner subprocess executed with ACR_JOB_ID, ACR_GENERATION, and 0600 ACR_JIT_FILE
    expect(fs.existsSync(proofFile)).toBe(true);
    const proofContent = fs.readFileSync(proofFile, "utf8");
    const [recordedJobId, recordedGen, recordedJitPath, recordedJitValue] =
      proofContent.split("|");
    expect(recordedJobId).toBe("job-direct-01");
    expect(recordedGen).toBe("1");
    expect(recordedJitPath).toContain("job-direct-01-g1");
    expect(recordedJitValue).toBe("DIRECT_E2E_JIT_SECRET_777");

    // 2. Verify ephemeral sandbox workspace & JIT secret file were completely destroyed after completion
    expect(fs.existsSync(path.join(workRoot, "job-direct-01-g1"))).toBe(false);
    if (recordedJitPath) {
      expect(fs.existsSync(recordedJitPath)).toBe(false);
    }

    // 3. Verify Hub status via real `acr ctl status --json`
    const status = await ctlStatus(hub.hubUrl);
    expect(status.cluster_id).toBe(clusterId);
    expect(status.spokes_total).toBe(1);
    expect(status.jobs_done).toBe(1);
    expect(status.jobs_queued).toBe(0);
    expect(status.jobs_running).toBe(0);
    expect(status.leases_active).toBe(0);
  });

  test("Full Mock GitHub Scale Sets E2E: Hub polls Scale Set, mints JIT config, ACKs queue message, dispatches signed lease to Spoke", async () => {
    const tmp = createTempDir("acr-e2e-gh-");
    const clusterId = "e2e-scaleset-cluster";
    const spokeId = "spoke-scaleset-01";
    const apiToken = "test-token";
    const expectedJit = "bW9jay1zY2FsZXNldC1qaXQtY29uZmlnLTEwMDE=";

    const mockGh = startMockGitHubServer({ expectedApiToken: apiToken });
    const queuedMessageId = mockGh.enqueueJob({
      jobId: "gh-job-1001",
      repoFullName: "example-org/action-demo",
      labels: ["self-hosted", "size:small"],
      encodedJitConfig: expectedJit,
    });

    const pki = await initClusterPki(tmp);
    const joinToken = await issueJoinToken({
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      spokeId,
    });

    const hubDbPath = path.join(tmp, "hub-scaleset.db");
    const hubSockPath = path.join(tmp, "hub.sock");
    const forgeUrl = mockGh.scaleSetForgeUrl("example-org", 101);
    const hubTomlPath = path.join(tmp, "hub.toml");

    fs.writeFileSync(
      hubTomlPath,
      `[node]
mode = "hub"
cluster_id = "${clusterId}"
node_id = "hub-scaleset-01"

[network]
preset = "lan"
hub_listen = "127.0.0.1:0"
hub_url = "http://127.0.0.1:0"
admin_socket = "${hubSockPath}"

[storage]
db_path = "${hubDbPath}"

[fencing]
heartbeat_interval_secs = 5
hub_disconnect_timeout_secs = 15
spoke_self_fence_timeout_secs = 30
hub_force_reclaim_timeout_secs = 45
auto_force_reclaim_dead_spokes = true

[sandbox]
driver = "auto"
deny_rfc1918_egress = true
egress_allow_endpoints = []

[[forges]]
id = "github-mock"
type = "github_scale_set"
url = "${forgeUrl}"
scale_set_name = "acr-e2e-scaleset"
credentials_secret_ref = "env:ACR_GITHUB_TOKEN"
`,
    );

    const hub = await startAcrHub({
      tempDir: tmp,
      configPath: hubTomlPath,
      listen: null,
      dbPath: hubDbPath,
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      pollMs: 40,
      env: {
        ACR_GITHUB_TOKEN: apiToken,
      },
    });

    const workRoot = path.join(tmp, "spoke-gh-work");
    const proofFile = path.join(tmp, "gh-runner-proof.txt");
    const runnerCmd = `printf '%s=' "$ACR_JOB_ID" > "${proofFile}" && cat "$ACR_JIT_FILE" >> "${proofFile}"`;

    const spoke = await startAcrSpoke({
      hubUrl: hub.hubUrl,
      nodeId: spokeId,
      clusterId,
      joinToken,
      driver: "exec_sandbox",
      workRoot,
      runnerCmd,
      pollMs: 30,
      once: true,
    });

    const spokeExit = await spoke.waitForExit(10_000);
    expect(spokeExit.exitCode).toBe(0);

    // 1. Verify Mock GitHub Scale Sets API interactions
    expect(mockGh.acquiredSessions.length).toBeGreaterThanOrEqual(1);
    expect(mockGh.acquiredSessions[0]?.owner).toBe("example-org");
    expect(mockGh.acquiredSessions[0]?.scaleSetId).toBe(101);
    expect(mockGh.acquiredSessions[0]?.ownerName).toBe("acr-e2e-scaleset");
    expect(mockGh.acquiredSessions[0]?.apiVersion).toBe("2022-11-28");

    expect(mockGh.pollRequests.length).toBeGreaterThanOrEqual(1);
    expect(mockGh.mintedJitConfigs.length).toBe(1);
    expect(mockGh.mintedJitConfigs[0]?.runnerName).toBe("acr-gh-job-1001");
    expect(mockGh.ackedMessageIds).toContain(queuedMessageId);

    // 2. Verify minted JIT payload reached the Spoke's ephemeral runner subprocess
    expect(fs.existsSync(proofFile)).toBe(true);
    expect(fs.readFileSync(proofFile, "utf8")).toBe(
      `gh-job-1001=${expectedJit}`,
    );

    // 3. Verify ephemeral workspace was destroyed
    expect(fs.existsSync(path.join(workRoot, "gh-job-1001-g1"))).toBe(false);

    // 4. Verify `acr ctl status --json` shows completed job and zero active leases
    const status = await ctlStatus(hub.hubUrl);
    expect(status.jobs_done).toBe(1);
    expect(status.leases_active).toBe(0);
  });
});
