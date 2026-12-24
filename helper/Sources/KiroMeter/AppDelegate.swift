import AppKit
import SwiftUI
import ApplicationServices
import KiroMeterCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let overlays = OverlayController()
    private var detector = AppDelegate.makeDetector()
    private let expose = AppExpose()
    private var indicator: StatusIndicatorController?
    private var holdTimer: Timer?
    private var monitors: [Any] = []
    private let clickFilter = ClickFilter()
    private let exposeWatcher = ExposeWatcher()
    private let highlight = WindowHighlight()
    private var permissionWait: PollUntil?
    private lazy var tuner = StyleTunerController(overlays: overlays)
    private lazy var about = AboutController(openTuner: { [weak self] in self?.tuner.show() })
    private var updater: AppUpdater?
    private let extensionInstaller = ExtensionInstaller()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Ghost.menuBarImage()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        indicator = StatusIndicatorController(button: statusItem.button)
        indicator?.enabled = Settings.showStatusIndicator

        installMonitors()
        expose.restack = { [weak self] in self?.overlays.restack() }
        expose.onChange = { [weak self] in self?.overlays.refreshShelf() }
        // While the overlays are up the combo is held, so a click would be a Control-click.
        // Not when shown by App Exposé alone: then Control isn't held for us, and a real
        // Control-click must still work.
        overlays.onShowingChanged = { [weak self] _ in self?.updateClickFilter() }
        exposeWatcher.onChange = { [weak self] mode in self?.exposeModeChanged(mode) }
        if Settings.autoExpose { exposeWatcher.start() }
        expose.onTransition = { [weak self] opening in self?.overlays.beginTransition(opening: opening) }
        overlays.shelfClicked = { [weak self] id, color, home in
            guard let self else { return }
            self.expose.endedByUser()
            // The restored window gets the rim too, once it is back where it was. (Restoring
            // takes ~1.5 s in App Exposé, so allow longer than for a click.)
            if let id {
                self.highlight.flash(
                    over: id, color: color, cornerRadius: Style.shared.windowCornerRadius, whenAt: home, timeout: 3)
            }
        }

        overlays.shelfWanted = { [weak self] in self?.expose.isUp ?? false }
        updater = AppUpdater()
        if case .disabled(let why) = updater?.decision { NSLog("Kiro Meter: updates off: \(why)") }
        DebugLog.write("launch \(Bundle.main.bundlePath): accessibility trusted=\(AXIsProcessTrusted())")
        announceExtension()
        // Development aid: lets scripts trigger the same 3-second preview as the menu item.
        // Display only, so any local sender is harmless.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("me.kairyu.kiro-meter.preview"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.preview() }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("me.kairyu.kiro-meter.tuner"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tuner.show() }
        }
        if !AXIsProcessTrusted() {
            // Shows the system prompt once; we keep checking until the user grants it.
            // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt, which is
            // a mutable global that Swift 6 strict concurrency rejects.
            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            permissionWait = PollUntil(every: 2, until: { AXIsProcessTrusted() }) { [weak self] _ in
                // Global monitors registered before trust was granted receive nothing.
                self?.installMonitors()
            }
        }
    }

    // MARK: Key handling

    private func installMonitors() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) }
        }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) }
            return e
        }) {
            monitors.append(l)
        }
        // A click outside Kiro Meter ends App Exposé (on a window, or on empty space). The
        // shelf's own clicks are local events and don't reach this monitor.
        if let c = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let inExpose = self.expose.isUp
                    if let hit = self.overlays.noteClick(at: NSEvent.mouseLocation, inExpose: inExpose) {
                        self.flashWhenHome(hit.id, color: hit.color, inExpose: inExpose)
                    }
                    self.expose.endedByUser()
                }
            })
        {
            monitors.append(c)
        }
    }

    private func handle(_ event: NSEvent) {
        if Settings.combo.isEmpty {
            if event.type == .keyDown, event.keyCode == 53 { expose.endedByUser() }
            return
        }
        let action: HoldDetector.Action
        // The keys physically held, not the event's flags: the click filter takes Control off
        // clicks, and macOS then reports a flagsChanged without it although the key is
        // still down, which ended the hold and hid every overlay.
        let held = Self.modifiers(NSEvent.ModifierFlags(rawValue: UInt(CGEventSource.flagsState(.hidSystemState).rawValue)))
        switch event.type {
        case .flagsChanged: action = detector.flagsChanged(held)
        case .keyDown:
            if event.keyCode == 53 { expose.endedByUser() }  // Escape ends App Exposé too
            action = detector.keyDown(held)
        default: return
        }
        if action != .none { updateClickFilter() }
        switch action {
        case .none: break
        case .arm:
            holdTimer?.invalidate()
            holdTimer = Timer.scheduledTimer(withTimeInterval: Double(Settings.holdMs) / 1000, repeats: false) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.holdTimeUp() }
            }
        case .disarm:
            holdTimer?.invalidate()
            holdTimer = nil
            // Releasing the keys always puts the overlays away, also ones App Exposé showed by
            // itself: detection only sets the starting state, the keys change it from there
            // (the same way ⌘ takes over an App Exposé the user opened). They show again the
            // next time App Exposé opens.
            expose.exit()
            overlays.hide()
        case .extraOn:
            // Before the hold time is up, holdTimeUp() starts Exposé along with the roll
            // call, so a quick ⌃⌥⌘ shortcut never flashes Exposé.
            if holdTimer?.isValid != true, overlays.isShowing { expose.enter(frames: overlays.windowFrames) }
        case .extraOff:
            expose.exit()
        }
    }

    /// The keys were held long enough: call the roll, with App Exposé if the extra key is
    /// already down (it may have been pressed first, or together with the combo).
    private func holdTimeUp() {
        overlays.show()
        updateClickFilter()
        if detector.extraHeld, overlays.isShowing { expose.enter(frames: overlays.windowFrames) }
    }

    /// The watcher settled on a new mode.
    private func exposeModeChanged(_ mode: KiroWindows.ExposeMode) {
        let up = mode == .appExpose
        // Only an App Exposé Kiro Meter didn't start counts as "detected".
        expose.detectedUp = up && !expose.startedByUs
        if up, !overlays.isShowing { overlays.show(auto: true) }
        if !up, overlays.isAuto { overlays.hide() }
        overlays.refreshShelf()
        updateClickFilter()
    }

    /// Any click on a Kiro window while the overlays are up: the window gets a rim in its
    /// project color, so it is easy to find among many. In App Exposé (however it was
    /// opened) once the window is back at its real frame; otherwise right away.
    private func flashWhenHome(_ id: CGWindowID, color: Color, inExpose: Bool) {
        guard let home = inExpose ? KiroWindows.realFrames()[id] : KiroWindows.frames(of: [id])[id] else { return }
        highlight.flash(over: id, color: color, cornerRadius: Style.shared.windowCornerRadius, whenAt: home)
    }

    /// Control is dropped from clicks only while the keys are what shows the overlays.
    private func updateClickFilter() {
        clickFilter.setActive(overlays.isShowing && !overlays.isAuto && Settings.combo.contains(.control))
    }

    private static func makeDetector() -> HoldDetector {
        HoldDetector(combo: Settings.combo, extra: Settings.exposeKey ?? [])
    }

    private static func modifiers(_ flags: NSEvent.ModifierFlags) -> Modifiers {
        var m: Modifiers = []
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.shift) { m.insert(.shift) }
        return m
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let headerTitle = Settings.combo.isEmpty
            ? (Settings.autoExpose ? "Kiro Meter: shows every window in App Exposé" : "Kiro Meter: no key combo set")
            : "Kiro Meter: hold \(Settings.combo.label) to show every window"
        let header = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        if expose.isAvailable, !Settings.combo.isEmpty, let extra = Settings.exposeKey {
            let hint = NSMenuItem(title: "Also hold \(extra.label) to spread the windows (App Exposé)", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }

        if !AXIsProcessTrusted() {
            menu.addItem(item("Grant Accessibility Permission…", #selector(openAccessibilitySettings)))
        }
        switch extensionInstaller.state {
        case .installing:
            let it = NSMenuItem(title: "Installing Kiro Extension…", action: nil, keyEquivalent: "")
            it.isEnabled = false
            menu.addItem(it)
        case .failed:
            menu.addItem(item("Install Kiro Extension (last try failed)…", #selector(installExtension)))
        case .idle:
            if extensionInstaller.plan == .offerInstall {
                menu.addItem(item("Install Kiro Extension…", #selector(installExtension)))
            }
        }
        menu.addItem(.separator())

        let comboMenu = NSMenu()
        for (i, c) in Settings.combos.enumerated() {
            let it = item(c.label, #selector(pickCombo(_:)))
            it.tag = i
            it.state = c == Settings.combo ? .on : .off
            comboMenu.addItem(it)
        }
        comboMenu.addItem(.separator())
        let noCombo = item("None", #selector(pickCombo(_:)))
        noCombo.tag = -1
        noCombo.state = Settings.combo.isEmpty ? .on : .off
        noCombo.toolTip = "Holding keys does nothing; the overlays show only in App Exposé (if on) and from this menu."
        comboMenu.addItem(noCombo)
        let comboItem = NSMenuItem(title: "Key Combo", action: nil, keyEquivalent: "")
        comboItem.submenu = comboMenu
        menu.addItem(comboItem)

        if expose.isAvailable {
            let exposeMenu = NSMenu()
            exposeMenu.autoenablesItems = false
            let current = Settings.combo.isEmpty ? nil : Settings.exposeKey
            for (i, c) in Settings.exposeChoices.enumerated() {
                let it = item("\(c.key.label) \(c.name)", #selector(pickExposeKey(_:)))
                it.tag = i
                it.state = c.key == current ? .on : .off
                // Not part of the combo, and only with a combo to add it to.
                it.isEnabled = !Settings.combo.isEmpty && c.key.isDisjoint(with: Settings.combo)
                exposeMenu.addItem(it)
            }
            exposeMenu.addItem(.separator())
            let off = item("Off", #selector(pickExposeKey(_:)))
            off.tag = -1
            off.state = current == nil ? .on : .off
            off.isEnabled = !Settings.combo.isEmpty
            exposeMenu.addItem(off)
            let exposeItem = NSMenuItem(title: "App Exposé Key", action: nil, keyEquivalent: "")
            exposeItem.submenu = exposeMenu
            menu.addItem(exposeItem)
        }

        let holdMenu = NSMenu()
        for ms in Settings.holdChoices {
            let it = item("\(ms) ms", #selector(pickHold(_:)))
            it.tag = ms
            it.state = ms == Settings.holdMs ? .on : .off
            holdMenu.addItem(it)
        }
        let holdItem = NSMenuItem(title: "Hold Time", action: nil, keyEquivalent: "")
        holdItem.submenu = holdMenu
        menu.addItem(holdItem)
        if expose.isAvailable {
            let auto = item("Show Overlays in App Exposé Automatically", #selector(toggleAutoExpose))
            auto.state = Settings.autoExpose ? .on : .off
            auto.toolTip = "Also show the overlays when Kiro is in App Exposé opened another way (trackpad, ⌃↓, Dock), without holding any keys. The App Exposé Key works either way. Checks the window list 4 times a second while on."
            menu.addItem(auto)
        }

        let indicatorItem = item("Show Status Indicator", #selector(toggleStatusIndicator))
        indicatorItem.state = Settings.showStatusIndicator ? .on : .off
        indicatorItem.toolTip = "A dot on the menu-bar icon: green running, blue done but not checked, orange waiting for you, red workflow failed, plain dot idle."
        menu.addItem(indicatorItem)

        let shelfItem = item("Show Minimized Windows", #selector(toggleShelf))
        shelfItem.state = Settings.showShelf ? .on : .off
        shelfItem.toolTip = "In App Exposé, minimized Kiro windows appear as tiles near the bottom of the screen. Click one to restore it."
        menu.addItem(shelfItem)

        menu.addItem(item("Show Overlays for 3 Seconds", #selector(preview)))
        menu.addItem(.separator())

        let login = item(
            LoginItem.needsApproval ? "Open at Login (allow in System Settings)…" : "Open at Login",
            #selector(toggleLoginItem))
        login.state = LoginItem.isOn ? .on : LoginItem.needsApproval ? .mixed : .off
        menu.addItem(login)
        if let u = updater, u.isActive {
            let checks = item("Check for Updates Automatically", #selector(toggleUpdateChecks))
            checks.state = u.checksAutomatically ? .on : .off
            menu.addItem(checks)
            let installs = item("Install Updates Automatically", #selector(toggleUpdateInstalls))
            installs.state = u.checksAutomatically && u.installsAutomatically ? .on : .off
            installs.isEnabled = u.checksAutomatically
            installs.toolTip = "Download and install new versions without asking. Kiro Meter restarts by itself to finish."
            menu.addItem(installs)
        }
        if let u = updater?.menuItem(target: self, action: #selector(checkForUpdates)) {
            menu.addItem(u)
        }
        menu.addItem(item("About Kiro Meter", #selector(showAbout)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Kiro Meter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        return it
    }

    @objc private func toggleAutoExpose() {
        Settings.autoExpose.toggle()
        if Settings.autoExpose { exposeWatcher.start() } else { exposeWatcher.stop() }
    }

    @objc private func pickCombo(_ sender: NSMenuItem) {
        Settings.combo = sender.tag >= 0 ? Settings.combos[sender.tag] : []
        detector = Self.makeDetector()
    }

    @objc private func pickExposeKey(_ sender: NSMenuItem) {
        Settings.exposeKey = sender.tag >= 0 ? Settings.exposeChoices[sender.tag].key : nil
        detector = Self.makeDetector()
    }

    @objc private func toggleShelf() {
        Settings.showShelf.toggle()
    }

    @objc private func toggleStatusIndicator() {
        Settings.showStatusIndicator.toggle()
        indicator?.enabled = Settings.showStatusIndicator
    }

    @objc private func pickHold(_ sender: NSMenuItem) {
        Settings.holdMs = sender.tag
    }

    @objc private func toggleLoginItem() {
        if LoginItem.needsApproval {
            LoginItem.openSettings()
            return
        }
        if let error = LoginItem.set(!LoginItem.isOn) {
            let alert = NSAlert()
            alert.messageText = "Couldn\u{2019}t change Open at Login"
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
        if LoginItem.needsApproval { LoginItem.openSettings() }
    }

    @objc private func toggleUpdateChecks() {
        updater?.checksAutomatically.toggle()
    }

    @objc private func toggleUpdateInstalls() {
        updater?.installsAutomatically.toggle()
    }

    @objc private func checkForUpdates() {
        updater?.checkForUpdates()
    }

    /// At launch: offer to install a missing extension (once; the menu item stays), or
    /// update an older one quietly and say so once it is done. Windows that still run the
    /// old build say "reload needed" in its overlay, so there is no menu line for that.
    private func announceExtension() {
        switch extensionInstaller.plan {
        case .offerInstall:
            guard !UserDefaults.standard.bool(forKey: "extensionOfferDeclined") else { return }
            // A moment later, so it does not land on top of the Accessibility prompt.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                MainActor.assumeIsolated { self?.offerInstall() }
            }
        case .autoUpdate:
            let version = extensionInstaller.bundledVersion ?? ""
            extensionInstaller.install { [weak self] ok in
                guard ok else { return }  // the menu shows "last try failed"
                self?.alert(
                    "Kiro extension updated to \(version)",
                    "Reload each Kiro window (Developer: Reload Window) to use it. Until then its overlay says \u{201C}reload needed\u{201D}.")
            }
        case .upToDate:
            break
        }
    }

    private func offerInstall() {
        guard extensionInstaller.plan == .offerInstall else { return }
        let a = NSAlert()
        a.messageText = "Install the Kiro extension?"
        a.informativeText = "Kiro Meter needs its small Kiro extension to know each window's project and status. It is installed with Kiro's own command line and updated together with this app."
        a.addButton(withTitle: "Install")
        a.addButton(withTitle: "Later")
        NSApp.activate()
        if a.runModal() == .alertFirstButtonReturn {
            installExtension()
        } else {
            // Asked once; "Install Kiro Extension…" stays in the menu.
            UserDefaults.standard.set(true, forKey: "extensionOfferDeclined")
        }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate()
        a.runModal()
    }

    @objc private func installExtension() {
        extensionInstaller.install { ok in
            let alert = NSAlert()
            if ok {
                alert.messageText = "Kiro extension installed"
                alert.informativeText = "Reload each Kiro window (Developer: Reload Window) to start it. Until then the overlay shows \u{201C}reload needed\u{201D}."
            } else {
                alert.messageText = "Could not install the Kiro extension"
                if case .failed(let why) = self.extensionInstaller.state { alert.informativeText = why }
            }
            NSApp.activate()
            alert.runModal()
        }
    }

    @objc private func showAbout() {
        about.show()
    }

    @objc private func preview() {
        overlays.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            MainActor.assumeIsolated { self?.overlays.hide() }
        }
    }

    @objc private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}
