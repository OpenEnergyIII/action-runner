import { afterEach, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import {
  type SpokeStatusRecord,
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

describe("Outside-In Crash Recovery, Fencing, and Operator Control (acr ctl)", () => {
  test("Hub SIGKILL + SQLite WAL Durability: recovers spokes offline, leases reclaiming, and preserves next_generation", async () => {
    const tmp = createTempDir("acr-e2e-wal-");
    const clusterId = "e2e-wal-cluster";
    const spokeId = "spoke-wal-01";
    const hubDbPath = path.join(tmp, "hub-persistent.db");
    const pki = await initClusterPki(tmp);

    const joinToken = await issueJoinToken({
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      spokeId,
    });

    const hub1 = await startAcrHub({
      tempDir: tmp,
      listen: "127.0.0.1:0",
      dbPath: hubDbPath,
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      allowLocalEnqueue: true,
      pollMs: 40,
    });

    // Enqueue a job whose runner holds the sandbox open until we SIGKILL the Hub mid-lease
    const jobStartedMarker = path.join(tmp, "inflight-started.marker");
    const releaseRunnerMarker = path.join(tmp, "release-runner.marker");
    const runnerCmd = `printf '%s' "$ACR_JOB_ID" > "${jobStartedMarker}" && i=0; while [ ! -f "${releaseRunnerMarker}" ] && [ "$i" -lt 150 ]; do i=$((i+1)); sleep 0.02; done`;

    const enq = await runAcr([
      "ctl",
      "--hub",
      hub1.hubUrl,
      "enqueue",
      "--job-id",
      "job-wal-inflight-1",
      "--repo",
      "example-org/wal-test",
      "--jit",
      "WAL_TEST_JIT_01",
    ]);
    expect(enq.exitCode).toBe(0);

    const spoke = await startAcrSpoke({
      hubUrl: hub1.hubUrl,
      nodeId: spokeId,
      clusterId,
      joinToken,
      driver: "exec_sandbox",
      workRoot: path.join(tmp, "spoke-wal-work"),
      runnerCmd,
      pollMs: 30,
      once: true,
    });

    // Wait until the Spoke has received the lease and started executing the runner command
    const markerDeadline = Date.now() + 8_000;
    while (Date.now() < markerDeadline && !fs.existsSync(jobStartedMarker)) {
      await Bun.sleep(25);
    }
    expect(fs.existsSync(jobStartedMarker)).toBe(true);

    const preCrash = await ctlStatus(hub1.hubUrl);
    expect(preCrash.spokes_total).toBe(1);
    expect(preCrash.spokes_online).toBe(1);
    expect(preCrash.next_generation).toBeGreaterThanOrEqual(2);
    const savedNextGen = preCrash.next_generation;

    // Hard-crash Hub with SIGKILL (-9) without graceful shutdown, then let the runner & `--once` Spoke exit cleanly
    await hub1.killSigkill();
    fs.writeFileSync(releaseRunnerMarker, "done");
    await spoke.waitForExit(5_000);

    // Restart `acr hub` on the EXACT same SQLite database and Ed25519 signing key
    const hub2 = await startAcrHub({
      tempDir: tmp,
      listen: "127.0.0.1:0",
      dbPath: hubDbPath,
      hubKeyPath: pki.hubKeyPath,
      clusterId,
      allowLocalEnqueue: true,
      pollMs: 40,
    });

    const recovered = await ctlStatus(hub2.hubUrl);
    expect(recovered.cluster_id).toBe(clusterId);
    expect(recovered.spokes_total).toBe(1);
    // Zero-split-brain recovery rule: all recovered Spokes start offline until re-attested!
    expect(recovered.spokes_online).toBe(0);
    expect(recovered.spokes[0]?.spoke_id).toBe(spokeId);
    expect(recovered.spokes[0]?.online).toBe(false);
    // In-flight lease recovered into `Reclaiming` phase and monotonic `next_generation` preserved
    expect(recovered.leases_reclaiming).toBe(1);
    expect(recovered.next_generation).toBe(savedNextGen);
    expect(recovered.jobs.some((j) => j.job_id === "job-wal-inflight-1")).toBe(
      true,
    );
  });

  test("Operator acr ctl lifecycle: spoke drain refuses jobs -> job cancel -> spoke undrain executes -> spoke evict --force", async () => {
    const tmp = createTempDir("acr-e2e-ctl-");
    const clusterId = "e2e-ctl-cluster";
    const spokeId = "spoke-ctl-01";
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

    const executedLog = path.join(tmp, "executed-jobs.log");
    const runnerCmd = `printf '%s\\n' "$ACR_JOB_ID" >> "${executedLog}"`;

    const spoke = await startAcrSpoke({
      hubUrl: hub.hubUrl,
      nodeId: spokeId,
      clusterId,
      joinToken,
      driver: "exec_sandbox",
      workRoot: path.join(tmp, "spoke-ctl-work"),
      runnerCmd,
      pollMs: 35,
    });

    await waitForStatus(
      hub.hubUrl,
      (st) => st.spokes_total === 1 && st.spokes_online === 1,
    );

    // 1. Drain Spoke via `acr ctl spoke drain`
    const drainRes = await runAcr([
      "ctl",
      "--hub",
      hub.hubUrl,
      "spoke",
      "drain",
      spokeId,
    ]);
    expect(drainRes.exitCode).toBe(0);

    const lsRes = await runAcr([
      "ctl",
      "--hub",
      hub.hubUrl,
      "--json",
      "spoke",
      "ls",
    ]);
    expect(lsRes.exitCode).toBe(0);
    const spokesList = JSON.parse(lsRes.stdout) as SpokeStatusRecord[];
    expect(spokesList.length).toBe(1);
    expect(spokesList[0]?.draining).toBe(true);

    // 2. Enqueue a job while Spoke is draining — confirm it stays queued across heartbeats
    const enq1 = await runAcr([
      "ctl",
      "--hub",
      hub.hubUrl,
      "enqueue",
      "--job-id",
      "job-while-drained",
      "--repo",
      "example-org/ctl-repo",
    ]);
    expect(enq1.exitCode).toBe(0);

    await Bun.sleep(250);
    const stDrained = await ctlStatus(hub.hubUrl);
    expect(stDrained.jobs_queued).toBe(1);
    expect(stDrained.jobs_done).toBe(0);
    expect(fs.existsSync(executedLog)).toBe(false);

    // 3. Cancel the queued job via `acr ctl job cancel`
    const cancelRes = await runAcr([
      "ctl",
      "--hub",
      hub.hubUrl,
      "job",
      "cancel",
      "job-while-drained",
    ]);
    expect(cancelRes.exitCode).toBe(0);

    const stAfterCancel = await ctlStatus(hub.hubUrl);
    expect(stAfterCancel.jobs_queued).toBe(0);
    expect(stAfterCancel.jobs_done).toBe(0);
    const cancelledJob = stAfterCancel.jobs.find(
      (j) => j.job_id === "job-while-drained",
    );
    expect(cancelledJob?.status).toBe("Cancelled");

    // 4. Enqueue a fresh job, undrain the Spoke, and verify eligibility is restored
    const enq2 = await runAcr([
      "ctl",
      "--hub",
      hub.hubUrl,
      "enqueue",
      "--job-id",
      "job-after-undrain",
      "--repo",
      "example-org/ctl-repo",
    ]);
    expect(enq2.exitCode).toBe(0);

    const undrainRes = await runAcr([
      "ctl",
      "--hub",
      hub.hubUrl,
      "spoke",
      "undrain",
      spokeId,
    ]);
    expect(undrainRes.exitCode).toBe(0);

    await waitForStatus(
      hub.hubUrl,
      (st) => st.jobs_done === 1 && st.leases_active === 0,
    );
    expect(fs.readFileSync(executedLog, "utf8").trim()).toBe(
      "job-after-undrain",
    );

    // 5. Evict Spoke cleanly via `acr ctl spoke evict --force`
    await spoke.stop();
    const evictRes = await runAcr([
      "ctl",
      "--hub",
      hub.hubUrl,
      "spoke",
      "evict",
      spokeId,
      "--force",
    ]);
    expect(evictRes.exitCode).toBe(0);

    const stAfterEvict = await ctlStatus(hub.hubUrl);
    expect(stAfterEvict.spokes_total).toBe(0);
    expect(stAfterEvict.spokes_online).toBe(0);
  });
});
