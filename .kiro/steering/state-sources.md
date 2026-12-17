---
inclusion: manual
---

# Where Kiro's status comes from (findings, Dec 2026, Kiro IDE agent ext 1.1.1442)

Undocumented on-disk state. Verify again before relying on it. Official docs say the workflow storage layout is an implementation detail.

## Chat sessions

`~/.kiro/sessions/<workspaceHash>/sess_<uuid>/session.json`

- `status`: `idle | in_progress | completed | failed`. `in_progress` also while a turn waits for tool approval.
- `workspacePaths`, `rootPaths`, `title`, `lastModifiedAt`, `agentMode`, `workflowsEnabled`
- Workflow step sessions have `agentMode` `wf-…` (e.g. `wf-coder`, `wf-workflow-creator`) and, like sub-agent sessions, a `rootConversationId` pointing at the chat that started them. User-facing chats have no `rootConversationId` (or their own id).
- Folder hash: first 16 hex chars of sha256(folder path) for single-folder windows. Multi-root windows use a hash of unknown derivation; find their sessions by matching `workspacePaths`.
- Approval waits ARE on disk (Kiro 1.7.25): `messages.jsonl` gets `{"payload":{"type":"pending_interaction","interactionType":"tool_approval",…}}`, answered by `interaction_resolved`, or in workflow steps sometimes only by a later `tool_result`. Reading the last 256 KB is enough.
- Kiro's "unread" mark on finished sessions is not on disk (checked session.json, session-index, workspace and global `state.vscdb`); `unchecked.ts` approximates it.
- Same folder: `messages.jsonl` (transcript), `sub-executions/`.
- `~/.kiro/session-leases/sess_<uuid>.lease`: JSON with `pid`, `parentPid`, `instanceId`, `clientName` (e.g. `kiro-ide`). Useful to map a session to a live IDE process and to tell IDE sessions from CLI ones.
- `~/.kiro/session-index/<workspaceHash>.jsonl`: append-only `{"op":"add","sessionPath":...,"at":ms}`.

## Workflow runs

`~/.kiro/sessions/<workspaceHash>/workflows/wf_<id>/`

- `workflow-state.json`: `status` (`running | paused | completed | failed | aborted`), `workflowName`, `runLabel`, `workspacePath`, `parentSessionId`, `createdAt`, and `root` (tree of nodes with `status` of `pending | running | paused | completed | failed | aborted | skipped`, `agentName`, `startedAt`, `endedAt`, `failureReason`, `sessionId`, `children`).
- `workflow-definition.json`, `sessions.json` (node to session mapping), `checkpoint-cleanup.json`.
- Docs: `paused` means a step needs input, or the user paused, or a loop hit `maxIterations`. The step data may distinguish these; not yet verified.
- Stale-run caution: a run can stay `running` after Kiro crashed. Check the owning process (lease pid) before showing "running".

## Hooks (supported, public)

Global hooks live in `~/.kiro/hooks/*.json` (v1 schema). Relevant triggers: `UserPromptSubmit` (running), `Stop` (idle), `PermissionRequest` (waiting for approval, IDE 1.4.236+).

- No hook exists for workflow start, step change, finish, or "agent asked a question".
- Earlier finding (agent ext 1.1.1442): `awaiting_approval` was held in memory only. Kiro 1.7.25 writes `pending_interaction` to `messages.jsonl` (see above), so the hook is no longer needed.
- The user finds hooks annoying inside sessions, so the hook stays optional (hooks/README.md) and the extension works without it.

## Not available

No public API or CLI for Kiro's session state; everything above is read from undocumented files. ACP only helps if a custom client owns the session.

## macOS (27) facts the helper relies on

- App Exposé no longer shows minimized windows (regression reported since the 27 betas, still in 27.3).
- Accessibility lists minimized windows with `AXMinimized` true and keeps their pre-minimize frame; CGWindowList reports them off screen.
- Panels at levels from `.normal` up to `.screenSaver` stay visible during App Exposé; clicks reach `.screenSaver` panels.
