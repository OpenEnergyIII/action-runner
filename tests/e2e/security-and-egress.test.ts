import { afterEach, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import {
  REPO_ROOT,
  cleanupE2e,
  createTempDir,
  ctlStatus,
  initClusterPki,
  issueJoinToken,
  runAcr,
  startAcrHub,
  startAcrSpoke,
  waitForStatus,
} from "./helpers/acr-proc";

afterEach(async () => {
  await cleanupE2e();
});

describe("Outside-In Security & Configuration Boundary E2E", () => {
  test("Untrusted Fork PR Hardware Isolation: non-VM Spoke never leases fork PR; strict-VM Spoke executes it", async () => {
    const tmp = createTempDir("acr-e2e-sec-");
    const clusterId = "e2e-security-cluster";
    const nonVmSpokeId = "spoke-nonvm-01";
    const strictVmSpokeId = "spoke-strictvm-01";

    const pki = await initClusterPki(tmp);
    const nonVmToken = await issueJoinToken({
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      spokeId: nonVmSpokeId,
    });
    const strictVmToken = await issueJoinToken({
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      spokeId: strictVmSpokeId,
    });

    const hub = await startAcrHub({
      tempDir: tmp,
      listen: "127.0.0.1:0",
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      allowLocalEnqueue: true,
      pollMs: 40,
    });

    const nonVmMarker = path.join(tmp, "nonvm-should-never-exist.txt");
    const nonVmSpoke = await startAcrSpoke({
      hubUrl: hub.hubUrl,
      nodeId: nonVmSpokeId,
      clusterId,
      joinToken: nonVmToken,
      driver: "exec_sandbox",
      strictVm: false,
      workRoot: path.join(tmp, "work-nonvm"),
      runnerCmd: `printf '%s' "$ACR_JOB_ID" > "${nonVmMarker}"`,
      pollMs: 35,
    });

    const enrolledSt = await waitForStatus(
      hub.hubUrl,
      (st) => st.spokes_total === 1 && st.spokes_online === 1,
    );
    expect(enrolledSt.spokes[0]?.supports_strict_vm).toBe(false);

    // Enqueue an untrusted external fork PR job (`--fork`)
    const enqRes = await runAcr([
      "ctl",
      "--hub",
      hub.hubUrl,
      "enqueue",
      "--job-id",
      "job-untrusted-fork-pr-99",
      "--repo",
      "example-org/public-project",
      "--fork",
      "--jit",
      "FORK_ISOLATED_JIT_99",
    ]);
    expect(enqRes.exitCode).toBe(0);

    // Allow multiple heartbeat cycles — non-VM Spoke MUST NEVER be leased the untrusted fork PR
    await Bun.sleep(280);
    const queuedSt = await ctlStatus(hub.hubUrl);
    expect(queuedSt.jobs_queued).toBe(1);
    expect(queuedSt.jobs_running).toBe(0);
    expect(queuedSt.jobs_done).toBe(0);
    expect(queuedSt.leases_active).toBe(0);
    expect(fs.existsSync(nonVmMarker)).toBe(false);

    // Enroll a strict-VM Spoke (`--strict-vm true --once`) and verify immediate execution
    const strictVmMarker = path.join(tmp, "strictvm-executed.txt");
    const strictRunnerCmd = `printf '%s|%s|' "$ACR_JOB_ID" "$ACR_STRICT_VM" > "${strictVmMarker}" && cat "$ACR_JIT_FILE" >> "${strictVmMarker}"`;

    const strictSpoke = await startAcrSpoke({
      hubUrl: hub.hubUrl,
      nodeId: strictVmSpokeId,
      clusterId,
      joinToken: strictVmToken,
      driver: "exec_sandbox",
      strictVm: true,
      workRoot: path.join(tmp, "work-strictvm"),
      runnerCmd: strictRunnerCmd,
      pollMs: 30,
      once: true,
    });

    const strictExit = await strictSpoke.waitForExit(10_000);
    expect(strictExit.exitCode).toBe(0);
    await nonVmSpoke.stop();

    expect(fs.existsSync(nonVmMarker)).toBe(false);
    expect(fs.existsSync(strictVmMarker)).toBe(true);
    expect(fs.readFileSync(strictVmMarker, "utf8")).toBe(
      "job-untrusted-fork-pr-99|true|FORK_ISOLATED_JIT_99",
    );

    const finalSt = await ctlStatus(hub.hubUrl);
    expect(finalSt.jobs_queued).toBe(0);
    expect(finalSt.jobs_done).toBe(1);
    expect(finalSt.leases_active).toBe(0);
  });

  test("Invalid Config Rejection: acr hub --dry-run rejects broken fencing inequalities and malformed TOML", async () => {
    const invalidFencing = path.join(
      REPO_ROOT,
      "tests",
      "fixtures",
      "sample-configs",
      "invalid-fencing.toml",
    );
    const invalidToml = path.join(
      REPO_ROOT,
      "tests",
      "fixtures",
      "sample-configs",
      "invalid-toml.toml",
    );

    const badFencingRes = await runAcr([
      "hub",
      "--config",
      invalidFencing,
      "--dry-run",
    ]);
    expect(badFencingRes.exitCode).not.toBe(0);
    expect(badFencingRes.stderr.toLowerCase()).toContain("fencing");

    const badTomlRes = await runAcr([
      "hub",
      "--config",
      invalidToml,
      "--dry-run",
    ]);
    expect(badTomlRes.exitCode).not.toBe(0);
    expect(badTomlRes.stderr.toLowerCase()).toContain("toml");
  });
});
