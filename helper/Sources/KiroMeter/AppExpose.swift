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
    /// Waiting for Kiro to come to the front before toggling.
    private var pending: PollUntil?

    var isAvailable: Bool { send != nil }

    /// App Exposé is up: Kiro Meter started (or adopted) it and it is still up, or the
    /// watcher saw the user open it another way.
    var isUp: Bool {
        if detectedUp { return true }
        guard let started = startedAt else { return false }
        return Date().timeIntervalSince(started) < 0.6 || isStillUp()
    }

    /// Kiro Meter started (or adopted) the App Exposé that is up.
    var startedByUs: Bool { startedAt != nil || pending != nil }

    /// The watcher saw App Exposé up that Kiro Meter didn't start (trackpad, ⌃↓, Dock).
    var detectedUp = false {
        didSet { if detectedUp != oldValue { onChange?() } }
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
        // Already up (the user opened it): adopt it instead of toggling, which would close
        // it and from then on invert press and release. Letting go of the key ends it.
        if detectedUp || KiroWindows.exposeMode(KiroWindows.screenSignature()) == .appExpose {
            baseline = KiroWindows.realFrames()
            startedAt = .distantPast
            onChange?()
            return
        }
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
        pending = PollUntil(every: 0.05, timeout: 0.5, until: {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }) { [weak self] front in
            self?.pending = nil
            if front { self?.toggle() }
        }
    }

    /// The user ended Exposé themselves (a click, or Escape). Forget it, so letting go of
    /// the keys doesn't toggle it again. Without this, letting go while Exposé's closing
    /// animation still runs found the windows "not back yet", so `exit()` toggled Exposé
    /// back on, and from then on every press and release was inverted.
    func endedByUser() {
        guard startedAt != nil || pending != nil else { return }
        if startedAt != nil { onTransition?(false) }
        pending?.cancel()
        pending = nil
        startedAt = nil
        detectedUp = false
        baseline = [:]
        onChange?()
    }

    /// Ends Exposé if Kiro Meter started it and it is still up (not ended by a click).
    func exit() {
        pending?.cancel()
        pending = nil
        guard let started = startedAt else { return }
        startedAt = nil
        // Within the entry animation the frames may not have moved yet; Exposé is up.
        if Date().timeIntervalSince(started) < 0.6 || isStillUp() { toggle(recordStart: false) }
        detectedUp = false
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

/// Watches for App Exposé that Kiro Meter didn't start, so the overlays can show there by
/// themselves ("Show Overlays in App Exposé Automatically"). Reads the window list 4 times
/// a second, 30 times a second for a moment after Kiro's windows move (App Exposé's jump),
/// and asks Accessibility only when those frames changed since the last look. A mode is
/// reported on the first look that sees it: the tiles themselves wait until each window
/// has arrived (OverlayController), so there is no settling wait here.
@MainActor
final class ExposeWatcher {
    var onChange: ((KiroWindows.ExposeMode) -> Void)?
    private(set) var mode = KiroWindows.ExposeMode.none
    private var timer: Timer?
    private var lastSig = KiroWindows.ScreenSignature()
    /// Other apps' frames from the last look that saw no Exposé, to tell Mission Control
    /// (they move) from App Exposé (they fade out in place).
    private var othersBefore: [CGWindowID: CGRect] = [:]
    private var lastRaw = KiroWindows.ExposeMode.none
    private var lastScaled = false
    /// Fast looks until then (set when something moved).
    private var fastUntil = Date.distantPast
    private var fast = false
    static let slowInterval: TimeInterval = 0.25
    static let fastInterval: TimeInterval = 1.0 / 30
    static let fastFor: TimeInterval = 1.0

    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        schedule(fast: false)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        lastSig = KiroWindows.ScreenSignature()
        othersBefore = [:]
        if mode != .none {
            mode = .none
            onChange?(.none)
        }
    }

    private func schedule(fast: Bool) {
        timer?.invalidate()
        self.fast = fast
        let t = Timer(timeInterval: fast ? Self.fastInterval : Self.slowInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func look() {
        let sig = KiroWindows.screenSignature()
        // Only Kiro's own windows moving can start App Exposé or Mission Control. Other
        // apps' windows change all the time (they kept the watcher at 30 looks a second),
        // so they only matter once Kiro's windows are scaled.
        let kiroMoved = sig.kiro != lastSig.kiro
        if kiroMoved {
            lastScaled = KiroWindows.kiroScaled(sig.kiro)  // the Accessibility read
            fastUntil = Date().addingTimeInterval(Self.fastFor)
        }
        let raw: KiroWindows.ExposeMode =
            lastScaled ? KiroWindows.classify(sig, othersBefore: othersBefore) : .none
        if raw == .none { othersBefore = sig.others }
        lastSig = sig
        lastRaw = raw
        let wantFast = Date() < fastUntil
        if wantFast != fast { schedule(fast: wantFast) }
        if raw != mode {
            mode = raw
            onChange?(raw)
        }
    }
}
