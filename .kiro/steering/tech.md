---
inclusion: always
---

# Tech: kiro-meter

## Layout

```
extension/   Kiro (VS Code) extension: TypeScript, esbuild, vsce. Package kiro-meter, publisher kairyu.
  src/kiroState.ts   the ONLY parser of Kiro's on-disk state
  src/unchecked.ts   "done, not checked" tracking (pure)
  src/windowInfo.ts  window JSON type and file helpers
helper/      Swift package for the menu-bar app "Kiro Meter" (me.kairyu.kiro-meter).
  Sources/KiroMeterCore  pure, tested logic: WindowRecord (the ONLY window JSON parser), HoldDetector,
                     StatusIndicator, UpdatePolicy/ExtensionPlan, Matching, Geometry, ReadableColor
  Sources/KiroMeter      AppKit/SwiftUI: AppDelegate (keys, menu), OverlayController (overlays), Overlay, KiroWindows
                     (CGWindowList + Accessibility), AppExpose, Shelf, StatusIndicatorController,
                     ExtensionInstaller, Updater (Sparkle), Style/StyleTuner, About, Ghost, Demo, DebugLog
  scripts/           bundle.sh, render-demo.sh, preview.js, Sparkle and release helpers
hooks/       Optional approval hook (not needed since Kiro 1.7.25, see hooks/README.md).
docs/        RELEASING.md, README media.
```

## Conventions

- macOS only, current stable macOS (tested on macOS 27; deployment target macOS 14). Swift 6 / SwiftUI + AppKit. The Command Line Tools lack the SwiftUIMacros plugin, so no `@State`; keep view state in an `@Observable` class as About.swift does.
- Key hold: `NSEvent.addGlobalMonitorForEvents([.flagsChanged, .keyDown])` (needs Accessibility). `HoldDetector` arms on the exact combo, a non-modifier key spoils the hold, and the extra (App Exposé) key may be pressed before, with or after the combo; Exposé starts only once the hold time is up.
- Overlays: borderless click-through `NSPanel`s at `.normal` level, ordered just above their own Kiro window (`order(.above, relativeTo:)`) so stacking with other windows stays right; re-stacked when Exposé starts. Frames are read on every screen refresh (`NSScreen.displayLink`, 60/120 Hz) while shown, so overlays follow moves and resizes; App Exposé is handled separately (see "App Exposé transitions"). Show/hide: fade in 0.18 s with the tile growing 94%→100%, fade out 0.14 s (same as the README demo).
- Clicks while the overlays are up (user decision: one behavior for plain overlays and App Exposé): the clicked window comes forward and its overlay is put away until the keys are released (`OverlayController.dismissed`). Plain overlays: the clicked window is the topmost layer-0 window at the point from CGWindowList, skipping Kiro Meter's own panels, so a click on another app covering a Kiro window doesn't count. App Exposé: the panel under the point (only Kiro's windows are shown). A shelf click counts as clicking the restored window. Clicks in Exposé, on the shelf, or Escape tell AppExpose that Exposé ended (`endedByUser`), else releasing the keys toggled Exposé back on and inverted press/release.
- ClickFilter: an active CGEvent tap that drops Control from left clicks while the overlays are up and the combo has Control, so a click isn't a Control-click (context menu). On from overlays shown to hidden only; a `wanted` flag stops macOS's tap re-enable from keeping it on. The hold detector reads the physical modifier state (`CGEventSource.flagsState(.hidSystemState)`), because the stripped click made macOS report Control up and the overlays vanished.
- Finding Kiro windows: `CGWindowListCopyWindowInfo` for frames and z-order (bundle ID `dev.kiro.desktop`, owner "Kiro"), Accessibility for titles, matched by window number (`_AXUIElementGetWindow`). Records are matched to windows by workspace name in the title (`TitleMatcher`).
- App Exposé detection (`KiroWindows.exposeMode`, `ExposeWatcher`, verified macOS 27): in App Exposé and Mission Control CGWindowList reports Kiro windows scaled while Accessibility reports the real size; in App Exposé no other app's layer-0 window (except WindowManager, tiny ones) is on screen, in Mission Control they are. The Dock's windows don't change. The watcher reads CGWindowList at 4 Hz, 30 Hz for 1 s after Kiro's own windows move (only while "Show Overlays in App Exposé Automatically" is on). Only Kiro's frames start fast looks or the Accessibility read: other apps' windows change constantly and once kept it at 30 Hz, ~18% CPU (now ~0.3%). Kiro's pids are cached 2 s. Spare overlay panels (kept for reuse) are parked (`OverlayAppear.parked`, draw nothing): a parked panel still showing a running window's spinning gear kept its TimelineView redrawing at 60 Hz, another ~18% CPU.  `AppExpose.enter` adopts an App Exposé that is already up instead of toggling.
- App Exposé: private `CoreDockSendNotification("com.apple.expose.front.awake")` toggles it for the front app; Kiro is brought to the front via `kAXFrontmostAttribute` first. Exposé is "still up" while window frames differ from before, unless a click/Escape ended it. If the symbol disappears, the feature hides itself.
- Minimized windows: listed through Accessibility (`kAXMinimizedAttribute`, standard windows only); their pre-minimize frame is still reported and picks the screen. The shelf is a clickable panel at `.screenSaver` level (visible and clickable above App Exposé on macOS 27), shown only while App Exposé is up (Kiro Meter's, or a detected one); clicks are read from raw mouse events (a Control-click must not become a right click). Restore runs off the main thread (about 1.5 s in Exposé). No thumbnails: they would need Screen Recording.
- Status indicator: still dots are drawn INTO the status item's image; the running dot is a CALayer over it, pulsed by Core Animation (placed from the button's bounds on every frame change: the first dot view sized itself once at launch, got zero bounds and never showed). While lit, the image is not a template, so the ghost is drawn white or black from the button's effective appearance and redrawn when it changes. Re-reads the window JSON folder on change (DispatchSource on the directory) plus a 15 s fallback. Still with Reduce Motion. `KIRO_METER_INDICATOR=<level>` (open --env) forces a level for testing. Windows needing a reload still count.
- Signing: bundle.sh re-signs with a custom designated requirement (identifier + Apple anchor + leaf OU = team ID), so local Apple Development builds and Developer ID releases satisfy the same Accessibility grant. With the default requirement, switching builds left the System Settings switch on but the app untrusted. When untrusted, overlays say "Accessibility needed".
- Extension to helper channel: files, not sockets. `~/Library/Application Support/me.kairyu.kiro-meter/windows/<instanceId>.json`, written atomically (temp + rename) and only when the content changed. The extension removes its file on deactivate; the helper ignores files whose pid is gone.
- Keep all parsing of Kiro's on-disk state in ONE module per side and treat every field as optional. It is an undocumented format and can change.
- No telemetry. The only network request is Sparkle's update check against this repo's GitHub releases (release builds only). Least privilege: Accessibility is the only permission. `DebugLog` writes to `debug.log` only with `defaults write me.kairyu.kiro-meter debugLog -bool true`, and only window titles.
- Settings live in UserDefaults (`modifiers`, `holdMs`, `exposeKey` with 0 = off, `showStatusIndicator`, `showShelf`, `extensionOfferDeclined`, style values) and in the menu-bar menu.
- Distribution (ported from anyway-connect, see docs/RELEASING.md): `VERSION` bump on main -> release.yml builds a Developer ID, notarized app with Sparkle and the VSIX bundled inside, publishes a prerelease, and an approval-gated job publishes the signed appcast, promotes Latest and pushes the cask to kairyu/homebrew-tap. The app installs/updates its bundled extension through Kiro's `code --install-extension`. Versions: app = `VERSION`; extension = its own `package.json` version, bumped only when `extension/` changes (the release gate enforces it); window JSON `v` = protocol version, bumped with `WindowRecord.protocolVersion` only for breaking format changes (docs/RELEASING.md "Versions"). Sparkle scripts live in helper/scripts (sparkle.sh holds the pin); Package.swift links Sparkle only when helper/.sparkle exists.

## Window JSON (v 1)

```json
{
  "v": 1,
  "instanceId": "uuid",
  "pid": 1234,
  "appPid": 1200,
  "workspaceName": "anyway-connect",
  "workspacePaths": ["/Users/me/ghq/github.com/kairyu/anyway-connect"],
  "branch": "main",
  "color": "#7c5cff",
  "themeKind": "dark",
  "focused": false,
  "status": "running",
  "detail": "workflow ci-skip-docs-only, step 2/3",
  "build": "kiro-meter-build:…",
  "stale": false,
  "updatedAt": "2026-12-16T01:00:00Z"
}
```

`status` is one of `idle | running | waiting | workflow-running | workflow-needs-you | workflow-failed | workflow-done | done-unchecked`; an unknown value reads as "no status". `done-unchecked` and `workflow-done` are both decided by `unchecked.ts`: a user-facing chat that finished, or a workflow (by its `wf_` id) that completed, while the window was unfocused. Both clear on focus; a completed workflow then reads as `idle`. Completing while focused counts as seen. `build`/`stale` drive "reload needed"; a newer `v` than the helper knows shows "app update needed".

## Verification

- Extension: `npm run typecheck`, `npm test`, `npm run build`; install the VSIX with Kiro's `code --install-extension … --force` and reload a window.
- Helper: `swift build`, `swift test`; then `sh scripts/bundle.sh`, `pkill -x KiroMeter`, open `helper/build/Kiro Meter.app` (a bare `swift build` does not update the bundle). A rebuild may drop the Accessibility grant (overlays show "no status"): remove and re-add the app in Privacy & Security.
- App Exposé transitions (OverlayController): macOS reports no in-between frames while Exposé animates (nothing for ~0.4 s on open, a few frames on close), so tiles can't follow it. Default `fade`: tiles fade out and come back (fade + grow 94%→100%, same as show/hide) once each window has arrived (close: back at its pre-Exposé frame within 0.5 px; open: moved and still for 0.15 s). Kept alternative `glide` (`defaults write me.kairyu.kiro-meter exposeTransition glide`): one eased glide per tile, never re-aimed mid-glide (that wobbles). Show/hide fades animate the tile's scale with SwiftUI's scoped `.animation(_:body:)` only, so layout never animates (that caused fly-ins and a big-small-big morph).
- Waiting for macOS to catch up (a window back in place, Kiro in front, Accessibility granted, a restored window on screen) uses `PollUntil` (check every N s until a condition holds or a timeout, then one completion), not hand-written timers.
- Keys and clicks can be driven from a `swift` script posting CGEvents (flagsChanged for modifiers, mouse events for the shelf); `osascript -l JavaScript helper/scripts/preview.js` shows the overlays for 3 s.
