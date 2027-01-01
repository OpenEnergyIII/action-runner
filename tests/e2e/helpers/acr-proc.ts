import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { Subprocess } from "bun";

export const REPO_ROOT = path.resolve(import.meta.dir, "../../..");

export interface AcrCommandResult {
  exitCode: number;
  stdout: string;
  stderr: string;
}

export interface RunAcrOptions {
  cwd?: string;
  env?: Record<string, string | undefined>;
  timeoutMs?: number;
}

export interface StartHubOptions {
  tempDir?: string;
  configPath?: string;
  listen?: string | null;
  dbPath?: string;
  hubKeyPath?: string;
  clusterId?: string;
  allowLocalEnqueue?: boolean;
  pollMs?: number;
  extraArgs?: string[];
  env?: Record<string, string | undefined>;
  startupTimeoutMs?: number;
}

export interface RunningHub {
  proc: Subprocess;
  pid: number;
  hubUrl: string;
  dbPath: string;
  hubKeyPath: string;
  clusterId: string;
  getStdout(): string;
  getStderr(): string;
  stop(): Promise<number>;
  killSigkill(): Promise<number>;
}

export interface StartSpokeOptions {
  hubUrl: string;
  nodeId: string;
  joinToken: string;
  clusterId?: string;
  driver?: string;
  strictVm?: boolean;
  labels?: string;
  workRoot?: string;
  ledgerDb?: string;
  runnerCmd?: string;
  pollMs?: number;
  once?: boolean;
  onceIdle?: boolean;
  configPath?: string;
  extraArgs?: string[];
  env?: Record<string, string | undefined>;
  waitForEnroll?: boolean;
  enrollTimeoutMs?: number;
}

export interface RunningSpoke {
  proc: Subprocess;
  pid: number;
  nodeId: string;
  workRoot: string;
  ledgerDb: string;
  getStdout(): string;
  getStderr(): string;
  waitForExit(timeoutMs?: number): Promise<AcrCommandResult>;
  stop(): Promise<number>;
  killSigkill(): Promise<number>;
}

export interface SpokeStatusRecord {
  spoke_id: string;
  host_os: string;
  arch: string;
  driver_id: string;
  supports_strict_vm: boolean;
  labels: string[];
  online: boolean;
  draining: boolean;
  fenced: boolean;
}

export interface JobStatusRecord {
  job_id: string;
  forge_id: string;
  repo_full_name: string;
  is_untrusted_fork: boolean;
  status: string;
  retry_count: number;
}

export interface LeaseStatusRecord {
  job_id: string;
  spoke_id: string;
  generation: number;
  phase: string;
  strict_vm_isolation: boolean;
}

export interface ClusterStatusSnapshot {
  cluster_id: string;
  spokes_total: number;
  spokes_online: number;
  jobs_queued: number;
  jobs_running: number;
  jobs_done: number;
  leases_active: number;
  leases_reclaiming: number;
  next_generation: number;
  spokes: SpokeStatusRecord[];
  jobs: JobStatusRecord[];
  leases: LeaseStatusRecord[];
}

export interface PkiBundle {
  pkiDir: string;
  hubKeyPath: string;
  hubPubPath: string;
}

interface TrackedProcess {
  label: string;
  stop: () => Promise<number>;
}

const trackedTempDirs: string[] = [];
const trackedProcesses: TrackedProcess[] = [];
const trackedCleanupCallbacks: Array<() => Promise<void> | void> = [];

/**
 * Resolves the compiled `acr` binary from `ACR_BIN` or defaults to `<repo>/.build/acr`.
 */
export function resolveAcrBin(): string {
  const configured = process.env.ACR_BIN?.trim();
  const binPath = configured
    ? path.resolve(configured)
    : path.join(REPO_ROOT, ".build", "acr");

  if (!fs.existsSync(binPath)) {
    throw new Error(
      `Compiled acr binary not found at ${binPath}. Build it first with: blood build acr_cli.main -o .build/acr`,
    );
  }
  return binPath;
}

/**
 * Creates and registers an isolated temporary directory that is automatically deleted by `cleanupE2e()`.
 */
export function createTempDir(prefix = "acr-e2e-"): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  trackedTempDirs.push(dir);
  return dir;
}

/**
 * Registers an arbitrary teardown callback (e.g. stopping a mock HTTP server) for `cleanupE2e()`.
 */
export function onE2eCleanup(fn: () => Promise<void> | void): void {
  trackedCleanupCallbacks.push(fn);
}

/**
 * Terminates all tracked background `acr` processes, runs cleanup hooks, and deletes all temporary directories.
 * Call inside `afterEach(...)` in every E2E test file.
 */
export async function cleanupE2e(): Promise<void> {
  const procs = trackedProcesses.splice(0, trackedProcesses.length).reverse();
  for (const p of procs) {
    try {
      await p.stop();
    } catch {
      // Best-effort cleanup
    }
  }

  const callbacks = trackedCleanupCallbacks
    .splice(0, trackedCleanupCallbacks.length)
    .reverse();
  for (const cb of callbacks) {
    try {
      await cb();
    } catch {
      // Best-effort cleanup
    }
  }

  const dirs = trackedTempDirs.splice(0, trackedTempDirs.length).reverse();
  for (const dir of dirs) {
    try {
      fs.rmSync(dir, { recursive: true, force: true });
    } catch {
      // Best-effort cleanup
    }
  }
}

function buildSpawnEnv(
  overrides?: Record<string, string | undefined>,
): Record<string, string> {
  const merged: Record<string, string> = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (v !== undefined) {
      merged[k] = v;
    }
  }
  if (overrides) {
    for (const [k, v] of Object.entries(overrides)) {
      if (v === undefined) {
        delete merged[k];
      } else {
        merged[k] = v;
      }
    }
  }
  return merged;
}

function attachStreamCollector(
  stream: ReadableStream<Uint8Array> | number | null | undefined,
): { getText: () => string; done: Promise<void> } {
  let buffer = "";
  if (!stream || typeof stream === "number") {
    return { getText: () => buffer, done: Promise.resolve() };
  }
  const reader = stream.getReader();
  const decoder = new TextDecoder();
  const done = (async () => {
    try {
      while (true) {
        const { value, done: eof } = await reader.read();
        if (eof) break;
        if (value) {
          buffer += decoder.decode(value, { stream: true });
        }
      }
      buffer += decoder.decode();
    } catch {
      // Stream closed when process exited or was killed
    }
  })();
  return { getText: () => buffer, done };
}

async function terminateSubprocess(
  proc: Subprocess,
  forceSigkill = false,
  graceMs = 1500,
): Promise<number> {
  if (proc.exitCode !== null) {
    return proc.exitCode;
  }

  try {
    if (forceSigkill) {
      proc.kill(9);
    } else {
      proc.kill("SIGTERM");
    }
  } catch {
    // Process may have exited concurrently
  }

  if (!forceSigkill) {
    const raced = await Promise.race([
      proc.exited.then((code) => ({ exited: true as const, code })),
      Bun.sleep(graceMs).then(() => ({ exited: false as const, code: -1 })),
    ]);
    if (raced.exited) {
      return raced.code;
    }
    try {
      proc.kill(9);
    } catch {
      // Ignore if already dead
    }
  }

  return await proc.exited;
}

/**
 * Runs a single `acr` CLI invocation to completion and captures `{ exitCode, stdout, stderr }`.
 */
export async function runAcr(
  args: string[],
  opts: RunAcrOptions = {},
): Promise<AcrCommandResult> {
  const bin = resolveAcrBin();
  const cwd = opts.cwd ?? createTempDir("acr-cmd-cwd-");
  const timeoutMs = opts.timeoutMs ?? 15_000;

  const proc = Bun.spawn([bin, ...args], {
    cwd,
    env: buildSpawnEnv(opts.env),
    stdin: "ignore",
    stdout: "pipe",
    stderr: "pipe",
  });

  const outCollector = attachStreamCollector(proc.stdout);
  const errCollector = attachStreamCollector(proc.stderr);

  let timedOut = false;
  const timer = setTimeout(() => {
    timedOut = true;
    try {
      proc.kill(9);
    } catch {
      // Ignore
    }
  }, timeoutMs);

  let exitCode: number;
  try {
    exitCode = await proc.exited;
    await Promise.all([outCollector.done, errCollector.done]);
  } finally {
    clearTimeout(timer);
  }

  if (timedOut) {
    throw new Error(
      `acr ${args.join(" ")} timed out after ${timeoutMs}ms.\nstdout:\n${outCollector.getText()}\nstderr:\n${errCollector.getText()}`,
    );
  }

  return {
    exitCode,
    stdout: outCollector.getText(),
    stderr: errCollector.getText(),
  };
}

/**
 * Initializes a cluster Ed25519 PKI directory via the real `acr pki init` command.
 */
export async function initClusterPki(baseDir?: string): Promise<PkiBundle> {
  const root = baseDir ?? createTempDir("acr-pki-");
  const pkiDir = path.join(root, "pki");
  const res = await runAcr(["pki", "init", "--out-dir", pkiDir]);
  if (res.exitCode !== 0) {
    throw new Error(
      `acr pki init failed (exit ${res.exitCode}):\nstdout: ${res.stdout}\nstderr: ${res.stderr}`,
    );
  }
  return {
    pkiDir,
    hubKeyPath: path.join(pkiDir, "hub.key"),
    hubPubPath: path.join(pkiDir, "hub.pub.json"),
  };
}

/**
 * Issues a signed Spoke join token JSON via the real `acr pki issue-join-token` command.
 */
export async function issueJoinToken(opts: {
  hubKeyPath: string;
  clusterId: string;
  spokeId: string;
  ttlSecs?: number;
}): Promise<string> {
  const args = [
    "pki",
    "issue-join-token",
    "--key",
    opts.hubKeyPath,
    "--cluster",
    opts.clusterId,
    "--spoke",
    opts.spokeId,
  ];
  if (opts.ttlSecs !== undefined) {
    args.push("--ttl", String(opts.ttlSecs));
  }
  const res = await runAcr(args);
  if (res.exitCode !== 0) {
    throw new Error(
      `acr pki issue-join-token failed (exit ${res.exitCode}):\nstdout: ${res.stdout}\nstderr: ${res.stderr}`,
    );
  }
  return res.stdout.trim();
}

/**
 * Starts a background `acr hub` daemon, waits for its bound `http://host:port` banner
 * and `/healthz` readiness probe, and tracks it for automatic teardown.
 */
export async function startAcrHub(
  opts: StartHubOptions = {},
): Promise<RunningHub> {
  const bin = resolveAcrBin();
  const tempDir = opts.tempDir ?? createTempDir("acr-hub-");
  const dbPath = opts.dbPath ?? path.join(tempDir, "hub-state.db");
  const hubKeyPath = opts.hubKeyPath ?? path.join(tempDir, "hub.key");
  const clusterId = opts.clusterId ?? "e2e-cluster";
  const pollMs = opts.pollMs ?? 50;
  const startupTimeoutMs = opts.startupTimeoutMs ?? 10_000;

  const args: string[] = ["hub"];
  if (opts.configPath) {
    args.push("--config", opts.configPath);
  }
  if (opts.listen !== null) {
    args.push("--listen", opts.listen ?? "127.0.0.1:0");
  }
  if (opts.dbPath || !opts.configPath) {
    args.push("--db", dbPath);
  }
  args.push("--hub-key", hubKeyPath);
  if (opts.clusterId || !opts.configPath) {
    args.push("--cluster", clusterId);
  }
  if (opts.allowLocalEnqueue) {
    args.push("--allow-local-enqueue");
  }
  args.push("--poll-ms", String(pollMs));
  if (opts.extraArgs) {
    args.push(...opts.extraArgs);
  }

  const proc = Bun.spawn([bin, ...args], {
    cwd: tempDir,
    env: buildSpawnEnv(opts.env),
    stdin: "ignore",
    stdout: "pipe",
    stderr: "pipe",
  });

  const outCollector = attachStreamCollector(proc.stdout);
  const errCollector = attachStreamCollector(proc.stderr);

  let stopped = false;
  const stop = async (): Promise<number> => {
    if (stopped && proc.exitCode !== null) {
      return proc.exitCode;
    }
    stopped = true;
    const code = await terminateSubprocess(proc, false);
    await Promise.all([outCollector.done, errCollector.done]);
    return code;
  };

  const killSigkill = async (): Promise<number> => {
    stopped = true;
    const code = await terminateSubprocess(proc, true);
    await Promise.all([outCollector.done, errCollector.done]);
    return code;
  };

  trackedProcesses.push({ label: `acr hub (${proc.pid})`, stop });

  const deadline = Date.now() + startupTimeoutMs;
  let hubUrl: string | null = null;
  const bannerRegex = /acr hub listening on (https?:\/\/[^\s]+)/;

  while (Date.now() < deadline) {
    const match = bannerRegex.exec(outCollector.getText());
    if (match && match[1]) {
      hubUrl = match[1];
      break;
    }
    if (proc.exitCode !== null) {
      await Promise.all([outCollector.done, errCollector.done]);
      throw new Error(
        `acr hub exited prematurely with code ${proc.exitCode}.\nstdout:\n${outCollector.getText()}\nstderr:\n${errCollector.getText()}`,
      );
    }
    await Bun.sleep(15);
  }

  if (!hubUrl) {
    await killSigkill();
    throw new Error(
      `Timed out waiting for 'acr hub listening on ...' after ${startupTimeoutMs}ms.\nstdout:\n${outCollector.getText()}\nstderr:\n${errCollector.getText()}`,
    );
  }

  // Confirm HTTP listener accepts /healthz requests before returning
  while (Date.now() < deadline) {
    try {
      const resp = await fetch(`${hubUrl}/healthz`);
      if (resp.ok) {
        break;
      }
    } catch {
      // Retry briefly until listener loop enters accept
    }
    await Bun.sleep(15);
  }

  return {
    proc,
    pid: proc.pid,
    hubUrl,
    dbPath,
    hubKeyPath,
    clusterId,
    getStdout: outCollector.getText,
    getStderr: errCollector.getText,
    stop,
    killSigkill,
  };
}

/**
 * Starts a background `acr spoke` worker daemon and optionally waits until enrollment succeeds.
 */
export async function startAcrSpoke(
  opts: StartSpokeOptions,
): Promise<RunningSpoke> {
  const bin = resolveAcrBin();
  const spokeTemp = createTempDir(`acr-spoke-${opts.nodeId}-`);
  const workRoot = opts.workRoot ?? path.join(spokeTemp, "work");
  const ledgerDb = opts.ledgerDb ?? path.join(spokeTemp, "spoke-ledger.db");
  const pollMs = opts.pollMs ?? 40;
  const driver = opts.driver ?? "exec_sandbox";

  // Persist inline JSON tokens to a 0600 file inside spokeTemp cleanly
  let joinTokenArg = opts.joinToken;
  if (opts.joinToken.trim().startsWith("{")) {
    const tokenFile = path.join(spokeTemp, "join-token.json");
    fs.writeFileSync(tokenFile, opts.joinToken, { mode: 0o600 });
    joinTokenArg = tokenFile;
  }

  const args: string[] = ["spoke"];
  if (opts.configPath) {
    args.push("--config", opts.configPath);
  }
  args.push(
    "--hub",
    opts.hubUrl,
    "--node-id",
    opts.nodeId,
    "--driver",
    driver,
    "--work-root",
    workRoot,
    "--ledger-db",
    ledgerDb,
    "--join-token",
    joinTokenArg,
    "--poll-ms",
    String(pollMs),
  );
  if (opts.clusterId) {
    args.push("--cluster", opts.clusterId);
  }
  if (opts.strictVm !== undefined) {
    args.push("--strict-vm", opts.strictVm ? "true" : "false");
  }
  if (opts.labels !== undefined) {
    args.push("--labels", opts.labels);
  }
  if (opts.runnerCmd !== undefined) {
    args.push("--runner-cmd", opts.runnerCmd);
  }
  if (opts.once) {
    args.push("--once");
  }
  if (opts.onceIdle) {
    args.push("--once-idle");
  }
  if (opts.extraArgs) {
    args.push(...opts.extraArgs);
  }

  const proc = Bun.spawn([bin, ...args], {
    cwd: spokeTemp,
    env: buildSpawnEnv(opts.env),
    stdin: "ignore",
    stdout: "pipe",
    stderr: "pipe",
  });

  const outCollector = attachStreamCollector(proc.stdout);
  const errCollector = attachStreamCollector(proc.stderr);

  const stop = async (): Promise<number> => {
    const code = await terminateSubprocess(proc, false);
    await Promise.all([outCollector.done, errCollector.done]);
    return code;
  };

  const killSigkill = async (): Promise<number> => {
    const code = await terminateSubprocess(proc, true);
    await Promise.all([outCollector.done, errCollector.done]);
    return code;
  };

  trackedProcesses.push({ label: `acr spoke ${opts.nodeId} (${proc.pid})`, stop });

  const waitForExit = async (timeoutMs = 15_000): Promise<AcrCommandResult> => {
    const raced = await Promise.race([
      proc.exited.then((code) => ({ done: true as const, code })),
      Bun.sleep(timeoutMs).then(() => ({ done: false as const, code: -1 })),
    ]);
    if (!raced.done) {
      await killSigkill();
      throw new Error(
        `acr spoke (${opts.nodeId}) did not exit within ${timeoutMs}ms.\nstdout:\n${outCollector.getText()}\nstderr:\n${errCollector.getText()}`,
      );
    }
    await Promise.all([outCollector.done, errCollector.done]);
    return {
      exitCode: raced.code,
      stdout: outCollector.getText(),
      stderr: errCollector.getText(),
    };
  };

  const shouldWaitEnroll = opts.waitForEnroll ?? true;
  if (shouldWaitEnroll) {
    const enrollDeadline = Date.now() + (opts.enrollTimeoutMs ?? 10_000);
    while (Date.now() < enrollDeadline) {
      if (outCollector.getText().includes("acr spoke enrolled")) {
        break;
      }
      if (proc.exitCode !== null) {
        await Promise.all([outCollector.done, errCollector.done]);
        if (
          proc.exitCode === 0 &&
          outCollector.getText().includes("acr spoke enrolled")
        ) {
          break;
        }
        throw new Error(
          `acr spoke (${opts.nodeId}) exited before enrollment with code ${proc.exitCode}.\nstdout:\n${outCollector.getText()}\nstderr:\n${errCollector.getText()}`,
        );
      }
      await Bun.sleep(15);
    }
    if (!outCollector.getText().includes("acr spoke enrolled")) {
      await killSigkill();
      throw new Error(
        `Timed out waiting for 'acr spoke enrolled' on ${opts.nodeId}.\nstdout:\n${outCollector.getText()}\nstderr:\n${errCollector.getText()}`,
      );
    }
  }

  return {
    proc,
    pid: proc.pid,
    nodeId: opts.nodeId,
    workRoot,
    ledgerDb,
    getStdout: outCollector.getText,
    getStderr: errCollector.getText,
    waitForExit,
    stop,
    killSigkill,
  };
}

/**
 * Queries `acr ctl --hub <hubUrl> --json status` via the real `acr` binary and parses its JSON response.
 */
export async function ctlStatus(hubUrl: string): Promise<ClusterStatusSnapshot> {
  const res = await runAcr(["ctl", "--hub", hubUrl, "--json", "status"]);
  if (res.exitCode !== 0) {
    throw new Error(
      `acr ctl status failed (exit ${res.exitCode}):\nstdout: ${res.stdout}\nstderr: ${res.stderr}`,
    );
  }
  return JSON.parse(res.stdout) as ClusterStatusSnapshot;
}

/**
 * Polls `ctlStatus(hubUrl)` until `predicate(status)` returns true or `timeoutMs` expires.
 */
export async function waitForStatus(
  hubUrl: string,
  predicate: (status: ClusterStatusSnapshot) => boolean,
  timeoutMs = 10_000,
): Promise<ClusterStatusSnapshot> {
  const deadline = Date.now() + timeoutMs;
  let lastStatus: ClusterStatusSnapshot | null = null;
  let lastErr: unknown = null;

  while (Date.now() < deadline) {
    try {
      lastStatus = await ctlStatus(hubUrl);
      if (predicate(lastStatus)) {
        return lastStatus;
      }
    } catch (err) {
      lastErr = err;
    }
    await Bun.sleep(40);
  }

  throw new Error(
    `Timed out after ${timeoutMs}ms waiting for cluster status predicate.\nLast status: ${JSON.stringify(lastStatus, null, 2)}\nLast error: ${String(lastErr)}`,
  );
}
