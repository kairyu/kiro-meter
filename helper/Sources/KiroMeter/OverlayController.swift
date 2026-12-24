import AppKit
import SwiftUI
import KiroMeterCore

/// Shows and hides one overlay per visible Kiro window.
@MainActor
final class OverlayController {
    private var panels: [CGWindowID: OverlayPanel] = [:]
    private var windows: [KiroWindow] = []
    private var refreshTimer: Timer?
    /// Reads window frames on every screen refresh while the overlay is up (60 or 120 times
    /// a second), so a panel follows its Kiro window when it is dragged, resized (for example
    /// by Rectangle's ⌃⌥← while the keys are held) or spread out by App Exposé.
    private var followLink: CADisplayLink?
    private let followTarget = FollowTarget()

    /// App Exposé's open and close animations: macOS reports nothing for ~0.4 s and then
    /// the end frame (plus a few pixels of settling), or only a few frames on the way back
    /// (measured on macOS 27), so a panel can't follow them. Two ways to cover it:
    ///
    /// - `fade` (default): each panel fades out when the animation starts and fades back in
    ///   once its window has arrived: when closing, as soon as the window is back at the
    ///   frame it had before Exposé; when opening (destination unknown), once its new frame
    ///   has stopped changing.
    /// - `glide`: each panel stays visible and makes one smooth glide to where its window
    ///   ends up: when closing, straight back to the frame from before Exposé (known at
    ///   once); when opening, to the first new frame macOS reports, ~0.4 s late. Frames
    ///   reported mid-glide are ignored (re-aiming a running glide makes it wobble).
    ///
    /// `defaults write me.kairyu.kiro-meter exposeTransition glide` picks the second.
    enum ExposeTransition: String { case fade, glide }
    static var exposeTransition: ExposeTransition {
        UserDefaults.standard.string(forKey: "exposeTransition").flatMap(ExposeTransition.init) ?? .fade
    }
    /// The mode of the transition running now (read once when it starts).
    private var transitionMode = ExposeTransition.fade
    /// Glide mode: when each panel started its glide.
    private var glideStarted: [CGWindowID: Date] = [:]
    static let glideDuration: TimeInterval = 0.35
    /// Panels that faded out, kept for the next show (at most one per window shown).
    private var spare: [OverlayPanel] = []
    private var transitionStart: Date?
    /// Auto-shown into an App Exposé that may still be moving: new panels wait to arrive.
    private var revealOnArrival = false
    /// Panels still hidden, waiting for their window to arrive.
    private var waiting: Set<CGWindowID> = []
    /// Where each waiting window will end up, when known (closing).
    private var destinations: [CGWindowID: CGRect] = [:]
    /// Each waiting window's last reported frame and when it changed (opening).
    private var lastSeen: [CGWindowID: (frame: CGRect, at: Date)] = [:]
    /// Window frames (top-left-origin) just before Exposé opened.
    private var preExposeFrames: [CGWindowID: CGRect] = [:]
    /// Opening: how long a window's frame must hold still to count as arrived. Exposé
    /// settles in 1–2 px steps up to ~50 ms apart after its big jump.
    static let settleTime: TimeInterval = 0.15
    static let maxTransition: TimeInterval = 1.8
    /// Closing: how close to its old frame a window must be (macOS reports it 1 px off
    /// about 0.1 s before the exact frame).
    static let arrivalTolerance: CGFloat = 0.5
    /// Just after a tile comes back, small moves (the window's last settling) are animated
    /// instead of jumped.
    private var revealedAt: [CGWindowID: Date] = [:]
    static let nudgeWindow: TimeInterval = 0.4
    static let nudgeMax: CGFloat = 6
    /// When each window last matched a record. Kiro keeps the same native window across
    /// "Reload Window", so a window that matched recently and has no record now is reloading.
    private static var lastMatched: [CGWindowID: Date] = [:]
    static let startingGrace: TimeInterval = 60

    /// The overlays are up: there are Kiro windows, visible or minimized.
    /// Shown by the App Exposé watcher, not by holding keys.
    private(set) var isAuto = false


    private(set) var isShowing = false {
        didSet { if isShowing != oldValue { onShowingChanged?(isShowing) } }
    }
    /// Called when the overlays come up or go away (AppDelegate turns the click filter on).
    var onShowingChanged: ((Bool) -> Void)?

    /// A shelf tile was clicked. Restoring its window ends App Exposé, but the click is
    /// Kiro Meter's own, so the global click monitor that notices other clicks doesn't see
    /// it. Set by AppDelegate to tell AppExpose.
    var shelfClicked: ((CGWindowID?, Color, CGRect) -> Void)?

    /// Windows the user clicked while the overlays are up. A click puts that window in
    /// front and its overlay away, the same in plain overlays and in App Exposé: there the
    /// other overlays fade back in after Exposé's animation, the clicked one stays away.
    /// A window restored from the shelf counts as clicked. Cleared when the overlays go.
    private var dismissed: Set<CGWindowID> = []

    /// A click while the overlays are up (`point` in screen coordinates, like
    /// NSEvent.mouseLocation). Puts away the overlay of the topmost window under the
    /// pointer; in App Exposé the panels sit on their windows' Exposé frames (hidden ones
    /// keep following too), so they tell which window it is.
    /// Returns the clicked Kiro window and its project color, for the rim flash.
    @discardableResult
    func noteClick(at point: NSPoint, inExpose: Bool) -> (id: CGWindowID, color: Color)? {
        guard isShowing else { return nil }
        if !inExpose {
            // Ask macOS which window is really on top there: another app's window may
            // cover part of a Kiro window (and its overlay, which sits just above it).
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let topLeft = CGPoint(x: point.x, y: primaryHeight - point.y)
            guard let id = KiroWindows.topmostWindow(at: topLeft), let p = panels[id] else { return nil }
            let color = p.model.color
            dismiss(id)
            return (id, color)
        }
        // In App Exposé only Kiro's windows are shown, at the frames their panels follow.
        // The closing transition fades everything out and leaves this one out.
        guard let hit = overlaidWindow(at: point) else { return nil }
        dismissed.insert(hit.id)
        return hit
    }

    /// The window under `point` (Cocoa screen coordinates) among the overlaid ones, with
    /// its project color: the topmost panel there. In App Exposé the panels sit on their
    /// windows' Exposé frames, hidden ones too.
    func overlaidWindow(at point: NSPoint) -> (id: CGWindowID, color: Color)? {
        guard isShowing else { return nil }
        for w in windows {  // front to back
            if let p = panels[w.windowNumber], p.frame.contains(point) { return (w.windowNumber, p.model.color) }
        }
        return nil
    }

    private func dismiss(_ id: CGWindowID) {
        dismissed.insert(id)
        waiting.remove(id)
        panels[id]?.fadeOut()
        panels[id] = nil
    }

    /// Whether the minimized-window shelf should show: only while App Exposé is up, where it
    /// stands in for the minimized-window row macOS 27 dropped. Set by AppDelegate.
    var shelfWanted: () -> Bool = { false }

    /// Minimized Kiro windows, shown on the shelf (Shelf.swift) instead of an overlay.
    private var minimized: [MinimizedKiroWindow] = []
    private let shelf = Shelf()
    private var restoreRelist: PollUntil?

    /// The covered windows' frames as last seen (top-left-origin).
    var windowFrames: [CGWindowID: CGRect] {
        Dictionary(windows.map { ($0.windowNumber, $0.frame) }, uniquingKeysWith: { a, _ in a })
    }

    /// Light background check (every 10 s, only while hidden) so `lastMatched` is current
    /// even when the overlay was not shown just before a window reloads.
    private var watchTimer: Timer?

    init() {
        shelf.onRestore = { [weak self] id in self?.relistAfterRestore(id) }
        shelf.onClick = { [weak self] id, color, home in
            if let id { self?.dismissed.insert(id) }
            self?.shelfClicked?(id, color, home)
        }
        watchTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isShowing else { return }
                let records = WindowRecordStore.load()
                for w in KiroWindows.list() { _ = Self.model(for: w, records: records) }
            }
        }
    }

    /// While pinned (Style Tuner open), releasing the keys or the preview timer does not hide.
    var pinned = false {
        didSet { if !pinned { hide() } }
    }

    /// Shown by the App Exposé watcher (`auto`), or by keys / the menu. Holding the keys
    /// while auto-shown takes over: the overlays then go away when the keys are released.
    func show(auto: Bool = false) {
        isAuto = auto && (isAuto || !isShowing)
        // Auto-shown into App Exposé: its windows may still settle a few pixels.
        revealOnArrival = auto && !isShowing
        if isShowing {
            // Already up (auto, then the keys): keep the panels, just refresh.
            render(records: WindowRecordStore.load())
            return
        }
        windows = KiroWindows.list()
        minimized = Settings.showShelf ? KiroWindows.minimized() : []
        KiroTheme.shared.reload()  // fallback for windows whose extension has no themeKind yet
        guard !windows.isEmpty || !minimized.isEmpty else { return }
        isShowing = true
        render(records: WindowRecordStore.load())
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.render(records: WindowRecordStore.load()) }
        }
        followLink?.invalidate()
        followTarget.tick = { [weak self] in self?.followFrames() }
        // One link, timed by the key screen; panels on other screens move on its beat too.
        let screen = NSScreen.main ?? NSScreen.screens.first
        if let link = screen?.displayLink(target: followTarget, selector: #selector(FollowTarget.step(_:))) {
            // Common modes, so it keeps running while a menu or the Style Tuner is tracking.
            link.add(to: .main, forMode: .common)
            followLink = link
        }
    }

    /// Puts each panel right above its window again. Bringing Kiro to the front, or clicking
    /// a window in Exposé, raises Kiro windows over their panels.
    func restack() {
        for (id, panel) in panels { panel.order(.above, relativeTo: Int(id)) }
    }

    /// Moves and resizes each panel to its window's current frame. A window that went away
    /// takes its panel with it.
    private func followFrames() {
        let frames = KiroWindows.frames(of: Set(panels.keys))
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for (id, panel) in panels {
            guard let frame = frames[id] else {
                panel.orderOut(nil)
                panels[id] = nil
                windows.removeAll { $0.windowNumber == id }
                continue
            }
            let target = Geometry.cocoaRect(fromTopLeft: frame, primaryScreenHeight: primaryHeight)
            if transitionStart != nil, transitionMode == .glide, waiting.contains(id) {
                // The glide owns the panel's frame until it lands.
                if glideStarted[id] == nil, preExposeFrames[id].map({ $0 != frame }) ?? true {
                    glide(id, panel, to: target)  // opening: the first new frame reported
                } else if let at = glideStarted[id], Date().timeIntervalSince(at) >= Self.glideDuration + 0.03 {
                    waiting.remove(id)
                    revealedAt[id] = Date()
                    restack()
                    if dismissed.contains(id) { dismiss(id) }
                }
                if let i = windows.firstIndex(where: { $0.windowNumber == id }) { windows[i].frame = frame }
                continue
            }
            // Hidden panels move too, so they are in place when they come back.
            if panel.frame != target {
                if let at = revealedAt[id], Date().timeIntervalSince(at) < Self.nudgeWindow,
                    abs(panel.frame.minX - target.minX) <= Self.nudgeMax,
                    abs(panel.frame.maxY - target.maxY) <= Self.nudgeMax,
                    abs(panel.frame.width - target.width) <= Self.nudgeMax
                {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.15
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        panel.animator().setFrame(target, display: true)
                    }
                } else {
                    panel.setFrame(target, display: true)
                }
            }
            if waiting.contains(id), arrived(id, frame) {
                waiting.remove(id)
                revealedAt[id] = Date()
                restack()
                if dismissed.contains(id) { dismiss(id) } else { panel.fadeIn() }
            }
            if let i = windows.firstIndex(where: { $0.windowNumber == id }) { windows[i].frame = frame }
        }
        // The ghost markers look at the pointer. Every tick: panels move too (App Exposé,
        // drags), and pointerMoved only redraws when the pointer's spot on a panel changed.
        let mouse = NSEvent.mouseLocation
        for p in panels.values { p.pointerMoved(to: mouse) }
        endTransitionIfSettled()
    }

    /// App Exposé is about to open (`opening`) or close.
    func beginTransition(opening: Bool) {
        guard isShowing else { return }
        // A close that cuts an opening short keeps that transition's mode.
        if transitionStart == nil { transitionMode = Self.exposeTransition }
        revealOnArrival = false
        transitionStart = Date()
        revealedAt = [:]
        lastSeen = [:]
        glideStarted = [:]
        if opening {
            preExposeFrames = windowFrames
            destinations = [:]
        } else {
            // Every window goes back where it was before Exposé.
            destinations = preExposeFrames
            preExposeFrames = [:]
        }
        waiting = Set(panels.keys)
        switch transitionMode {
        case .fade:
            for p in panels.values { p.fadeOut(remove: false) }
        case .glide:
            guard !opening else { return }
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            for (id, panel) in panels {
                guard let old = destinations[id] else { continue }
                glide(id, panel, to: Geometry.cocoaRect(fromTopLeft: old, primaryScreenHeight: primaryHeight))
            }
        }
    }

    private func glide(_ id: CGWindowID, _ panel: OverlayPanel, to target: CGRect) {
        glideStarted[id] = Date()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Self.glideDuration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)  // ease
            panel.animator().setFrame(target, display: true)
        }
    }

    /// Whether a waiting window has reached where it is going.
    private func arrived(_ id: CGWindowID, _ frame: CGRect) -> Bool {
        if let dest = destinations[id] {
            let t = Self.arrivalTolerance
            return abs(frame.minX - dest.minX) <= t && abs(frame.minY - dest.minY) <= t
                && abs(frame.width - dest.width) <= t && abs(frame.height - dest.height) <= t
        }
        let now = Date()
        guard let seen = lastSeen[id] else {
            lastSeen[id] = (frame, now)
            return false
        }
        if seen.frame != frame {
            lastSeen[id] = (frame, now)
            return false
        }
        // Opening: it has moved off its old frame and held still for a moment.
        let moved = preExposeFrames[id].map { $0 != frame } ?? true
        return moved && now.timeIntervalSince(seen.at) >= Self.settleTime
    }

    /// Ends the transition once every panel is back, or brings back any that are still
    /// waiting after `maxTransition` (a window that never moved).
    private func endTransitionIfSettled() {
        guard let start = transitionStart else { return }
        if !waiting.isEmpty, Date().timeIntervalSince(start) < Self.maxTransition { return }
        if !waiting.isEmpty {
            restack()
            for id in waiting where dismissed.contains(id) { dismiss(id) }
            if transitionMode == .fade { for id in waiting { panels[id]?.fadeIn() } }
        }
        transitionStart = nil
        revealOnArrival = false
        glideStarted = [:]
        waiting = []
        destinations = [:]
        lastSeen = [:]
    }

    func hide() {
        guard !pinned else { return }
        tearDown()
    }

    /// The Style Tuner's on/off switch: hides even while pinned, to compare with and without.
    func setPreviewVisible(_ on: Bool) {
        if on { show() } else { tearDown() }
    }

    private func tearDown() {
        isAuto = false
        refreshTimer?.invalidate()
        refreshTimer = nil
        followLink?.invalidate()
        followLink = nil
        transitionStart = nil
        revealOnArrival = false
        dismissed = []
        waiting = []
        destinations = [:]
        lastSeen = [:]
        preExposeFrames = [:]
        glideStarted = [:]
        // Shown again during the fade? Those take other panels; these come back to `spare`
        // once they are out.
        for p in panels.values {
            p.fadeOut { [weak self] in
                p.park()
                self?.spare.append(p)
            }
        }
        panels.removeAll()
        restoreRelist?.cancel()
        restoreRelist = nil
        shelf.hide()
        isShowing = false
    }

    /// Shows or hides the shelf right away, when App Exposé starts or ends.
    func refreshShelf() {
        guard isShowing else { return }
        renderShelf(records: WindowRecordStore.load())
    }

    private func renderShelf(records: [WindowRecord]) {
        guard shelfWanted() else { return shelf.hide() }
        let items = minimized.map { m in
            Shelf.Item(
                model: Self.realModel(
                    for: KiroWindow(windowNumber: m.windowNumber ?? 0, frame: .zero, title: m.title, isMain: false),
                    records: records),
                window: m)
        }
        shelf.show(items)
    }

    /// A restored window takes a moment to come back on screen (about 1.5 s in App
    /// Exposé); once it is there (or after 3 s), the window list and the shelf are read
    /// again. Before, this waited a fixed 0.6 s, often too early.
    private func relistAfterRestore(_ id: CGWindowID?) {
        restoreRelist = PollUntil(every: 0.05, timeout: 3, until: {
            id.map { !KiroWindows.frames(of: [$0]).isEmpty } ?? false
        }) { [weak self] _ in
            guard let self, self.isShowing else { return }  // tearDown cancels this too
            self.windows = KiroWindows.list()
            self.minimized = Settings.showShelf ? KiroWindows.minimized() : []
            self.render(records: WindowRecordStore.load())
            // Exposé closing raised the Kiro windows over their panels.
            self.restack()
        }
    }

    private func render(records: [WindowRecord]) {
        renderShelf(records: records)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        // Back to front, so each panel can be placed right above its own window.
        for w in windows.reversed() where !dismissed.contains(w.windowNumber) {
            let model = Self.model(for: w, records: records)
            // Reuse a panel from an earlier show: building one (an NSHostingView) takes
            // ~20 ms, which held up the overlays in App Exposé.
            let panel = panels[w.windowNumber] ?? spare.popLast() ?? OverlayPanel(model: model)
            panel.update(model)
            if panels[w.windowNumber] == nil {
                panels[w.windowNumber] = panel
                panel.setFrame(Geometry.cocoaRect(fromTopLeft: w.frame, primaryScreenHeight: primaryHeight), display: false)
                // Same level as normal windows, ordered just above the Kiro window it covers,
                // so overlapping Kiro windows (and other apps on top) keep their stacking.
                panel.level = .normal
                panel.alphaValue = 0
                panel.order(.above, relativeTo: Int(w.windowNumber))
                // Auto-shown: App Exposé's windows are already where they land, give or
                // take its last few pixels of settling, which glide in (`nudgeWindow`).
                if revealOnArrival { revealedAt[w.windowNumber] = Date() }
                panel.fadeIn()
            }
        }
    }

    static func model(for w: KiroWindow, records: [WindowRecord]) -> OverlayModel {
        if TitleMatcher.isAgentFocus(title: w.title) {
            return OverlayModel(
                name: "Agent Focus", branch: nil, color: .white, status: .unknown, detail: nil,
                darkTheme: nil, titleOnly: true)
        }
        var m = realModel(for: w, records: records)
        if m.status == .unknown {
            if let at = lastMatched[w.windowNumber], Date().timeIntervalSince(at) < startingGrace {
                m.status = .starting
            }
        } else {
            lastMatched[w.windowNumber] = Date()
        }
        if let forced = Style.shared.statusOverride {
            m.status = forced
            let isWorkflow = forced.rawValue.hasPrefix("workflow")
            m.detail = isWorkflow ? (m.detail ?? "workflow sample-run, step 2/3") : nil
        }
        return m
    }

    private static func realModel(for w: KiroWindow, records: [WindowRecord]) -> OverlayModel {
        // Without Accessibility there are no window titles, so nothing can be matched.
        // Say so instead of "no status" (System Settings can show the switch on while this
        // build is not the one it was granted to).
        if !AXIsProcessTrusted() {
            return OverlayModel(
                name: "Kiro", branch: nil, color: .white, status: .unknown, detail: nil, darkTheme: nil,
                needsAccessibility: true)
        }
        if let r = TitleMatcher.match(title: w.title, records: records, windowIsMain: w.isMain) {
            return OverlayModel(
                name: r.displayName, branch: r.branch,
                color: Color(readableHex: r.color) ?? .white,
                status: r.status, detail: r.detail, darkTheme: r.darkTheme,
                needsReload: r.needsReload, needsAppUpdate: r.needsAppUpdate)
        }
        let name = w.title.isEmpty ? "Kiro" : TitleMatcher.guessName(from: w.title)
        return OverlayModel(name: name, branch: nil, color: .white, status: .unknown, detail: nil, darkTheme: nil)
    }
}

/// The display link's target (it needs an NSObject with an @objc selector).
@MainActor
private final class FollowTarget: NSObject {
    var tick: (() -> Void)?
    @objc func step(_ link: CADisplayLink) { tick?() }
}
