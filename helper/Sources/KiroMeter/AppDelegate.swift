import AppKit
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
    private var permissionTimer: Timer?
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
        overlays.onShowingChanged = { [weak self] showing in
            self?.clickFilter.setActive(showing && Settings.combo.contains(.control))
        }
        expose.onTransition = { [weak self] opening in self?.overlays.beginTransition(opening: opening) }
        overlays.shelfClicked = { [weak self] in self?.expose.endedByUser() }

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
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard AXIsProcessTrusted() else { return }
                    self?.permissionTimer?.invalidate()
                    self?.permissionTimer = nil
                    // Global monitors registered before trust was granted receive nothing.
                    self?.installMonitors()
                }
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
                    self.overlays.noteClick(at: NSEvent.mouseLocation, inExpose: self.expose.isUp)
                    self.expose.endedByUser()
                }
            })
        {
            monitors.append(c)
        }
    }

    private func handle(_ event: NSEvent) {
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
        if detector.extraHeld, overlays.isShowing { expose.enter(frames: overlays.windowFrames) }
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
        let header = NSMenuItem(title: "Kiro Meter: hold \(Settings.combo.label) to show every window", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        if expose.isAvailable, let extra = Settings.exposeKey {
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
        let comboItem = NSMenuItem(title: "Key Combo", action: nil, keyEquivalent: "")
        comboItem.submenu = comboMenu
        menu.addItem(comboItem)

        if expose.isAvailable {
            let exposeMenu = NSMenu()
            exposeMenu.autoenablesItems = false
            let current = Settings.exposeKey
            for (i, c) in Settings.exposeChoices.enumerated() {
                let it = item("\(c.key.label) \(c.name)", #selector(pickExposeKey(_:)))
                it.tag = i
                it.state = c.key == current ? .on : .off
                it.isEnabled = c.key.isDisjoint(with: Settings.combo)  // part of the combo
                exposeMenu.addItem(it)
            }
            exposeMenu.addItem(.separator())
            let off = item("Off", #selector(pickExposeKey(_:)))
            off.tag = -1
            off.state = current == nil ? .on : .off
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

    @objc private func pickCombo(_ sender: NSMenuItem) {
        Settings.combo = Settings.combos[sender.tag]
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
