# Kiro Meter (extension)

Unofficial. Not made by or affiliated with the Kiro team.

This is the Kiro half of [Kiro Meter](https://github.com/kairyu/kiro-meter), a ghost meter for your Kiro IDE windows: every Kiro window looks the same, so find which ghost is which. Hold ⌃⌥ and every Kiro window answers with its project, branch and what Kiro is doing there: running, waiting for your approval, running a workflow, done but not checked yet, or idle.

On its own this extension shows nothing. It writes each window's workspace, branch, theme and Kiro status to a small file in `~/Library/Application Support/me.kairyu.kiro-meter/windows/`, and the **Kiro Meter** menu-bar app (macOS) draws the overlay. Install the app with:

```sh
brew install --cask kairyu/tap/kiro-meter
```

The app also installs and updates this extension for you. No network access, no telemetry.

## Settings

- `kiro-meter.color`: label color for this window, e.g. `#7c5cff`. Empty uses the title bar color, or a color derived from the workspace name.
- `kiro-meter.pollIntervalMs`: how often to re-read Kiro's session and workflow state (default 2000).

[MIT License](LICENSE)
