---
inclusion: always
---

# Product: kiro-meter

Kiro Meter (a meter that picks up Kiro, the ghost; a nod to "kilometer" and a ghost-hunting meter). Hold a modifier combo (default Ctrl+Option) for a short time and every open Kiro IDE window is dimmed and shows its workspace/project name and Kiro's status. Release the keys and the overlays disappear.

## Problem

The user keeps several Kiro IDE windows open on one screen and cannot tell quickly which window is which project, or which one is running, idle, or waiting for them.

## Names (decided)

- Repo: `kairyu/kiro-meter`
- VS Code extension: display name "Kiro Meter", package `kiro-meter`, publisher `kairyu`. Unofficial: say so in descriptions and the About window.
- macOS helper app: "Kiro Meter" (`Kiro Meter.app`, executable `KiroMeter`), bundle ID `me.kairyu.kiro-meter` (follows the user's `me.kairyu.<app>` convention)
- Icons: our own drawings in `helper/Sources/KiroMeter/Ghost.swift`. App icon and About: the ghost (no arm) on a round meter screen, beam at 45° sweeping clockwise. Menu bar: a template ring with a thin crosshair and the ghost, status dot in the bottom-right corner. The overlay tiles keep the ghost raising an arm. Not Kiro's logo; no Ghostbusters/PKE design.
- Slogan: "Every Kiro window looks the same. Find which ghost is which." (the user's real pain: windows that look alike, which is the reason the app exists). Plain description where a slogan doesn't fit (cask desc): "ghost meter overlay". Don't use "radar" in names or user-facing copy (another project is called kiro-radar), and keep "P.K.E." out of names, slogans and UI (Ghostbusters term; only the README's "The name" section mentions it, as the inspiration); "meter", "reading", "picks up" are fine.
- Mascot idea: Kiro is a ghost, so each window's ghost "shows up" when the meter picks it up. Keep the tone light, the UI minimal.

## Architecture (decided)

A VS Code extension alone cannot do this (verified): modifier-only keybindings are not dispatched, extensions get no key-up events, they cannot draw over the whole window, and only the focused window would react. So:

1. **Extension** (TypeScript, runs inside every Kiro window): publishes facts about its window to a per-window JSON file: workspace name and path, window title, git branch, color, window process info, and status.
2. **Helper app** (Swift, menu-bar app, no Dock icon): listens for the global modifier hold (needs Accessibility / Input Monitoring permission), finds all Kiro windows, matches them to the JSON files, and draws a click-through dimmer plus a large label on each window while the keys are held.

User decisions: native helper plus extension; go straight to Swift (no Hammerspoon prototype); hooks for "waiting for approval" are acceptable for now but may be dropped later because they are annoying inside sessions.

## Status model

Show per window: project name, branch, and one status:

| Status | Meaning |
|---|---|
| running | agent turn in progress |
| idle | nothing in progress |
| waiting (approval) | a tool call is waiting for the user's approval |
| workflow running / needs you / failed | a Kiro workflow run, with step progress when known |
| workflow done | a workflow completed while its window was unfocused; shown (blue) until the window is focused, then idle. Completing while focused counts as seen. |
| done, not checked | a chat finished while its window was unfocused (approximates Kiro's unread mark, which is not on disk); clears on focus |

## Non-goals (for now)

- Windows/Linux support.
- Any network access or telemetry. Everything stays local.
- Controlling or switching windows. Display only. Exception (user decision): the minimized-window shelf (Shelf.swift) is clickable and restores the clicked window through Accessibility; it exists because macOS 27's App Exposé dropped minimized windows. Another exception (user decision): holding an extra key (default ⌘, or ⇧ when the combo has ⌘; menu "App Exposé Key" picks another or Off) while the overlays are up starts macOS App Exposé for Kiro, bringing Kiro to the front; releasing it ends Exposé. The overlays fade out during Exposé's animation and back in once the windows are in place. Clicking a window (plain overlays or Exposé) brings it forward and puts its overlay away until the keys are released; in Exposé the click also ends Exposé (macOS does that) and the other overlays come back. While the overlays are up, Control is dropped from clicks so no context menu opens.

## Decided since

- Keys: default ⌃⌥ held 500 ms; the menu offers ⌃⌥, ⌃⌘, ⌥⌘, ⌃⌥⌘, None (holding does nothing) and 300/500/800 ms.
- App Exposé opened by the user (user request): with "Show Overlays in App Exposé Automatically" (default on) the overlays show by themselves in App Exposé however it was opened, and hide when it ends; not in Mission Control. ⌃⌥⌘ there adopts it (no toggle, which used to close it and invert press/release); releasing ⌘ closes it. Detection only sets the starting state (overlays on); the keys change it from there: releasing the held combo puts the overlays away even while App Exposé stays open, until the next time it opens (user decision, same model as ⌘ taking over App Exposé). The click filter (no Control-click menu) is on only while the keys show the overlays, not when auto-shown. Any click on a Kiro window while the overlays are up (plain overlays, App Exposé opened by the keys or another way) flashes a rim in its project color (swells and fades out, about 1.1 s; `WindowHighlight`) so it is easy to find: right away in plain overlays, once the window is back at its real frame after App Exposé (user request). A shelf click flashes the restored window too, once it is back at its pre-minimize frame. App Exposé key: ⌘ (⇧ when the combo has ⌘), another key, or Off.
- Approval hook: optional and not installed by default. Kiro 1.7.25+ writes approval requests to `messages.jsonl`, which the extension reads; the hook stays only as a second signal.
- Menu-bar status indicator (on by default, "Show Status Indicator"): orange waiting > red workflow failed > blue done, not checked or workflow done > green running (pulses) > idle (dot in the ghost's color, template image). No dot: no window reports a status. Overlay colors match: running green, done blue.
- Running icons spin (one gear; two gears turning on their own axles, the small one 1.5x faster); still with Reduce Motion.
- Menu options (user request): "Open at Login" via SMAppService (off by default; macOS keeps the setting, the menu shows "allow in System Settings" when it needs approval there). Release builds also show Sparkle's "Check for Updates Automatically" (on) and "Install Updates Automatically" (off; SUAllowsAutomaticUpdates is true so it can be turned on). An automatic update installs and relaunches right away instead of waiting for a quit.
- Extension notices: on launch with no extension, one alert offers to install it ("Later" is remembered as `extensionOfferDeclined`; the menu item stays). After an automatic update, one alert says it was updated. No menu line about reloading: the overlay's "reload needed" covers it.
- Minimized windows: the shelf, only in App Exposé (Kiro Meter's, or one the user opened when the automatic option is on), one per screen they were minimized from (pointer screen as fallback), click restores. Window thumbnails are left out for now (would need Screen Recording).

## Open questions

- Whether `paused` workflow runs can be split into "needs input" vs "user paused" vs "loop cap" from step data.
- Whether to remove the approval hook entirely once newer Kiro versions keep writing approvals to disk.
- Minimized windows on other Spaces: not checked whether Accessibility lists them.
- Visibility: repo is private. Request Code Defender approval for the repo before making it public or pushing.
