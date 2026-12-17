import { strict as assert } from "node:assert";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { test } from "node:test";
import {
  KiroState,
  KiroStatus,
  pendingInteraction,
  readKiroStatus,
  RECENT_WORKFLOW_MS,
  workspaceHash,
} from "../src/kiroState";
import { UncheckedTracker } from "../src/unchecked";
import { colorFromName, readBuildStamp, readGitBranch } from "../src/windowInfo";

const WS = "/Users/me/ghq/github.com/kairyu/kiro-meter";
const PID = 4242;

function setup() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "kiro-meter-"));
  const kiroHome = path.join(root, "kiro");
  const hookDir = path.join(root, "hooks");
  fs.mkdirSync(path.join(kiroHome, "session-leases"), { recursive: true });
  fs.mkdirSync(hookDir, { recursive: true });
  const hash = workspaceHash(WS);
  const write = (rel: string, data: unknown) => {
    const f = path.join(kiroHome, rel);
    fs.mkdirSync(path.dirname(f), { recursive: true });
    fs.writeFileSync(f, typeof data === "string" ? data : JSON.stringify(data));
    return f;
  };
  const session = (id: string, status: string, pid = PID, clientName = "kiro-ide") => {
    write(`session-leases/${id}.lease`, { v: 1, pid, parentPid: 1, clientName });
    return write(`sessions/${hash}/${id}/session.json`, { id, status, title: `title ${id}` });
  };
  const workflow = (id: string, state: object) => write(`sessions/${hash}/workflows/${id}/workflow-state.json`, state);
  const readState = (now?: number) =>
    readKiroStatus({ kiroHome, hookDir, workspacePaths: [WS], now, isPidAlive: (p) => p === PID });
  const read = (now?: number) => statusOnly(readState(now));
  return { kiroHome, hookDir, session, workflow, read, readState, write };
}

/** The status and detail, without the session list. */
function statusOnly(s: KiroState): KiroStatus {
  const { sessions: _sessions, finishedWorkflows: _finished, ...rest } = s;
  return rest;
}

function setMtime(file: string, ms: number) {
  fs.utimesSync(file, ms / 1000, ms / 1000);
}

// Kiro files a folder's sessions under ~/.kiro/sessions/<first 16 hex chars of sha256 of
// the absolute folder path> (checked against real folders on Kiro 1.7.25). The expected
// value is a known answer computed outside this code: printf %s <path> | shasum -a 256.
test("workspaceHash matches Kiro's sha256 prefix", () => {
  assert.equal(workspaceHash("/Users/me/projects/weather-app"), "f9c5615769db9679");
});

test("idle when there is nothing", () => {
  assert.deepEqual(setup().read(), { status: "idle" });
});

test("running when an own session is in_progress", () => {
  const s = setup();
  s.session("sess_a", "idle");
  s.session("sess_b", "in_progress");
  assert.deepEqual(s.read(), { status: "running", detail: "title sess_b" });
});

test("ignores dead leases, CLI sessions and other workspaces", () => {
  const s = setup();
  s.session("sess_dead", "in_progress", 999);
  s.session("sess_cli", "in_progress", PID, "kiro-cli");
  s.write("session-leases/sess_elsewhere.lease", { v: 1, pid: PID, clientName: "kiro-ide" });
  s.write(`sessions/${workspaceHash("/some/other/repo")}/sess_elsewhere/session.json`, { status: "in_progress" });
  assert.equal(s.read().status, "idle");
});

test("waiting when hook payload mentions the session and nothing followed", () => {
  const s = setup();
  const sf = s.session("sess_w", "in_progress");
  const now = Date.now();
  setMtime(sf, now - 10_000);
  const hook = path.join(s.hookDir, "1.json");
  fs.writeFileSync(hook, JSON.stringify({ hook_event_name: "PermissionRequest", session_id: "sess_w" }));
  setMtime(hook, now - 5_000);
  assert.equal(s.read(now).status, "waiting");

  // session moved on after the request => no longer waiting
  setMtime(sf, now);
  assert.equal(s.read(now).status, "running");
});

test("workflow statuses with step progress", () => {
  const s = setup();
  s.session("sess_p", "idle");
  s.workflow("wf_1", {
    status: "running",
    runLabel: "investigate-dock",
    parentSessionId: "sess_p",
    root: {
      type: "sequence",
      children: [
        { nodeId: "a", status: "completed" },
        { nodeId: "b", status: "running", agentName: "wf-coder" },
        { nodeId: "c", status: "pending" },
      ],
    },
  });
  assert.deepEqual(s.read(), { status: "workflow-running", detail: "investigate-dock, step 2/3 (wf-coder)" });
});

test("paused workflow beats running chat; unrelated workflows ignored", () => {
  const s = setup();
  s.session("sess_p", "in_progress");
  s.workflow("wf_other", { status: "paused", parentSessionId: "sess_someone_else", root: {} });
  assert.equal(s.read().status, "running");
  s.workflow("wf_mine", { status: "paused", workflowName: "goal", parentSessionId: "sess_p", root: { nodeId: "x", status: "paused" } });
  assert.deepEqual(s.read(), { status: "workflow-needs-you", detail: "goal, step 1/1 (x)" });
});

test("finished workflows show only while recent", () => {
  const s = setup();
  s.session("sess_p", "idle");
  const f = s.workflow("wf_done", { status: "completed", workflowName: "ralph", parentSessionId: "sess_p", root: {} });
  const now = Date.now();
  setMtime(f, now - 1000);
  assert.deepEqual(s.read(now), { status: "workflow-done", detail: "ralph" });
  setMtime(f, now - RECENT_WORKFLOW_MS - 1000);
  assert.equal(s.read(now).status, "idle");
});

test("garbage files do not throw", () => {
  const s = setup();
  s.write("session-leases/sess_x.lease", "{not json");
  s.session("sess_y", "in_progress");
  s.write(`sessions/${workspaceHash(WS)}/workflows/wf_bad/workflow-state.json`, "[");
  assert.equal(s.read().status, "running");
});

test("readGitBranch handles normal repos and worktrees", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "kiro-meter-git-"));
  fs.mkdirSync(path.join(root, "repo", ".git"), { recursive: true });
  fs.writeFileSync(path.join(root, "repo", ".git", "HEAD"), "ref: refs/heads/feature/x\n");
  assert.equal(readGitBranch(path.join(root, "repo")), "feature/x");

  fs.mkdirSync(path.join(root, "repo", ".git", "worktrees", "wt"), { recursive: true });
  fs.writeFileSync(path.join(root, "repo", ".git", "worktrees", "wt", "HEAD"), "0123456789abcdef\n");
  fs.mkdirSync(path.join(root, "wt"));
  fs.writeFileSync(path.join(root, "wt", ".git"), `gitdir: ${path.join(root, "repo", ".git", "worktrees", "wt")}\n`);
  assert.equal(readGitBranch(path.join(root, "wt")), "0123456");

  assert.equal(readGitBranch(path.join(root, "nope")), undefined);
});

test("colorFromName is stable hex", () => {
  assert.match(colorFromName("anyway-connect"), /^#[0-9a-f]{6}$/);
  assert.equal(colorFromName("a"), colorFromName("a"));
});

test("readBuildStamp finds the stamp in a bundle and tolerates missing files", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "kiro-meter-stamp-"));
  const bundle = path.join(dir, "extension.js");
  fs.writeFileSync(bundle, 'var x = 1;\nconst BUILD = "kiro-meter-build:m4x9k2";\n');
  assert.equal(readBuildStamp(bundle), "kiro-meter-build:m4x9k2");
  assert.equal(readBuildStamp(path.join(dir, "missing.js")), undefined);
});

test("waiting while messages.jsonl ends with an unanswered tool approval", () => {
  const s = setup();
  const sf = s.session("sess_q", "in_progress");
  const log = path.join(path.dirname(sf), "messages.jsonl");
  const line = (payload: object) => JSON.stringify({ id: "x", timestamp: "t", payload }) + "\n";
  fs.writeFileSync(
    log,
    line({ type: "tool_call", toolCallId: "a" }) +
      line({ type: "pending_interaction", interactionType: "tool_approval", toolCallId: "a" }) +
      line({ type: "interaction_resolved", toolCallId: "a", outcome: "selected" }) +
      line({ type: "pending_interaction", interactionType: "tool_approval", toolCallId: "b" }) +
      line({ type: "session_metadata", key: "creditSplit" }),
  );
  assert.deepEqual(s.read(), { status: "waiting", detail: "title sess_q" });

  fs.appendFileSync(log, line({ type: "interaction_resolved", toolCallId: "b", outcome: "selected" }));
  assert.equal(s.read().status, "running");
});

test("pendingInteraction reads only the tail and tolerates a cut-off first line", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "kiro-meter-tail-"));
  const log = path.join(dir, "messages.jsonl");
  const filler = JSON.stringify({ payload: { type: "assistant", content: "x".repeat(5000) } }) + "\n";
  const pending = JSON.stringify({ payload: { type: "pending_interaction", interactionType: "tool_approval", toolCallId: "z" } }) + "\n";
  fs.writeFileSync(log, filler.repeat(3) + pending);
  assert.equal(pendingInteraction(log, 6000), "tool_approval");
  assert.equal(pendingInteraction(path.join(dir, "missing.jsonl")), undefined);
});

test("multi-root window: session and workflow live under a hash that is none of its folders", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "kiro-meter-multi-"));
  const kiroHome = path.join(root, "kiro");
  const hookDir = path.join(root, "hooks");
  const folders = ["/ws/a", "/ws/b"];
  const write = (rel: string, data: unknown) => {
    const f = path.join(kiroHome, rel);
    fs.mkdirSync(path.dirname(f), { recursive: true });
    fs.writeFileSync(f, JSON.stringify(data));
  };
  write("session-leases/sess_m.lease", { pid: PID, clientName: "kiro-ide" });
  write("sessions/c5e23c0d7031bfdd/sess_m/session.json", { status: "idle", title: "t", workspacePaths: folders });
  write("sessions/c5e23c0d7031bfdd/workflows/wf_1/workflow-state.json", {
    status: "running",
    runLabel: "fix-things",
    parentSessionId: "sess_m",
    root: { children: [{ nodeId: "a", status: "completed" }, { nodeId: "b", status: "running", agentName: "wf-coder" }] },
  });
  // A different window whose folders overlap must not pick it up.
  write("session-leases/sess_other.lease", { pid: PID, clientName: "kiro-ide" });
  write("sessions/0000000000000000/sess_other/session.json", { status: "in_progress", workspacePaths: ["/ws/a"] });
  const read = (ws: string[]) =>
    statusOnly(readKiroStatus({ kiroHome, hookDir, workspacePaths: ws, isPidAlive: (p) => p === PID }));
  assert.deepEqual(read(folders), { status: "workflow-running", detail: "fix-things, step 2/2 (wf-coder)" });
  assert.equal(read(["/ws/b"]).status, "idle");
});

test("an approval answered without interaction_resolved (workflow steps) stops waiting", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "kiro-meter-step-"));
  const log = path.join(dir, "messages.jsonl");
  const line = (payload: object) => JSON.stringify({ payload }) + "\n";
  fs.writeFileSync(
    log,
    line({ type: "pending_interaction", interactionType: "tool_approval", toolCallId: "run_command_toolu_x" }) +
      line({ type: "session_metadata", key: "creditSplit" }),
  );
  assert.equal(pendingInteraction(log), "tool_approval");
  fs.appendFileSync(log, line({ type: "tool_result", toolCallId: "toolu_x" }) + line({ type: "turn_end" }));
  assert.equal(pendingInteraction(log), undefined);
});

test("sessions are listed, and workflow steps and sub-agents are not user-facing", () => {
  const s = setup();
  s.session("sess_chat", "in_progress");
  s.write(`session-leases/sess_step.lease`, { pid: PID, clientName: "kiro-ide" });
  s.write(`sessions/${workspaceHash(WS)}/sess_step/session.json`, {
    status: "in_progress", agentMode: "wf-coder", rootConversationId: "sess_chat",
  });
  s.write(`session-leases/sess_sub.lease`, { pid: PID, clientName: "kiro-ide" });
  s.write(`sessions/${workspaceHash(WS)}/sess_sub/session.json`, {
    status: "idle", agentMode: "vibe", rootConversationId: "sess_chat",
  });
  const byId = Object.fromEntries(s.readState().sessions.map((x) => [x.id, x.userFacing]));
  assert.deepEqual(byId, { sess_chat: true, sess_step: false, sess_sub: false });
});

test("a turn that finishes in the background is done, not checked, until the window is focused", () => {
  const t = new UncheckedTracker();
  const chat = (status: string, id = "sess_a") => ({ id, status, title: `title ${id}`, userFacing: true });
  const idle: KiroStatus = { status: "idle" };

  t.update([chat("in_progress")], false);
  assert.deepEqual(t.apply({ status: "running", detail: "title sess_a" }), { status: "running", detail: "title sess_a" });
  t.update([chat("idle")], false);
  assert.deepEqual(t.apply(idle), { status: "done-unchecked", detail: "title sess_a" });
  // Something more urgent still wins; a finished workflow does not.
  assert.equal(t.apply({ status: "waiting" }).status, "waiting");
  assert.equal(t.apply({ status: "workflow-done", detail: "ralph" }).status, "done-unchecked");

  // A second one finishes: the newest is named.
  t.update([chat("idle"), chat("in_progress", "sess_b")], false);
  t.update([chat("idle"), chat("idle", "sess_b")], false);
  assert.deepEqual(t.apply(idle), { status: "done-unchecked", detail: "title sess_b (+1 more)" });

  // Focusing the window checks them.
  t.update([chat("idle"), chat("idle", "sess_b")], true);
  assert.deepEqual(t.apply(idle), idle);

  // Finishing while focused never marks; neither do workflow steps.
  t.update([chat("in_progress")], true);
  t.update([chat("idle")], true);
  t.update([{ id: "sess_s", status: "in_progress", userFacing: false }], false);
  t.update([{ id: "sess_s", status: "idle", userFacing: false }], false);
  assert.deepEqual(t.apply(idle), idle);
});

test("a workflow done in the background shows until the window is focused, then idle", () => {
  const t = new UncheckedTracker();
  const done: KiroStatus = { status: "workflow-done", detail: "ralph" };
  const wf = [{ id: "wf_1", name: "ralph" }];

  t.update([], false, wf);
  assert.deepEqual(t.apply(done), { status: "workflow-done", detail: "ralph" });
  // Still shown after readKiroStatus forgets it (older than RECENT_WORKFLOW_MS).
  t.update([], false, []);
  assert.deepEqual(t.apply({ status: "idle" }), { status: "workflow-done", detail: "ralph" });
  // Running work still comes first.
  assert.equal(t.apply({ status: "running" }).status, "running");

  t.update([], true, wf);
  assert.deepEqual(t.apply(done), { status: "idle" });
  t.update([], false, wf);
  assert.deepEqual(t.apply(done), { status: "idle" });  // checked stays checked

  // Completing while focused counts as seen.
  t.update([], true, [{ id: "wf_2", name: "goal" }]);
  t.update([], false, [{ id: "wf_2", name: "goal" }]);
  assert.deepEqual(t.apply({ status: "workflow-done", detail: "goal" }), { status: "idle" });
});

test("finished workflows are listed with their folder id", () => {
  const s = setup();
  s.session("sess_p", "idle");
  s.workflow("wf_abc", { status: "completed", runLabel: "ralph-x", parentSessionId: "sess_p", root: { nodeId: "a", status: "completed" } });
  assert.deepEqual(s.readState().finishedWorkflows, [{ id: "wf_abc", name: "ralph-x" }]);
});
