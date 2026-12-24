import AppKit
import SwiftUI
import KiroMeterCore

struct OverlayModel: Equatable {
    var name: String
    var branch: String?
    var color: Color
    var status: KiroMeterStatus
    var detail: String?
    var darkTheme: Bool?
    var needsReload = false
    var needsAppUpdate = false
    var needsAccessibility = false
    /// A Kiro window that is not a project (Agent Focus): show the title only.
    var titleOnly = false
}

extension KiroMeterStatus {
    var label: String {
        switch self {
        case .idle: "idle"
        case .running: "running"
        case .waiting: "waiting for approval"
        case .workflowRunning: "workflow running"
        case .workflowNeedsYou: "workflow needs you"
        case .workflowFailed: "workflow failed"
        case .workflowDone: "workflow done"
        case .doneUnchecked: "done, not checked"
        case .starting: "starting\u{2026}"
        case .unknown: "no status"
        }
    }

    var symbol: String {
        switch self {
        case .idle: "moon.zzz"
        case .running: "gearshape.fill"
        case .waiting: "hand.raised.fill"
        case .workflowRunning: "gearshape.2.fill"
        case .workflowNeedsYou: "exclamationmark.bubble.fill"
        case .workflowFailed: "xmark.octagon.fill"
        case .workflowDone: "checkmark.seal.fill"
        case .doneUnchecked: "checkmark.circle.fill"
        case .starting: "hourglass"
        case .unknown: "questionmark.circle"
        }
    }

    /// Glyph color on the frosted pill. Idle has no accent color, like an inactive Control
    /// Center button, so it uses the adaptive text color instead of gray.
    var glyphColor: Color {
        switch self {
        case .idle, .starting, .unknown: .primary
        default: tint
        }
    }

    var tint: Color {
        switch self {
        case .idle, .starting, .unknown: .gray
        case .running, .workflowRunning: .green
        case .waiting, .workflowNeedsYou: .orange
        case .workflowFailed: .red
        case .workflowDone, .doneUnchecked: .blue
        }
    }
}

/// The status pill's symbol. Running statuses spin: one gear for an agent turn, two for a
/// workflow, where each gear turns on its own axle (the two in opposite directions, as if
/// meshed) instead of the whole symbol turning. The single gear and the big gear turn at
/// the same speed; the small gear faster, by their size ratio. Still with Reduce Motion.
struct StatusGlyph: View {
    let status: KiroMeterStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Seconds per turn.
    static let period: Double = 2.5

    var body: some View {
        switch status {
        case .running, .workflowRunning:
            // Redraws every frame only while an overlay with a running window is on screen.
            TimelineView(.animation(paused: reduceMotion)) { ctx in
                let turns = reduceMotion ? 0 : ctx.date.timeIntervalSinceReferenceDate / Self.period
                let angle = Angle.degrees(turns.truncatingRemainder(dividingBy: 1) * 360)
                if status == .running {
                    gear(angle)
                } else {
                    // Laid out like gearshape.2.fill: a big gear up left, a small one down right.
                    ZStack {
                        gear(angle).font(.system(size: 15, weight: .semibold)).offset(x: -4, y: -3)
                        // Meshed gears move their rims at the same speed, so the small one
                        // turns faster by the size ratio (15/10). Offset by half a tooth so
                        // the teeth sit between each other.
                        gear(.degrees(-(turns * 15 / 10).truncatingRemainder(dividingBy: 1) * 360 + 22.5))
                            .font(.system(size: 10, weight: .semibold)).offset(x: 6, y: 5)
                    }
                    .frame(width: 26, height: 22)
                }
            }
        default:
            Image(systemName: status.symbol)
        }
    }

    private func gear(_ angle: Angle) -> some View {
        Image(systemName: "gearshape.fill").rotationEffect(angle)
    }
}

/// iOS Control Center style: the window behind is blurred and darkened, and the
/// information sits on one rounded glass tile with a bright specular rim.
struct OverlayView: View {
    let model: OverlayModel
    /// Drives the tile's slight grow-in and shrink-out (the panel fades as a whole).
    var appear: OverlayAppear? = nil
    /// Where the pointer is over this panel, for the ghost marker's eyes.
    var pointer: GhostPointer? = nil
    private var style: Style { Style.shared }

    var body: some View {
        if appear?.parked == true {
            Color.clear
        } else {
            overlay
        }
    }

    private var overlay: some View {
        ZStack {
            Backdrop(
                cornerRadius: style.windowCornerRadius, blurRadius: style.blurRadius,
                dimAlpha: style.dimAlpha, washAlpha: style.washAlpha,
                hideMaterialTint: style.hideMaterialTint)
            tile.padding(24)
                .environment(pointer)
                // Animate the scale and nothing else: the scoped form leaves layout alone.
                // Animating the whole view (withAnimation, or .animation(_:value:)) also
                // animated the first layout of a new panel, or the new size of a moved one,
                // so the tile flew in from the panel's corner.
                .animation(
                    appear.map {
                        $0.shown ? .easeOut(duration: OverlayPanel.fadeInDuration)
                            : .easeIn(duration: OverlayPanel.fadeOutDuration)
                    }
                ) { content in
                    content.scaleEffect(appear.map { $0.shown ? 1 : 0.94 } ?? 1)
                }
        }
    }

    private var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: style.tileRadius, style: .continuous)
    }

    /// The glass tile alone. Internal so the README demo renderer (Demo.swift) draws the
    /// exact same tile.
    @ViewBuilder var tile: some View {
        // One tile for every Kiro theme, like iOS Control Center. The text uses adaptive
        // hierarchical styles (.primary/.secondary), so glass renders it light or dark.
        let filled = content
            .padding(.horizontal, 40)
            .padding(.vertical, 30)
            .background(Color.white.opacity(style.tileWhite), in: tileShape)
            .background(Color.black.opacity(style.tileBlack), in: tileShape)
        glass(filled)
            .overlay(GlassRim(shape: tileShape, strength: style.rimStrength, width: style.rimWidth, glow: style.rimGlow))
            .shadow(color: .black.opacity(style.shadowOpacity), radius: style.shadowRadius, y: style.shadowRadius / 3)
    }

    @ViewBuilder private func glass(_ v: some View) -> some View {
        if #available(macOS 26.0, *) {
            switch style.tileGlass {
            case .regular: v.glassEffect(.regular, in: tileShape)
            case .clear: v.glassEffect(.clear, in: tileShape)
            case .none: v
            }
        } else {
            style.tileGlass == .none ? AnyView(v) : AnyView(v.background(.regularMaterial, in: tileShape))
        }
    }

    private var content: some View {
        VStack(spacing: 12) {
            // Text stays adaptive; the project color is a ghost marker, which reads on any tile.
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                if !model.titleOnly {
                    GhostMark(color: model.color, height: 28)
                }
                Text(model.name)
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
            }
            if let branch = model.branch {
                Label(branch, systemImage: "arrow.triangle.branch")
                    .font(.system(size: 18, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if model.titleOnly {
                EmptyView()
            } else if model.needsAccessibility {
                noticePill(
                    symbol: "lock.circle.fill", title: "Accessibility needed",
                    hint: "Turn on Kiro Meter in Privacy & Security \u{203A} Accessibility. If it is already on, remove it with \u{2212} and add it again.")
            } else if model.needsAppUpdate {
                // Checked first: reloading the window cannot fix an extension newer than the app.
                noticePill(
                    symbol: "arrow.down.circle.fill", title: "app update needed",
                    hint: "This window\u{2019}s extension is newer than the Kiro Meter app. Update the app.")
            } else if model.needsReload {
                noticePill(
                    symbol: "arrow.clockwise.circle.fill", title: "reload needed",
                    hint: "Run \u{201C}Developer: Reload Window\u{201D} to update Kiro Meter")
            } else {
                statusPill
            }
            if let detail = model.detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

extension OverlayView {
    /// Control Center button look by default: a frosted white pill, the glyph in the status
    /// color and the text adaptive. `solid` keeps the old pill filled with the status color.
    /// Shown instead of the status when the window's extension and the app don't match:
    /// the window runs an outdated extension, or one newer than this app.
    fileprivate func noticePill(symbol: String, title: String, hint: String) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(Color.orange)
                Text(title).foregroundStyle(Color.primary)
            }
            .font(.system(size: 20, weight: .semibold, design: .rounded))
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(Color.white.opacity(style.statusWhite), in: Capsule())
            .overlay(GlassRim(shape: Capsule(), strength: style.rimStrength * 0.6, width: 1, glow: 0))
            Text(hint)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder fileprivate var statusPill: some View {
        let label = HStack(spacing: 8) {
            StatusGlyph(status: model.status)
                .foregroundStyle(style.statusLook == .solid ? Color.white : model.status.glyphColor)
            Text(model.status.label)
                .foregroundStyle(style.statusLook == .solid ? Color.white : Color.primary)
        }
        .font(.system(size: 20, weight: .semibold, design: .rounded))
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        switch style.statusLook {
        case .solid:
            label.background(model.status.tint, in: Capsule())
        case .light:
            label
                .background(Color.white.opacity(style.statusWhite), in: Capsule())
                .overlay(GlassRim(shape: Capsule(), strength: style.rimStrength * 0.6, width: 1, glow: 0))
        }
    }
}

/// The light-catching edge of iOS glass tiles: bright where light hits (top-left and
/// bottom-right), almost invisible along the sides, plus a soft inner glow.
struct GlassRim<S: InsettableShape>: View {
    let shape: S
    var strength: Double = 1
    var width: Double = 1.2
    var glow: Double = 0.35

    private var highlight: AngularGradient {
        func w(_ o: Double) -> Color { .white.opacity(min(1, o * strength)) }
        return AngularGradient(
            stops: [
                .init(color: w(0.85), location: 0.0),
                .init(color: w(0.10), location: 0.18),
                .init(color: w(0.05), location: 0.32),
                .init(color: w(0.55), location: 0.5),
                .init(color: w(0.10), location: 0.68),
                .init(color: w(0.05), location: 0.82),
                .init(color: w(0.85), location: 1.0),
            ],
            center: .center,
            angle: .degrees(225))  // brightest toward the top-left
    }

    var body: some View {
        ZStack {
            shape.strokeBorder(highlight, lineWidth: 6)
                .blur(radius: 6)
                .opacity(glow)
                .clipShape(shape)
            shape.strokeBorder(highlight, lineWidth: width)
        }
        .allowsHitTesting(false)
    }
}

/// A behind-window blur with a configurable radius.
///
/// NSVisualEffectView has no public radius setting; it renders through an internal
/// CABackdropLayer whose "gaussianBlur" filter is fixed at 30 pt (macOS 27, verified by
/// dumping the layer tree). We lower that one value with KVC. If a future macOS renames
/// the layer or filter, nothing is found and the system default blur stays. Display only.
final class TunableBlurView: NSVisualEffectView {
    var blurRadius: CGFloat = 10 { didSet { applyRadius() } }
    /// Hide the material's own gray tint layers so only the blur and our dim/wash remain.
    var hideMaterialTint = true { didSet { applyRadius() } }

    override func layout() {
        super.layout()
        applyRadius()
    }

    override func updateLayer() {
        super.updateLayer()
        applyRadius()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyRadius()
        // AppKit rebuilds the backdrop filters when the window first goes on screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.applyRadius() }
    }

    private func applyRadius() {
        guard let root = layer else { return }
        var stack = [root]
        while let l = stack.popLast() {
            if String(describing: type(of: l)) == "CABackdropLayer",
                let filters = l.filters as? [NSObject],
                filters.contains(where: { ($0.value(forKey: "name") as? String) == "gaussianBlur" })
            {
                l.setValue(blurRadius, forKeyPath: "filters.gaussianBlur.inputRadius")
                for sibling in l.superlayer?.sublayers ?? [] where sibling !== l {
                    sibling.isHidden = hideMaterialTint
                }
            }
            stack.append(contentsOf: l.sublayers ?? [])
        }
    }
}

/// Control Center backdrop: the Kiro window behind, lightly blurred and dimmed (or washed
/// lighter), clipped to the window's own corner radius.
struct Backdrop: NSViewRepresentable {
    let cornerRadius: CGFloat
    let blurRadius: CGFloat
    let dimAlpha: CGFloat
    let washAlpha: CGFloat
    let hideMaterialTint: Bool

    @MainActor
    final class Coordinator {
        let dim = NSView()
        let wash = NSView()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let blur = TunableBlurView()
        blur.blendingMode = .behindWindow
        blur.material = .fullScreenUI
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        for v in [context.coordinator.dim, context.coordinator.wash] {
            v.wantsLayer = true
            v.frame = blur.bounds
            v.autoresizingMask = [.width, .height]
            blur.addSubview(v)
        }
        apply(blur, context.coordinator)
        return blur
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        apply(nsView, context.coordinator)
    }

    private func apply(_ view: NSView, _ c: Coordinator) {
        view.layer?.cornerRadius = cornerRadius
        if let blur = view as? TunableBlurView {
            blur.hideMaterialTint = hideMaterialTint
            blur.blurRadius = blurRadius
        }
        c.dim.layer?.backgroundColor = NSColor.black.withAlphaComponent(dimAlpha).cgColor
        c.wash.layer?.backgroundColor = NSColor.white.withAlphaComponent(washAlpha).cgColor
    }
}

/// Whether a panel's tile is at full size; animated by OverlayPanel.fadeIn/fadeOut.
@MainActor
@Observable
final class OverlayAppear {
    var shown = false
    /// Kept for reuse while off screen: draws nothing, so a running window's spinning
    /// gear (a TimelineView) stops redrawing. Spare panels did that 60 times a second.
    var parked = false
}

/// A click-through panel sitting on top of one Kiro window.
@MainActor
final class OverlayPanel: NSPanel {
    private let host: NSHostingView<OverlayView>
    private let appear: OverlayAppear
    private let pointer = GhostPointer()
    /// Same timing as the README demo (Demo.swift): in over 0.18 s, out over 0.14 s, the
    /// tile growing from 94% as it fades in and shrinking back as it fades out.
    static let fadeInDuration: TimeInterval = 0.18
    static let fadeOutDuration: TimeInterval = 0.14

    init(model: OverlayModel) {
        // The view gets its appear state from the start: built without it first, the tile
        // drew at full size, then shrank to 94% when the state arrived (animated), then
        // grew back as it faded in, a big-small-big morph on every new overlay.
        let appear = OverlayAppear()
        self.appear = appear
        let pointer = self.pointer
        host = NSHostingView(rootView: OverlayView(model: model, appear: appear, pointer: pointer))
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = host
    }

    /// Tells the ghost marker where the pointer is (`screen`: like NSEvent.mouseLocation).
    func pointerMoved(to screen: NSPoint) {
        // The hosting view fills the panel; SwiftUI's .global space there is y down.
        let p = CGPoint(x: screen.x - frame.minX, y: frame.maxY - screen.y)
        if pointer.location != p { pointer.location = p }
    }

    /// Off screen for reuse: stop drawing (see OverlayAppear.parked).
    func park() { appear.parked = true }

    /// Fades in from transparent, the tile growing to full size.
    func fadeIn() {
        appear.parked = false
        alphaValue = 0
        // Lay the content out at the panel's current size first, so nothing but the fade
        // and the scale moves.
        host.layoutSubtreeIfNeeded()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Self.fadeInDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
        // On the next turn of the run loop, so a new panel has drawn its tile at 94% once
        // and the grow starts from there.
        let appear = appear
        DispatchQueue.main.async { appear.shown = true }
    }

    /// Fades out, the tile shrinking a little, then leaves the screen (with `remove`;
    /// without it the panel stays ordered in, invisible, to fade back in later).
    func fadeOut(remove: Bool = true, then done: (@MainActor () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Self.fadeOutDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            guard remove else { return }
            MainActor.assumeIsolated {
                self?.orderOut(nil)
                done?()
            }
        }
        appear.shown = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// What the panel shows now.
    var model: OverlayModel { host.rootView.model }

    func update(_ model: OverlayModel) {
        if host.rootView.model != model { host.rootView = OverlayView(model: model, appear: appear, pointer: pointer) }
        // Called every 0.5 s while showing, so tuner changes to the appearance apply quickly.
        let wanted = Style.shared.appearance.nsAppearance(kiroDark: model.darkTheme ?? KiroTheme.shared.isDark)
        if appearance?.name != wanted?.name { appearance = wanted }
    }
}

extension Color {
    /// Project color, lightened if needed so the dot stays visible.
    init?(readableHex hex: String?) {
        guard let c = RGB(hex: hex)?.readableOnDark() else { return nil }
        self.init(red: c.r, green: c.g, blue: c.b)
    }
}

/// A rim in a project's color around a window, pulsing once and fading out. Marks the
/// window just picked in an App Exposé Kiro Meter didn't open: the overlays go away with
/// that App Exposé, so without it the picked window is hard to find among many.
@MainActor
final class WindowHighlight {
    private var panel: NSPanel?
    private var hideTimer: Timer?
    private var waiting: PollUntil?
    static let duration: TimeInterval = 1.1

    /// Flashes once the window is at `home` (top-left-origin, within 0.5 pt), or after
    /// `timeout` wherever it is; nothing if it is not on screen then (closed, minimized).
    /// After App Exposé or a restore that is when the window is back; otherwise it is
    /// there already.
    func flash(
        over windowNumber: CGWindowID, color: Color, cornerRadius: Double, whenAt home: CGRect,
        timeout: TimeInterval = 1.5
    ) {
        func at(_ r: CGRect?) -> Bool {
            guard let r else { return false }
            return abs(r.minX - home.minX) <= 0.5 && abs(r.minY - home.minY) <= 0.5 && abs(r.width - home.width) <= 0.5
        }
        waiting = PollUntil(every: 1.0 / 60, timeout: timeout, until: { at(KiroWindows.frames(of: [windowNumber])[windowNumber]) }) {
            [weak self] _ in
            guard let frame = KiroWindows.frames(of: [windowNumber])[windowNumber] else { return }
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            self?.flash(
                over: windowNumber, frame: Geometry.cocoaRect(fromTopLeft: frame, primaryScreenHeight: primaryHeight),
                color: color, cornerRadius: cornerRadius)
        }
    }

    /// `frame` in Cocoa screen coordinates; the rim is drawn just inside it.
    func flash(over windowNumber: CGWindowID, frame: CGRect, color: Color, cornerRadius: Double) {
        hide()
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.level = .normal
        p.contentView = NSHostingView(rootView: RimFlash(color: color, cornerRadius: cornerRadius))
        p.order(.above, relativeTo: Int(windowNumber))
        panel = p
        // The click raises the window a moment later, over the rim: keep putting the rim
        // back above it while it shows.
        let start = Date()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date().timeIntervalSince(start) >= Self.duration { return self.hide() }
                self.panel?.order(.above, relativeTo: Int(windowNumber))
            }
        }
    }

    func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

/// The rim: swells and glows, then thins and fades out, over `WindowHighlight.duration`.
private struct RimFlash: View {
    let color: Color
    let cornerRadius: Double

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.clear
            .keyframeAnimator(initialValue: Pulse(), repeating: false) { content, v in
                content.overlay {
                    shape.strokeBorder(color, lineWidth: 3 + 5 * v.swell)
                        .shadow(color: color.opacity(0.9 * v.swell), radius: 20 * v.swell)
                        .opacity(v.opacity)
                }
            } keyframes: { _ in
                KeyframeTrack(\.swell) {
                    CubicKeyframe(1, duration: 0.25)
                    CubicKeyframe(0, duration: 0.5)
                }
                KeyframeTrack(\.opacity) {
                    CubicKeyframe(1, duration: 0.75)
                    CubicKeyframe(0, duration: 0.3)
                }
            }
    }

    struct Pulse {
        var swell = 0.0
        var opacity = 1.0
    }
}
