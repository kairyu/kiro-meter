import { randomUUID } from "node:crypto";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import * as vscode from "vscode";
import { cleanupHookDir, readKiroStatus } from "./kiroState";
import { UncheckedTracker } from "./unchecked";
import {
  colorFromName,
  HOOK_DIR,
  readBuildStamp,
  readGitBranch,
  sameContent,
  WindowJson,
  WINDOWS_DIR,
  writeAtomic,
} from "./windowInfo";

const KIRO_HOME = path.join(os.homedir(), ".kiro");
const HEX_COLOR = /^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$/;

let timer: NodeJS.Timeout | undefined;
let file: string | undefined;
let last: WindowJson | undefined;
let log: vscode.LogOutputChannel | undefined;
const unchecked = new UncheckedTracker();

/** Replaced by esbuild with this bundle's stamp (see esbuild.mjs). */
declare const __KIRO_METER_BUILD__: string;
const BUILD = typeof __KIRO_METER_BUILD__ === "string" ? __KIRO_METER_BUILD__ : "dev";
let bundleFile: string | undefined;
let bundleCheck = { mtimeMs: -1, stale: false };

/** Re-reads the installed bundle only when its mtime changes. */
function isStale(): boolean {
  if (!bundleFile) return false;
  let mtimeMs = 0;
  try {
    mtimeMs = fs.statSync(bundleFile).mtimeMs;
  } catch {
    // Folder replaced by a reinstall of another version: also a sign a reload is needed.
    return true;
  }
  if (mtimeMs !== bundleCheck.mtimeMs) {
    const onDisk = readBuildStamp(bundleFile);
    bundleCheck = { mtimeMs, stale: onDisk !== undefined && onDisk !== BUILD };
  }
  return bundleCheck.stale;
}

function pickColor(name: string): string {
  const own = vscode.workspace.getConfiguration("kiro-meter").get<string>("color", "").trim();
  if (HEX_COLOR.test(own)) return own;
  const custom = vscode.workspace.getConfiguration("workbench").get<Record<string, string>>("colorCustomizations");
  const titleBar = custom?.["titleBar.activeBackground"];
  if (titleBar && HEX_COLOR.test(titleBar)) return titleBar.slice(0, 7);
  return colorFromName(name);
}

/** VS Code ColorThemeKind: Light 1, Dark 2, HighContrast 3, HighContrastLight 4. */
function themeKind(): "light" | "dark" {
  const k = vscode.window.activeColorTheme.kind;
  return k === vscode.ColorThemeKind.Light || k === vscode.ColorThemeKind.HighContrastLight ? "light" : "dark";
}

function snapshot(instanceId: string): WindowJson | undefined {
  const folders = vscode.workspace.workspaceFolders ?? [];
  const name = vscode.workspace.name;
  if (!name || folders.length === 0) return undefined;
  const workspacePaths = folders.filter((f) => f.uri.scheme === "file").map((f) => f.uri.fsPath);
  const state = readKiroStatus({
    kiroHome: KIRO_HOME,
    hookDir: HOOK_DIR,
    workspacePaths,
  });
  unchecked.update(state.sessions, vscode.window.state.focused, state.finishedWorkflows);
  const { status, detail } = unchecked.apply(state);
  return {
    v: 1,
    instanceId,
    pid: process.pid,
    appPid: process.ppid,
    workspaceName: name,
    workspacePaths,
    branch: workspacePaths.length > 0 ? readGitBranch(workspacePaths[0]) : undefined,
    color: pickColor(name),
    themeKind: themeKind(),
    focused: vscode.window.state.focused,
    status,
    detail,
    build: BUILD,
    stale: isStale(),
    updatedAt: new Date().toISOString(),
  };
}

function removeFile(): void {
  if (!file) return;
  try {
    fs.unlinkSync(file);
  } catch {
    // already gone
  }
  last = undefined;
}

function tick(instanceId: string): void {
  try {
    const next = snapshot(instanceId);
    if (!next) {
      removeFile();
      return;
    }
    if (sameContent(last, next)) return;
    writeAtomic(file!, JSON.stringify(next, null, 2));
    last = next;
  } catch (err) {
    log?.warn(`tick failed: ${String(err)}`);
  }
}

export function activate(context: vscode.ExtensionContext): void {
  log = vscode.window.createOutputChannel("Kiro Meter", { log: true });
  context.subscriptions.push(log);

  bundleFile = path.join(context.extensionPath, "dist", "extension.js");
  const instanceId = randomUUID();
  file = path.join(WINDOWS_DIR, `${instanceId}.json`);
  log.info(`publishing to ${file}`);

  cleanupHookDir(HOOK_DIR);
  const run = () => tick(instanceId);
  const restart = () => {
    if (timer) clearInterval(timer);
    const ms = Math.max(500, vscode.workspace.getConfiguration("kiro-meter").get<number>("pollIntervalMs", 2000));
    timer = setInterval(run, ms);
    run();
  };
  restart();

  context.subscriptions.push(
    vscode.window.onDidChangeWindowState(run),
    vscode.window.onDidChangeActiveColorTheme(run),
    vscode.workspace.onDidChangeWorkspaceFolders(run),
    vscode.workspace.onDidChangeConfiguration((e) => {
      if (e.affectsConfiguration("kiro-meter")) restart();
      else if (e.affectsConfiguration("workbench.colorCustomizations")) run();
    }),
    { dispose: () => timer && clearInterval(timer) },
  );
}

export function deactivate(): void {
  if (timer) clearInterval(timer);
  removeFile();
}
