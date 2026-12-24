<div align="center">

<img src="docs/media/icon.png" width="128" alt="Kiro Meter icon: a white ghost picked up on a round meter screen with a green sweep, on a violet rounded square">

# Kiro Meter

**Every Kiro window looks the same. Find which ghost is which.**

Hold ⌃⌥ and every ghost shows up with its project and what Kiro is doing there.

<img src="docs/media/demo.gif" width="800" alt="Four mock Kiro windows side by side. Control and Option are held, and each window dims and shows a tile with its project name, branch and Kiro status: running, waiting for approval, workflow running, idle. The windows then pile up and only the front tile can be seen, until Command is pressed too: App Exposé spreads them out with a tile on each, and a minimized window shows up on a Minimized shelf below. The menu-bar icon carries an orange dot, because one window waits for approval.">

</div>

Each tile shows the window's branch and whether Kiro is running, waiting for your approval, running a workflow, or idle. Let go and the tiles disappear. Windows piled on top of each other? Add ⌘ and App Exposé spreads them out, minimized ones included. Between holds, a dot on the menu-bar icon shows the most urgent window.

Kiro Meter is an unofficial tool. It is not made by or affiliated with the Kiro team.

## Install

With [Homebrew](https://brew.sh):

```sh
brew install --cask kairyu/tap/kiro-meter
```

Or download the zip from the [latest release](../../releases/latest).

Then:

1. Open **Kiro Meter** and allow Accessibility when macOS asks. It needs it to see the key combo and read Kiro window titles.
2. Choose **Install** when it offers the Kiro extension. (Later? Click the Kiro Meter icon in the menu bar and choose **Install Kiro Extension…**.)
3. Reload each Kiro window (Command Palette → **Developer: Reload Window**). Until a window reloads, its overlay says "reload needed".

The app updates itself (it asks first). When an update carries a newer Kiro extension, it installs it and tells you once; windows then say "reload needed" until you reload them.

## Use

Hold **⌃⌥** (Control + Option) for half a second. The menu-bar icon's menu changes the key combo (⌃⌥, ⌃⌘, ⌥⌘, ⌃⌥⌘, or None) and the hold time.

Windows on top of each other? While holding, also press **⌘** (before, with or after ⌃⌥) to spread Kiro's windows out with App Exposé; the tiles fade out while the windows move and come back once they are in place. Let go of ⌘ to put them back, or click a window to switch to it. With a combo that already has ⌘, the extra key is ⇧. The menu's "App Exposé Key" picks another key or turns it off.

Opened App Exposé another way (trackpad, ⌃↓, the Dock)? The tiles show up by themselves and go away when it ends. The keys still work from there: holding ⌃⌥⌘ doesn't close it, and letting go of ⌘ does, as usual; letting go of ⌃⌥ puts the tiles away until App Exposé opens again. "Show Overlays in App Exposé Automatically" in the menu turns this off (it also stops Kiro Meter checking the window list 4 times a second), and Key Combo → None leaves App Exposé as the only way to see the tiles.

While the tiles are up, clicking a window brings it to the front and puts its tile away; the other tiles stay until you let go of the keys. In App Exposé the click also ends Exposé, and the other tiles come back once the windows are back in place. Either way, the clicked window flashes a rim in its project color once it is in place, so you can spot it among many. Clicks on a window don't open its context menu while the keys are held, even though Control is down.

macOS 27's App Exposé stopped showing minimized windows (a regression [many users report](https://www.reddit.com/r/MacOS/comments/1x6mq18/what_happened_to_minimized_windows_in_app_expos%C3%A9/)). Until Apple fixes it, Kiro Meter fills the gap: in App Exposé, minimized Kiro windows line up as small tiles near the bottom of the screen each was minimized from, with the same name, branch and status, and a click brings one back (with the same rim). "Show Minimized Windows" in the menu turns it off.

| Status | Meaning |
|---|---|
| running | an agent turn is in progress |
| waiting for approval | a tool call waits for your approval |
| workflow running / needs you / failed | a Kiro workflow run, with its step |
| workflow done | a workflow completed while the window was in the background; the window is idle again once you focus it |
| done, not checked | a chat finished while the window was in the background; clears when you focus the window |
| idle | nothing in progress |
| reload needed | the window runs an older Kiro Meter extension |

The menu-bar icon also shows a status indicator, a colored dot, for the most urgent window, without holding any key: orange waiting for you, red workflow failed, blue done but not checked (a chat or a workflow), green running, and a dot in the icon's own color when Kiro is idle. No dot means no Kiro window reports a status. "Show Status Indicator" in its menu turns it off.

The same menu has **Open at Login** (off by default) and, in released builds, **Check for Updates Automatically** (on) and **Install Updates Automatically** (off). With the last one on, Kiro Meter downloads a new version, installs it and restarts by itself; otherwise it asks first.

## How it works

- `extension/`: a Kiro extension that writes each window's workspace, branch, theme and Kiro status to `~/Library/Application Support/me.kairyu.kiro-meter/windows/<instanceId>.json`. It reads Kiro's undocumented session and workflow files; all of that parsing lives in `extension/src/kiroState.ts`.
- `helper/`: the macOS menu-bar app (Swift). It watches the key combo, draws a click-through overlay on every Kiro window, lights the menu-bar status indicator, and lists minimized windows through Accessibility. App Exposé is started through a private but long-stable Dock call; if macOS removes it, that feature just disappears. Accessibility is the only permission it asks for.
- `hooks/`: an optional Kiro hook, a second signal for "waiting for approval". Not needed for Kiro 1.7.25 and later, which records approvals in the session log.

An extension alone cannot do this: it cannot see a held modifier key or draw over the whole window, and only the focused window would react. Everything stays on your Mac. There is no telemetry, and the only network request is the app's update check against this repository's releases.

## Build from source

Requires macOS 14+ and Swift 6 (Xcode or the Command Line Tools).

```sh
cd extension && npm install && npm test
cd ../helper && swift test && scripts/bundle.sh   # build/Kiro Meter.app, with the extension inside
open "build/Kiro Meter.app"
```

Local builds are versioned `<VERSION>-dev` and never check for updates. Releases are described in [docs/RELEASING.md](docs/RELEASING.md). `helper/scripts/render-demo.sh` re-renders the GIF and icon above from the app's own drawing code.

## The name

Kiro's mascot is a ghost, so every Kiro window has one. Kiro Meter is the gadget that picks them up:

- **A ghost meter.** It is a nod to the ghost-tracking meters of 1980s ghost-hunting films, such as the P.K.E. Meter in *Ghostbusters*. Point it at your screen and every ghost shows up with what it's doing. The icon is our own drawing, not a copy of any prop.
- **Kilometer.** In Japanese, Kiro (キロ) is also how "kilo" is written, so Kiro Meter reads as キロメーター, "kilometer".

<span title="…you found me.&#10;&#10;Don't tell anyone.&#10;&#10;Open About Kiro Meter and press down on the meter.&#10;Hold it. It starts to turn.&#10;Don't let go before it comes all the way round.&#10;&#10;Something is in there.">👻</span>

## License

[MIT](LICENSE)
