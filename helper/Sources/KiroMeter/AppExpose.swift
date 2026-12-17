import AppKit
import ApplicationServices

/// Starts and ends App Exposé for Kiro while the overlays are up. The overlays need no
/// help: they follow their windows' frames, which CGWindowList reports scaled in Exposé.
///
/// macOS has no public API for this. It uses the Dock's private CoreDockSendNotification
/// (long-stable, used by window tools). "com.apple.expose.front.awake" toggles App Exposé
/// for the frontmost app, so Kiro is brought to the front first (Accessibility, which
/// Kiro Meter already has). If the symbol is ever missing, the extra key just does nothing.
@MainActor
final class AppExpose {
    private typealias SendFn = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void
    private let send: SendFn? = {
        guard let h = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW),
            let sym = dlsym(h, "CoreDockSendNotification")
        else { return nil }
        return unsafeBitCast(sym, to: SendFn.self)
    }()
    private static let toggleName = "com.apple.expose.front.awake" as CFString

    /// Kiro window frames when Exposé was started. Exposé is still up while any of them
    /// is drawn elsewhere; clicking a window ends Exposé and puts them all back.
    private var baseline: [CGWindowID: CGRect] = [:]
    private var startedAt: Date?
    private var pending: Timer?
    private var tries = 0

    var isAvailable: Bool { send != nil }

    /// Kiro Meter started Exposé and it is still up (a click on a window ends it).
    var isUp: Bool {
        guard let started = startedAt else { return false }
        return Date().timeIntervalSince(started) < 0.6 || isStillUp()
    }

    /// Puts the overlays back above their windows. Called when Exposé starts: bringing Kiro
    /// forward raises its windows over the overlays, and so does a click in an earlier Exposé.
    var restack: (() -> Void)?
    /// Called when Kiro Meter starts or ends Exposé (the minimized-window shelf follows it).
    var onChange: (() -> Void)?
    /// Called just before Exposé's open (true) or close (false) animation starts, also when
    /// a click ends it.
    var onTransition: ((Bool) -> Void)?

    /// `frames`: the overlaid windows (top-left-origin), as placed right now.
    func enter(frames: [CGWindowID: CGRect]) {
        // `frames` may be empty: with every Kiro window minimized, Exposé still opens and
        // the minimized-window shelf is all there is.
        guard send != nil, startedAt == nil, pending == nil,
            let kiro = NSRunningApplication.runningApplications(withBundleIdentifier: KiroWindows.bundleId).first
        else { return }
        baseline = frames
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == kiro.processIdentifier {
            toggle()
            return
        }
        // Exposé would show the front app's windows, so bring Kiro forward and wait (up to
        // 0.5 s) until it is frontmost. If it never is, show nothing rather than another app.
        AXUIElementSetAttributeValue(
            AXUIElementCreateApplication(kiro.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        let pid = kiro.processIdentifier
        tries = 0
        pending = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.tries += 1
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                guard front || self.tries >= 10 else { return }
                self.pending?.invalidate()
                self.pending = nil
                if front { self.toggle() }
            }
        }
    }

    /// The user ended Exposé themselves (a click, or Escape). Forget it, so letting go of
    /// the keys doesn't toggle it again. Without this, letting go while Exposé's closing
    /// animation still runs found the windows "not back yet", so `exit()` toggled Exposé
    /// back on, and from then on every press and release was inverted.
    func endedByUser() {
        guard startedAt != nil || pending != nil else { return }
        if startedAt != nil { onTransition?(false) }
        pending?.invalidate()
        pending = nil
        startedAt = nil
        baseline = [:]
        onChange?()
    }

    /// Ends Exposé if Kiro Meter started it and it is still up (not ended by a click).
    func exit() {
        pending?.invalidate()
        pending = nil
        guard let started = startedAt else { return }
        startedAt = nil
        // Within the entry animation the frames may not have moved yet; Exposé is up.
        if Date().timeIntervalSince(started) < 0.6 || isStillUp() { toggle(recordStart: false) }
        baseline = [:]
        onChange?()
    }

    private func isStillUp() -> Bool {
        // No visible window to measure (all minimized): assume Exposé stays until released.
        if baseline.isEmpty { return true }
        let now = KiroWindows.frames(of: Set(baseline.keys))
        return baseline.contains { id, old in
            guard let cur = now[id] else { return false }
            return abs(cur.width - old.width) > 2 || abs(cur.minX - old.minX) > 2 || abs(cur.minY - old.minY) > 2
        }
    }

    private func toggle(recordStart: Bool = true) {
        onTransition?(recordStart)
        if recordStart { restack?() }
        send?(Self.toggleName, nil)
        guard recordStart else { return }
        startedAt = Date()
        onChange?()
        // Activation can raise Kiro's windows a moment after it reports being frontmost.
        Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.startedAt != nil else { return }
                self.restack?()
            }
        }
    }
}
