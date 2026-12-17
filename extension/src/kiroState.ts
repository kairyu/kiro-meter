// The ONLY module that parses Kiro's on-disk state. That format is undocumented
// and can change, so every field is treated as optional and every read can fail.
// See .kiro/steering/state-sources.md for what is known about the layout.

import { createHash } from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";

export type KiroMeterStatus =
  | "idle"
  | "running"
  | "waiting"
  | "workflow-running"
  | "workflow-needs-you"
  | "workflow-failed"
  | "workflow-done"
  /** Set by UncheckedTracker (unchecked.ts), never by readKiroStatus. */
  | "done-unchecked";

export interface KiroStatus {
  status: KiroMeterStatus;
  detail?: string;
}

/** One of this window's live sessions, as UncheckedTracker needs it. */
export interface SessionSnapshot {
  id: string;
  status?: string;
  title?: string;
  /** A chat the user started, not a workflow step or sub-agent session. */
  userFacing: boolean;
}

export interface KiroState extends KiroStatus {
  sessions: SessionSnapshot[];
  /** Workflows of this window that completed within RECENT_WORKFLOW_MS, newest last. */
  finishedWorkflows: FinishedWorkflow[];
}

export interface FinishedWorkflow {
  /** The run's folder name (wf_...). */
  id: string;
  name: string;
}

export interface KiroStateInput {
  /** Usually ~/.kiro */
  kiroHome: string;
  /** Directory where the optional approval hook drops its payloads. */
  hookDir: string;
  workspacePaths: string[];
  now?: number;
  /** Injectable for tests. */
  isPidAlive?: (pid: number) => boolean;
}

/** A finished/failed workflow keeps showing for this long after its last update. */
export const RECENT_WORKFLOW_MS = 10 * 60 * 1000;
/** Hook payloads older than this are ignored (and may be cleaned up). */
export const HOOK_MAX_AGE_MS = 60 * 60 * 1000;
/** Session activity this long after an approval request means it was answered. */
const APPROVAL_SLACK_MS = 2000;

const PRIORITY: KiroMeterStatus[] = [
  "waiting",
  "workflow-needs-you",
  "workflow-failed",
  "workflow-running",
  "running",
  "workflow-done",
  "idle",
];

export function workspaceHash(workspacePath: string): string {
  return createHash("sha256").update(workspacePath).digest("hex").slice(0, 16);
}

function readJson(file: string): any {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return undefined;
  }
}

function mtimeMs(file: string): number {
  try {
    return fs.statSync(file).mtimeMs;
  } catch {
    return 0;
  }
}

function listDir(dir: string): string[] {
  try {
    return fs.readdirSync(dir);
  } catch {
    return [];
  }
}

function str(v: unknown): string | undefined {
  return typeof v === "string" && v.length > 0 ? v : undefined;
}

interface SessionInfo {
  id: string;
  status?: string;
  title?: string;
  lastActivityMs: number;
  /** An approval or question Kiro is waiting on, from the tail of messages.jsonl. */
  pending?: string;
  /** The sessions/<hash> folder it lives in, where its workflows live too. */
  hash: string;
  userFacing: boolean;
}

/**
 * Workflow step sessions have an agentMode like "wf-coder" and, like sub-agent sessions,
 * a rootConversationId pointing at the chat that started them (observed Kiro 1.7.25).
 */
function isUserFacing(data: any, id: string): boolean {
  const mode = str(data.agentMode);
  if (mode?.startsWith("wf-")) return false;
  const root = str(data.rootConversationId);
  return root === undefined || root === id;
}

/** How much of the end of messages.jsonl to read. The file can be hundreds of MB; while
 * Kiro waits for an answer it only appends a few metadata lines after the request. */
export const MESSAGES_TAIL_BYTES = 256 * 1024;

/** messages.jsonl entries Kiro writes while a request is still unanswered. */
const IDLE_ENTRY_TYPES = new Set(["session_metadata", "usage_summary", "steering_inclusion"]);

function readTail(file: string, bytes: number): string {
  let fd: number | undefined;
  try {
    fd = fs.openSync(file, "r");
    const size = fs.fstatSync(fd).size;
    const len = Math.min(size, bytes);
    const buf = Buffer.alloc(len);
    fs.readSync(fd, buf, 0, len, size - len);
    return buf.toString("utf8");
  } catch {
    return "";
  } finally {
    if (fd !== undefined) fs.closeSync(fd);
  }
}

/**
 * Kiro appends {"payload":{"type":"pending_interaction","interactionType":"tool_approval",
 * "toolCallId":...}} when it asks the user, and "interaction_resolved" with the same
 * toolCallId once answered (verified Kiro 1.7.25). Returns the interactionType of the
 * newest request that has no answer yet.
 */
export function pendingInteraction(messagesFile: string, tailBytes = MESSAGES_TAIL_BYTES): string | undefined {
  const text = readTail(messagesFile, tailBytes);
  if (!text.includes("pending_interaction")) return undefined;
  // Waiting means the newest request is followed by nothing but bookkeeping. An answer is
  // usually an `interaction_resolved` entry, but in workflow step sessions Kiro sometimes
  // writes only the tool's result and carries on (observed Kiro 1.7.25), so any later
  // tool result, message or turn boundary also counts as answered.
  let waiting: string | undefined;
  // The first line is usually cut off by the tail window; JSON.parse skips it.
  for (const line of text.split("\n")) {
    if (!line) continue;
    let p: any;
    try {
      p = JSON.parse(line)?.payload;
    } catch {
      continue;
    }
    const type = str(p?.type);
    if (type === "pending_interaction") waiting = str(p.interactionType) ?? "question";
    else if (type && !IDLE_ENTRY_TYPES.has(type)) waiting = undefined;
  }
  return waiting;
}

export function isPidAlive(pid: number): boolean {
  try {
    process.kill(pid, 0);
    return true;
  } catch (err) {
    return (err as NodeJS.ErrnoException).code === "EPERM";
  }
}

/**
 * Sessions held by a live Kiro IDE process. The lease pid is Kiro's agent host, which is a
 * sibling of our extension host (verified Kiro 1.7.25), not the same process, so it cannot
 * tell windows apart. Callers narrow the result to this window by workspace hash.
 */
function liveIdeSessionIds(kiroHome: string, alive: (pid: number) => boolean): string[] {
  const leaseDir = path.join(kiroHome, "session-leases");
  const ids: string[] = [];
  for (const name of listDir(leaseDir)) {
    if (!name.startsWith("sess_") || !name.endsWith(".lease")) continue;
    const lease = readJson(path.join(leaseDir, name));
    if (!lease || typeof lease.pid !== "number" || !alive(lease.pid)) continue;
    if (lease.clientName !== undefined && lease.clientName !== "kiro-ide") continue;
    ids.push(name.slice(0, -".lease".length));
  }
  return ids;
}

/**
 * Where a session's folder lives: sessions/<hash>/<id>. For a single-folder window the
 * hash is workspaceHash(folder). A multi-root (.code-workspace) window files its sessions
 * under a hash that is none of its folders' hashes (observed Kiro 1.7.25, derivation
 * unknown), so other sessions are found by scanning and matched to this window by the
 * workspacePaths recorded in session.json. Found folders are cached; a session never moves.
 */
const sessionDirCache = new Map<string, string>();

function sessionDir(kiroHome: string, hashes: string[], id: string): string | undefined {
  for (const hash of hashes) {
    const dir = path.join(kiroHome, "sessions", hash, id);
    if (fs.existsSync(path.join(dir, "session.json"))) return dir;
  }
  const key = kiroHome + "\0" + id;
  const cached = sessionDirCache.get(key);
  if (cached && fs.existsSync(path.join(cached, "session.json"))) return cached;
  const root = path.join(kiroHome, "sessions");
  for (const hash of listDir(root)) {
    const dir = path.join(root, hash, id);
    if (fs.existsSync(path.join(dir, "session.json"))) {
      sessionDirCache.set(key, dir);
      return dir;
    }
  }
  return undefined;
}

/** The session belongs to this window when its recorded folders are this window's. */
function sameFolders(recorded: unknown, workspacePaths: string[]): boolean {
  if (!Array.isArray(recorded) || recorded.length === 0) return false;
  const mine = new Set(workspacePaths);
  return recorded.length === mine.size && recorded.every((p) => typeof p === "string" && mine.has(p));
}

function readSessions(kiroHome: string, hashes: string[], ids: string[], workspacePaths: string[]): SessionInfo[] {
  const out: SessionInfo[] = [];
  for (const id of ids) {
    {
      const dir = sessionDir(kiroHome, hashes, id);
      if (!dir) continue;
      const sessionFile = path.join(dir, "session.json");
      const data = readJson(sessionFile);
      if (!data) continue;
      const byHash = hashes.includes(path.basename(path.dirname(dir)));
      if (!byHash && !sameFolders(data.workspacePaths ?? data.rootPaths, workspacePaths)) continue;
      const messages = path.join(dir, "messages.jsonl");
      const status = str(data.status);
      out.push({
        id,
        status,
        title: str(data.title),
        lastActivityMs: Math.max(mtimeMs(sessionFile), mtimeMs(messages)),
        pending: status === "in_progress" ? pendingInteraction(messages) : undefined,
        hash: path.basename(path.dirname(dir)),
        userFacing: isUserFacing(data, id),
      });
    }
  }
  return out;
}

interface Leaf {
  status?: string;
  agentName?: string;
  nodeId?: string;
}

function leaves(node: any, acc: Leaf[] = []): Leaf[] {
  if (!node || typeof node !== "object") return acc;
  const children = Array.isArray(node.children) ? node.children : [];
  if (children.length === 0) {
    acc.push({ status: str(node.status), agentName: str(node.agentName), nodeId: str(node.nodeId) });
  } else {
    for (const c of children) leaves(c, acc);
  }
  return acc;
}

function workflowCandidate(state: any, ageMs: number): KiroStatus | undefined {
  const name = str(state.runLabel) ?? str(state.workflowName) ?? str(state.workflowId) ?? "workflow";
  const steps = leaves(state.root);
  const total = steps.length;
  const done = steps.filter((s) => s.status === "completed" || s.status === "skipped").length;
  const current = steps.find((s) => s.status === "running" || s.status === "paused" || s.status === "failed");
  let detail = name;
  if (total > 0) {
    const index = current ? steps.indexOf(current) + 1 : done;
    detail += `, step ${index}/${total}`;
  }
  const who = current?.agentName ?? current?.nodeId;
  if (who) detail += ` (${who})`;

  switch (state.status) {
    case "running":
      return { status: "workflow-running", detail };
    case "paused":
      return { status: "workflow-needs-you", detail };
    case "failed":
      return ageMs <= RECENT_WORKFLOW_MS ? { status: "workflow-failed", detail } : undefined;
    case "completed":
      return ageMs <= RECENT_WORKFLOW_MS ? { status: "workflow-done", detail: name } : undefined;
    default:
      return undefined;
  }
}

type WorkflowStatus = KiroStatus & { workflowId: string; at: number };

function readWorkflows(kiroHome: string, hashes: string[], sessionIds: Set<string>, now: number): WorkflowStatus[] {
  const out: WorkflowStatus[] = [];
  for (const hash of hashes) {
    const wfRoot = path.join(kiroHome, "sessions", hash, "workflows");
    for (const name of listDir(wfRoot)) {
      if (!name.startsWith("wf_")) continue;
      const file = path.join(wfRoot, name, "workflow-state.json");
      const state = readJson(file);
      if (!state) continue;
      const parent = str(state.parentSessionId);
      if (!parent || !sessionIds.has(parent)) continue;
      const c = workflowCandidate(state, now - mtimeMs(file));
      if (c) out.push({ ...c, workflowId: name, at: mtimeMs(file) });
    }
  }
  return out;
}

/** True when the optional hook recorded an approval request that nothing has followed yet. */
function isWaitingForApproval(hookDir: string, session: SessionInfo, now: number): boolean {
  if (session.status !== "in_progress") return false;
  for (const name of listDir(hookDir)) {
    if (!name.endsWith(".json")) continue;
    const file = path.join(hookDir, name);
    const at = mtimeMs(file);
    if (now - at > HOOK_MAX_AGE_MS) continue;
    let text: string;
    try {
      text = fs.readFileSync(file, "utf8");
    } catch {
      continue;
    }
    if (!text.includes(session.id)) continue;
    if (session.lastActivityMs <= at + APPROVAL_SLACK_MS) return true;
  }
  return false;
}

export function readKiroStatus(input: KiroStateInput): KiroState {
  const now = input.now ?? Date.now();
  const hashes = [...new Set(input.workspacePaths.map(workspaceHash))];
  if (hashes.length === 0) return { status: "idle", sessions: [], finishedWorkflows: [] };

  const sessions = readSessions(
    input.kiroHome, hashes, liveIdeSessionIds(input.kiroHome, input.isPidAlive ?? isPidAlive), input.workspacePaths);
  const ids = sessions.map((s) => s.id);

  const candidates: KiroStatus[] = [];
  for (const s of sessions) {
    if (s.pending || isWaitingForApproval(input.hookDir, s, now)) {
      candidates.push({ status: "waiting", detail: s.title });
    } else if (s.status === "in_progress") {
      candidates.push({ status: "running", detail: s.title });
    }
  }
  const folders = [...new Set([...hashes, ...sessions.map((s) => s.hash)])];
  const workflows = readWorkflows(input.kiroHome, folders, new Set(ids), now);
  for (const { workflowId: _id, at: _at, ...c } of workflows) candidates.push(c);
  const finishedWorkflows = workflows
    .filter((w) => w.status === "workflow-done")
    .sort((a, b) => a.at - b.at)
    .map((w) => ({ id: w.workflowId, name: w.detail ?? "workflow" }));

  const snapshots = sessions.map(({ id, status, title, userFacing }) => ({ id, status, title, userFacing }));
  for (const p of PRIORITY) {
    const hit = candidates.find((c) => c.status === p);
    if (hit) return { ...hit, sessions: snapshots, finishedWorkflows };
  }
  return { status: "idle", sessions: snapshots, finishedWorkflows };
}

/** Delete hook payloads older than HOOK_MAX_AGE_MS. Safe to call from every window. */
export function cleanupHookDir(hookDir: string, now = Date.now()): void {
  for (const name of listDir(hookDir)) {
    const file = path.join(hookDir, name);
    if (now - mtimeMs(file) > HOOK_MAX_AGE_MS) {
      try {
        fs.unlinkSync(file);
      } catch {
        // another window got it first
      }
    }
  }
}
