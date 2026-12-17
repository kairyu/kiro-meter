// "Not checked yet": a chat whose turn finished, or a workflow that completed, while this
// window was in the background. Kiro's session tab has its own unread mark, but it is not
// on disk (checked Kiro 1.7.25), so this approximates it: the mark clears when the window
// is focused, not when that particular session is opened. Pure, so it is unit-testable.

import type { FinishedWorkflow, KiroStatus, SessionSnapshot, KiroMeterStatus } from "./kiroState";

/** Statuses the mark may replace. Anything more urgent (running, waiting, a workflow
 * running or failed) still shows first. */
const OVERRIDABLE = new Set<KiroMeterStatus>(["idle", "workflow-done"]);

export class UncheckedTracker {
  private running = new Set<string>();
  /** Chat session id -> title, in the order they finished. */
  private unchecked = new Map<string, string | undefined>();
  /** Workflows seen as completed: id -> name while not checked yet, null once checked. */
  private workflows = new Map<string, string | null>();

  /** Call on every poll with this window's live sessions, finished workflows and focus. */
  update(sessions: SessionSnapshot[], focused: boolean, finishedWorkflows: FinishedWorkflow[] = []): void {
    if (focused) {
      this.unchecked.clear();
      for (const id of this.workflows.keys()) this.workflows.set(id, null);
    }
    const nowRunning = new Set<string>();
    for (const s of sessions) {
      if (!s.userFacing) continue;
      if (s.status === "in_progress") {
        nowRunning.add(s.id);
        this.unchecked.delete(s.id);
      } else if (this.running.has(s.id) && !focused) {
        this.unchecked.delete(s.id); // re-insert, so the newest finish is last
        this.unchecked.set(s.id, s.title);
      }
    }
    this.running = nowRunning;
    // A workflow that completes while the window is focused counts as seen.
    for (const w of finishedWorkflows) {
      if (!this.workflows.has(w.id)) this.workflows.set(w.id, focused ? null : w.name);
    }
  }

  /** `base` with the marks applied when nothing more urgent is going on. A completed
   * workflow shows as "workflow-done" only until checked; after that the window is idle. */
  apply(base: KiroStatus): KiroStatus {
    if (!OVERRIDABLE.has(base.status)) return base;
    if (this.unchecked.size > 0) {
      const titles = [...this.unchecked.values()];
      const newest = titles[titles.length - 1] ?? "session";
      const more = titles.length > 1 ? ` (+${titles.length - 1} more)` : "";
      return { status: "done-unchecked", detail: newest + more };
    }
    const pending = [...this.workflows.values()].filter((n): n is string => n !== null);
    if (pending.length > 0) {
      const more = pending.length > 1 ? ` (+${pending.length - 1} more)` : "";
      return { status: "workflow-done", detail: pending[pending.length - 1] + more };
    }
    return base.status === "workflow-done" ? { status: "idle" } : base;
  }
}
