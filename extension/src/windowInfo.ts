// Pure helpers for the per-window JSON file. No vscode import, so it is unit-testable.

import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { KiroMeterStatus } from "./kiroState";

export const APP_SUPPORT_DIR = path.join(os.homedir(), "Library", "Application Support", "me.kairyu.kiro-meter");
export const WINDOWS_DIR = path.join(APP_SUPPORT_DIR, "windows");
export const HOOK_DIR = path.join(APP_SUPPORT_DIR, "hook-events");

export interface WindowJson {
  v: 1;
  instanceId: string;
  /** Extension host pid. The file is stale once this process is gone. */
  pid: number;
  /** Kiro main process pid (owner of the window). */
  appPid: number;
  workspaceName: string;
  workspacePaths: string[];
  branch?: string;
  color: string;
  /** Light or dark, from the window's active color theme. */
  themeKind?: "light" | "dark";
  focused: boolean;
  status: KiroMeterStatus;
  detail?: string;
  /** Build stamp of the running extension code. */
  build: string;
  /** True when a newer build is installed than the one running: the window needs a reload. */
  stale: boolean;
  updatedAt: string;
}

/** The build stamp inside an extension bundle on disk, e.g. "kiro-meter-build:m4x9k2". */
export function readBuildStamp(bundleFile: string): string | undefined {
  try {
    return fs.readFileSync(bundleFile, "utf8").match(/kiro-meter-build:[0-9a-z]+/)?.[0];
  } catch {
    return undefined;
  }
}

/** Stable, readable color derived from the workspace name. */
export function colorFromName(name: string): string {
  let h = 0;
  for (const ch of name) h = (h * 31 + ch.codePointAt(0)!) >>> 0;
  return hslToHex(h % 360, 0.65, 0.62);
}

function hslToHex(h: number, s: number, l: number): string {
  const a = s * Math.min(l, 1 - l);
  const f = (n: number) => {
    const k = (n + h / 30) % 12;
    const c = l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1));
    return Math.round(c * 255)
      .toString(16)
      .padStart(2, "0");
  };
  return `#${f(0)}${f(8)}${f(4)}`;
}

/** Reads the current branch from .git/HEAD without spawning git. Handles worktrees (.git file). */
export function readGitBranch(folder: string): string | undefined {
  try {
    let gitDir = path.join(folder, ".git");
    const st = fs.statSync(gitDir);
    if (st.isFile()) {
      const m = /^gitdir:\s*(.+)$/m.exec(fs.readFileSync(gitDir, "utf8"));
      if (!m) return undefined;
      gitDir = path.resolve(folder, m[1].trim());
    }
    const head = fs.readFileSync(path.join(gitDir, "HEAD"), "utf8").trim();
    const ref = /^ref:\s*refs\/heads\/(.+)$/.exec(head);
    if (ref) return ref[1];
    return /^[0-9a-f]{7,}$/.test(head) ? head.slice(0, 7) : undefined;
  } catch {
    return undefined;
  }
}

/** Write via temp file + rename so the helper never sees a half-written file. */
export function writeAtomic(file: string, data: string): void {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(tmp, data, { mode: 0o600 });
  fs.renameSync(tmp, file);
}

/** Equality ignoring updatedAt, to avoid rewriting the file when nothing changed. */
export function sameContent(a: WindowJson | undefined, b: WindowJson): boolean {
  if (!a) return false;
  return JSON.stringify({ ...a, updatedAt: "" }) === JSON.stringify({ ...b, updatedAt: "" });
}
