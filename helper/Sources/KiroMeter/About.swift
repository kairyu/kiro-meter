import AppKit
import SwiftUI

/// About window. Easter egg: hold the left button on the icon and the meter's beam sweeps
/// round once; after a full turn the ghost swells and bounces back to size, and the Style
/// Tuner opens. Letting go early turns the beam back.
struct AboutView: View {
    let openTuner: () -> Void
    /// Plain @State needs the SwiftUIMacros plugin, which the Command Line Tools lack.
    let hold = HoldState()
    /// Where the icon is on screen, for the eyes.
    let spot = ScreenSpot()

    /// One full turn of the beam, in seconds.
    static let sweepDuration = 2.0

    /// The icon in layers: the sweep turns on its own, the ghost bounces on its own.
    @MainActor static let layers: (base: NSImage, sweep: NSImage, glow: NSImage, ghost: NSImage, eyes: NSImage) = {
        @MainActor func layer(_ parts: Ghost.MeterParts) -> NSImage {
            guard let cg = Ghost.appIcon(size: 256, parts: parts) else { return NSImage() }
            return NSImage(cgImage: cg, size: NSSize(width: 128, height: 128))
        }
        return (layer(.base), layer(.sweep), layer(.glow), layer(.ghost), layer(.eyes))
    }()

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Image(nsImage: Self.layers.base).resizable()
                // Positive degrees turn clockwise on screen, about the meter's center (the
                // image's center).
                Image(nsImage: Self.layers.sweep).resizable()
                    .rotationEffect(.degrees(hold.sweep))
                Image(nsImage: Self.layers.glow).resizable()
                ZStack {
                    Image(nsImage: Self.layers.ghost).resizable()
                    // The eyes look at the pointer, wherever it is on screen.
                    TimelineView(.animation) { _ in
                        let look = eyeShift()
                        Image(nsImage: Self.layers.eyes).resizable()
                            .offset(x: look.width, y: look.height)
                    }
                }
                // Grows about its center and springs back.
                .scaleEffect(hold.enlarged ? 1.25 : 1)
            }
            .frame(width: 112, height: 112)
            .background(ScreenSpotReader(spot: spot))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in press() }
                    .onEnded { _ in release() }
            )
            .accessibilityLabel("Kiro Meter icon")
            Text("Kiro Meter")
                .font(.title2.bold())
            Text(version)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Every Kiro window looks the same. Find which ghost is which. Hold the key combo and every window shows its project and status.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)  // wrap instead of truncating
                .padding(.top, 4)
            Text("Unofficial. Not made by or affiliated with the Kiro team.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(28)
        .frame(width: 300)
    }

    /// The eyes' offset in view points (y down), toward the pointer.
    private func eyeShift() -> CGSize {
        guard let c = spot.center() else { return .zero }
        // The icon's ghost, in view points: the icon is drawn 256 px into 112 pt.
        let viewScale = 112.0 / 256.0
        let g = Ghost.iconGhostRect(size: 256)
        let ghostHeight = g.height * 0.735 * viewScale
        // Both in screen space (y up); `look` wants y down, so flip both.
        let p = NSEvent.mouseLocation
        let v = GhostMark.look(
            from: CGPoint(x: c.x, y: -c.y), to: CGPoint(x: p.x, y: -p.y), ghostHeight: ghostHeight)
        return CGSize(width: v.dx * g.width * viewScale, height: -v.dy * g.height * viewScale)
    }

    /// The button went down (DragGesture reports every move too; only the first counts).
    private func press() {
        guard !hold.holding, !hold.opening else { return }
        hold.holding = true
        hold.generation += 1
        let id = hold.generation
        let state = hold
        let open = openTuner
        withAnimation(.linear(duration: Self.sweepDuration)) {
            state.sweep = 360
        } completion: {
            // Only a turn that wasn't cut short by letting go.
            guard state.generation == id, state.holding else { return }
            state.opening = true
            withAnimation(.easeOut(duration: 0.14)) {
                state.enlarged = true
            } completion: {
                // Back to size with a bounce; the tuner opens once the ghost has settled.
                withAnimation(.spring(response: 0.35, dampingFraction: 0.35)) {
                    state.enlarged = false
                } completion: {
                    open()
                }
            }
        }
    }

    private func release() {
        hold.holding = false
        guard !hold.opening else { return }
        // Let go early: the beam turns back to where it rests.
        hold.generation += 1
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            hold.sweep = 0
        }
    }
}

@MainActor
@Observable
final class HoldState {
    /// The beam's turn from where it rests, in degrees clockwise.
    var sweep: Double = 0
    var enlarged = false
    var holding = false
    /// The turn completed and the tuner is about to open: the icon ignores the button.
    var opening = false
    /// Bumped on every press and early release, so a stale animation completion is ignored.
    var generation = 0
}

@MainActor
final class AboutController {
    private var window: NSWindow?
    private let openTuner: () -> Void

    init(openTuner: @escaping () -> Void) {
        self.openTuner = openTuner
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "About Kiro Meter"
            w.contentViewController = NSHostingController(rootView: AboutView(openTuner: { [weak self] in
                // Close and drop the window, so the next About starts fresh (beam at rest).
                self?.window?.close()
                self?.window = nil
                self?.openTuner()
            }))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Finds where a SwiftUI view is on screen: a plain NSView behind it whose window and
/// bounds give the screen rect.
@MainActor
final class ScreenSpot {
    weak var view: NSView?

    /// The view's center in screen coordinates (y up).
    func center() -> CGPoint? {
        guard let v = view, let w = v.window else { return nil }
        let r = w.convertToScreen(v.convert(v.bounds, to: nil))
        return CGPoint(x: r.midX, y: r.midY)
    }
}

struct ScreenSpotReader: NSViewRepresentable {
    let spot: ScreenSpot
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        spot.view = v
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) { spot.view = nsView }
}
