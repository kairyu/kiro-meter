import AppKit
import KiroMeterCore

/// Lights a small colored dot on the menu-bar icon: green while a Kiro window is running, blue
/// when a chat finished in a window you have not looked at since, orange while one waits
/// for you, red after a failed workflow. Reads the same window JSON files
/// as the overlays, re-reading them only when the folder changes, so it costs nothing
/// while statuses stay put. Needs no permission.
///
/// Still dots are drawn into the status item's image; idle keeps it a template image. A
/// colored image cannot be a template, so while a color is lit the ghost is drawn white or
/// black for the menu bar instead. The running dot is a layer over the image, pulsed by
/// Core Animation (checked on macOS 27). The first version's dot view never showed because
/// it took the button's bounds once, before layout (zero size); the layer is placed from the
/// button's bounds whenever they change. Menu-bar managers such as Thaw may re-draw a
/// hidden item from its image only, so there the running dot may not show.
@MainActor
final class StatusIndicatorController {
    private weak var button: NSStatusBarButton?
    private var source: DispatchSourceFileSystemObject?
    private var debounce: Timer?
    /// A Kiro window that crashed leaves its file behind without touching the folder, so
    /// check now and then as well (WindowRecordStore drops files of dead processes).
    private var fallback: Timer?
    private(set) var level: StatusIndicator = .off

    private var appearanceObservation: NSKeyValueObservation?

    /// The running dot: a layer over the image, so Core Animation can pulse it without any
    /// timer in Kiro Meter. Placed from the button's current bounds each time (an earlier view
    /// sized once at launch got zero bounds and never showed).
    private let dotLayer = CALayer()

    init(button: NSStatusBarButton?) {
        self.button = button
        if let button {
            button.wantsLayer = true
            dotLayer.isHidden = true
            dotLayer.backgroundColor = NSColor.systemGreen.cgColor
            button.layer?.addSublayer(dotLayer)
            button.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: button, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeDot() }
            }
        }
        // The menu bar turns light or dark with the wallpaper: redraw the colored ghost.
        appearanceObservation = button?.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.level != .off else { return }
                self.draw()
            }
        }
        NotificationCenter.default.addObserver(forName: Style.statusOverrideChanged, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.enabled else { return }
                self.refresh()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePulse() }
        }
    }

    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { start() } else { stop() }
        }
    }

    private func start() {
        let dir = WindowRecordStore.defaultDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
        if fd >= 0 {
            // Atomic writes (temp file + rename) and removals all change the folder itself.
            let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write], queue: .main)
            s.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            }
            s.setCancelHandler { close(fd) }
            s.resume()
            source = s
        }
        fallback = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        fallback?.tolerance = 5
        refresh()
    }

    private func stop() {
        source?.cancel()
        source = nil
        debounce?.invalidate()
        debounce = nil
        fallback?.invalidate()
        fallback = nil
        set(.off)
    }

    private func scheduleRefresh() {
        debounce?.invalidate()
        debounce = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        // Development aid: `open --env KIRO_METER_INDICATOR=running "Kiro Meter.app"` shows one level.
        if let forced = ProcessInfo.processInfo.environment["KIRO_METER_INDICATOR"].flatMap(Self.level(named:)) {
            return set(forced)
        }
        // The Style Tuner's "Show status" test value.
        if let forced = Style.shared.statusOverride {
            return set(StatusIndicator(forced))
        }
        set(StatusIndicator.summarize(WindowRecordStore.load()))
    }

    private static func level(named name: String) -> StatusIndicator? {
        ["off": .off, "idle": .idle, "running": .running, "done": .done, "failed": .failed, "waiting": .waiting][name]
    }

    private func set(_ new: StatusIndicator) {
        guard new != level else { return }
        level = new
        draw()
        updatePulse()
        DebugLog.write("status indicator: \(new) (\(StatusIndicator.summarize(WindowRecordStore.load()).rawValue))")
        if UserDefaults.standard.bool(forKey: "debugLog"), let img = button?.image,
            let tiff = img.tiffRepresentation
        {
            let url = WindowRecordStore.defaultDirectory.deletingLastPathComponent().appendingPathComponent("indicator.tiff")
            try? tiff.write(to: url)
        }
        button?.setAccessibilityValue(Self.spoken(new))
    }

    private func draw() {
        let dark = button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        switch level {
        case .off:
            button?.image = Ghost.menuBarImage()
        case .idle:
            button?.image = Ghost.menuBarImage(plainDot: true)
        case .running:
            // The image only clears the ring; the green dot is the pulsing layer on top.
            button?.image = Ghost.menuBarImage(dot: .clear, darkMenuBar: dark)
        default:
            button?.image = Self.color(level).map { Ghost.menuBarImage(dot: $0, darkMenuBar: dark) }
        }
    }

    /// Puts the dot layer exactly over the image's dot, from the button's bounds right now.
    private func placeDot() {
        guard let button else { return }
        let s = Ghost.menuBarSize
        let r = Ghost.indicatorRect
        let b = button.bounds
        let x = (b.width - s) / 2 + r.minX
        // indicatorRect is y-up within the image; the button may be flipped.
        let yUp = (b.height - s) / 2 + r.minY
        let y = button.isFlipped ? b.height - yUp - r.height : yUp
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dotLayer.frame = CGRect(x: x, y: y, width: r.width, height: r.height)
        dotLayer.cornerRadius = r.width / 2
        CATransaction.commit()
    }

    /// The running dot breathes: full to 30% and back every 1.8 s, drawn by Core Animation
    /// in the window server. Still with Reduce Motion.
    private func updatePulse() {
        let key = "pulse"
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dotLayer.isHidden = level != .running
        CATransaction.commit()
        guard level == .running else {
            dotLayer.removeAnimation(forKey: key)
            return
        }
        placeDot()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            dotLayer.removeAnimation(forKey: key)
            return
        }
        guard dotLayer.animation(forKey: key) == nil else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1.0
        // Same as Kiro's chat tab dot (tab-pulse: opacity 1 → 0.4 → 1, 2 s, ease-in-out).
        a.toValue = 0.4
        a.duration = 1.0
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.isRemovedOnCompletion = false
        dotLayer.add(a, forKey: key)
    }

    private static func color(_ l: StatusIndicator) -> NSColor? {
        switch l {
        case .off, .idle: nil
        case .running: .systemGreen
        case .done: .systemBlue
        case .failed: .systemRed
        case .waiting: .systemOrange
        }
    }

    private static func spoken(_ l: StatusIndicator) -> String? {
        switch l {
        case .off: nil
        case .idle: "Kiro is idle"
        case .running: "Kiro is running"
        case .done: "A Kiro session finished"
        case .failed: "A Kiro workflow failed"
        case .waiting: "Kiro is waiting for you"
        }
    }
}
