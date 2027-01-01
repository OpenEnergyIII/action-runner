import { onE2eCleanup } from "./acr-proc";

export interface QueuedScaleSetJobInput {
  jobId: string;
  repoFullName?: string;
  labels?: string[];
  requestLabels?: string[];
  isForkPullRequest?: boolean;
  ref?: string;
  baseRepository?: string;
  headRepository?: string;
  eventName?: string;
  encodedJitConfig?: string;
}

export interface AcquiredSessionRecord {
  sessionId: string;
  owner: string;
  scaleSetId: number;
  ownerName: string;
  authHeader: string | null;
  apiVersion: string | null;
}

export interface MintedJitRecord {
  owner: string;
  scaleSetId: number;
  runnerName: string;
  runnerGroupId: number;
  labels: string[];
  workFolder: string;
  encodedJitConfig: string;
}

export interface PollRequestRecord {
  lastMessageId: number;
  returnedMessageIds: number[];
}

interface InternalQueuedMessage {
  messageId: number;
  messageType: string;
  body: Record<string, unknown>;
}

export interface MockGitHubOptions {
  expectedApiToken?: string;
  queueAccessToken?: string;
}

export interface MockGitHubServer {
  port: number;
  baseUrl: string;
  acquiredSessions: AcquiredSessionRecord[];
  pollRequests: PollRequestRecord[];
  mintedJitConfigs: MintedJitRecord[];
  ackedMessageIds: number[];
  scaleSetForgeUrl(owner: string, scaleSetId: number): string;
  enqueueJob(input: QueuedScaleSetJobInput): number;
  enqueueCancel(jobId: string, repoFullName?: string): number;
  stop(): Promise<void>;
}

function jsonResponse(status: number, payload: unknown): Response {
  const body = JSON.stringify(payload);
  return new Response(body, {
    status,
    headers: {
      "Content-Type": "application/json",
    },
  });
}

/**
 * Starts a real local `Bun.serve` HTTP server on `127.0.0.1:0` implementing the
 * GitHub Actions Runner Scale Sets API endpoints consumed by `packages/acr_forge/github_scaleset.blood`:
 * - `POST   /orgs/:owner/actions/runner-scalesets/:id/sessions`
 * - `GET    /messages?lastMessageId=<n>`
 * - `DELETE /messages/:id`
 * - `POST   /orgs/:owner/actions/runner-scalesets/:id/generate-jitconfig`
 */
export function startMockGitHubServer(
  opts: MockGitHubOptions = {},
): MockGitHubServer {
  const expectedApiToken = opts.expectedApiToken;
  const queueAccessToken =
    opts.queueAccessToken ?? "mock-scaleset-queue-token-e2e";

  let nextMessageId = 1000;
  let nextSessionSeq = 1;
  let nextRunnerId = 9000;

  const activeMessages: InternalQueuedMessage[] = [];
  const customJitByRunnerName = new Map<string, string>();
  const acquiredSessions: AcquiredSessionRecord[] = [];
  const pollRequests: PollRequestRecord[] = [];
  const mintedJitConfigs: MintedJitRecord[] = [];
  const ackedMessageIds: number[] = [];

  const checkBearer = (req: Request, expected?: string): Response | null => {
    const auth = req.headers.get("authorization");
    if (!auth || !auth.startsWith("Bearer ")) {
      return jsonResponse(401, { message: "missing Bearer token" });
    }
    if (expected !== undefined) {
      const token = auth.slice("Bearer ".length).trim();
      if (token !== expected) {
        return jsonResponse(401, { message: "invalid Bearer token" });
      }
    }
    return null;
  };

  const server = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    async fetch(req: Request): Promise<Response> {
      const url = new URL(req.url);
      const pathname = url.pathname;
      const method = req.method.toUpperCase();

      // 1. POST /orgs/:owner/actions/runner-scalesets/:id/sessions
      const sessionMatch =
        /^\/orgs\/([^/]+)\/actions\/runner-scalesets\/(\d+)\/sessions$/.exec(
          pathname,
        );
      if (method === "POST" && sessionMatch) {
        const authErr = checkBearer(req, expectedApiToken);
        if (authErr) return authErr;

        const owner = sessionMatch[1]!;
        const scaleSetId = Number(sessionMatch[2]!);
        let ownerName = "acr-hub";
        try {
          const parsed = (await req.json()) as {
            ownerName?: string;
            owner_name?: string;
          };
          ownerName = parsed.ownerName ?? parsed.owner_name ?? ownerName;
        } catch {
          return jsonResponse(400, { message: "invalid session request JSON" });
        }

        const sessionId = `mock-session-${nextSessionSeq++}`;
        const baseUrl = `http://127.0.0.1:${server.port}`;
        acquiredSessions.push({
          sessionId,
          owner,
          scaleSetId,
          ownerName,
          authHeader: req.headers.get("authorization"),
          apiVersion: req.headers.get("x-github-api-version"),
        });

        return jsonResponse(200, {
          sessionId,
          ownerName,
          messageQueueUrl: `${baseUrl}/messages`,
          messageQueueAccessToken: queueAccessToken,
        });
      }

      // 2. GET /messages?lastMessageId=<id>
      if (method === "GET" && pathname === "/messages") {
        const authErr = checkBearer(req, queueAccessToken);
        if (authErr) return authErr;

        const rawLast = url.searchParams.get("lastMessageId") ?? "0";
        const lastMessageId = Number.isFinite(Number(rawLast))
          ? Number(rawLast)
          : 0;
        const pending = activeMessages.filter(
          (m) => m.messageId > lastMessageId,
        );

        pollRequests.push({
          lastMessageId,
          returnedMessageIds: pending.map((m) => m.messageId),
        });

        if (pending.length === 0) {
          return new Response("", { status: 202 });
        }

        return jsonResponse(200, {
          count: pending.length,
          value: pending.map((m) => ({
            messageId: m.messageId,
            messageType: m.messageType,
            body: m.body,
          })),
        });
      }

      // 3. DELETE /messages/:id
      const ackMatch = /^\/messages\/(\d+)$/.exec(pathname);
      if (method === "DELETE" && ackMatch) {
        const authErr = checkBearer(req, queueAccessToken);
        if (authErr) return authErr;

        const messageId = Number(ackMatch[1]!);
        ackedMessageIds.push(messageId);
        const idx = activeMessages.findIndex((m) => m.messageId === messageId);
        if (idx >= 0) {
          activeMessages.splice(idx, 1);
        }
        return jsonResponse(200, { ok: true });
      }

      // 4. POST /orgs/:owner/actions/runner-scalesets/:id/generate-jitconfig
      const jitMatch =
        /^\/orgs\/([^/]+)\/actions\/runner-scalesets\/(\d+)\/generate-jitconfig$/.exec(
          pathname,
        );
      if (method === "POST" && jitMatch) {
        const authErr = checkBearer(req, expectedApiToken);
        if (authErr) return authErr;

        const owner = jitMatch[1]!;
        const scaleSetId = Number(jitMatch[2]!);
        let parsed: {
          name?: string;
          runner_group_id?: number;
          runnerGroupId?: number;
          labels?: string[];
          work_folder?: string;
          workFolder?: string;
        };
        try {
          parsed = (await req.json()) as typeof parsed;
        } catch {
          return jsonResponse(400, { message: "invalid generate-jitconfig JSON" });
        }

        const runnerName = (parsed.name ?? "").trim();
        if (!runnerName) {
          return jsonResponse(422, { message: "runner name is required" });
        }

        const runnerGroupId =
          parsed.runner_group_id ?? parsed.runnerGroupId ?? 1;
        const labels = parsed.labels ?? ["self-hosted"];
        const workFolder = parsed.work_folder ?? parsed.workFolder ?? "_work";
        const encodedJitConfig =
          customJitByRunnerName.get(runnerName) ??
          Buffer.from(`synthetic-jit:${owner}:${scaleSetId}:${runnerName}`).toString(
            "base64",
          );

        const runnerId = ++nextRunnerId;
        mintedJitConfigs.push({
          owner,
          scaleSetId,
          runnerName,
          runnerGroupId,
          labels,
          workFolder,
          encodedJitConfig,
        });

        return jsonResponse(200, {
          runner: {
            id: runnerId,
            name: runnerName,
          },
          encodedJITConfig: encodedJitConfig,
        });
      }

      return jsonResponse(404, {
        message: `unhandled mock GitHub route: ${method} ${pathname}`,
      });
    },
  });

  let stopped = false;
  const stop = async (): Promise<void> => {
    if (stopped) return;
    stopped = true;
    await server.stop(true);
  };

  onE2eCleanup(stop);

  const baseUrl = `http://127.0.0.1:${server.port}`;

  return {
    port: server.port,
    baseUrl,
    acquiredSessions,
    pollRequests,
    mintedJitConfigs,
    ackedMessageIds,
    scaleSetForgeUrl(owner: string, scaleSetId: number): string {
      return `${baseUrl}/orgs/${owner}/actions/runner-scalesets/${scaleSetId}`;
    },
    enqueueJob(input: QueuedScaleSetJobInput): number {
      const messageId = ++nextMessageId;
      const repo = input.repoFullName ?? "example-org/demo-repo";
      const isFork = input.isForkPullRequest ?? false;
      const labels = input.labels ?? ["self-hosted"];
      const requestLabels = input.requestLabels ?? labels;
      const baseRepository = input.baseRepository ?? repo;
      const headRepository =
        input.headRepository ??
        (isFork ? "external-contributor/demo-repo" : repo);

      if (input.encodedJitConfig !== undefined) {
        customJitByRunnerName.set(`acr-${input.jobId}`, input.encodedJitConfig);
      }

      activeMessages.push({
        messageId,
        messageType: "JobAssigned",
        body: {
          jobId: input.jobId,
          runnerRequestId: messageId,
          jobDisplayName: `ci (${input.jobId})`,
          repositoryName: repo,
          baseRepository,
          headRepository,
          ref: input.ref ?? (isFork ? "refs/pull/42/merge" : "refs/heads/main"),
          eventName: input.eventName ?? (isFork ? "pull_request" : "push"),
          isForkPullRequest: isFork,
          labels,
          requestLabels,
        },
      });
      return messageId;
    },
    enqueueCancel(jobId: string, repoFullName = "example-org/demo-repo"): number {
      const messageId = ++nextMessageId;
      activeMessages.push({
        messageId,
        messageType: "JobCancelled",
        body: {
          jobId,
          repositoryName: repoFullName,
        },
      });
      return messageId;
    },
    stop,
  };
}
