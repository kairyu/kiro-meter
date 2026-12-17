import AppKit
import CoreImage
import SwiftUI
import KiroMeterCore

/// Renders the README demo, one dark-theme loop in two acts:
///
/// 1. Four Kiro windows side by side. ⌃⌥ goes down, every window answers with its tile,
///    and the keys come back up.
/// 2. A slanted wipe cuts to a second setup: the same windows piled up, as they end up in
///    real use (the wipe marks a scene change; Kiro Meter never moves windows). ⌃⌥ goes down, but only
///    the front window's tile can be seen. ⌘ goes down too: App Exposé spreads the pile
///    out with a tile on each window, and the shelf shows the minimized window. ⌘ comes
///    up, the pile comes back, ⌃⌥ comes up, and the wipe cuts back to the first setup.
///
/// The menu-bar icon shows the status indicator for the most urgent window throughout
/// (orange: docs-site waits for approval). The tiles and the shelf are the app's own
/// `OverlayView.tile` and `ShelfView` with the default style, so the GIF shows the real
/// look. The window behind a tile is approximated with a Core Image blur, since the real
/// overlay's behind-window blur cannot be rendered offscreen. Projects and text are made up.
///
///   KiroMeter --render-demo <dir>         writes frame-000.png… and icon.png into <dir>
///   KiroMeter --render-icon-sheet <png>   app icon sizes and every menu-bar icon state
@MainActor
enum Demo {
    static let size = CGSize(width: 1280, height: 800)
    static let fps = 20.0
    static let duration = 11.0
    /// Frames are rendered at 1x (1280 px): the GIF is scaled to 960 px anyway, and 2x
    /// frames (~4 MB each) need well over a gigabyte of disk.
    static let frameScale = 1.0

    /// Every mock window is drawn at this size and scaled to where it sits.
    static let windowSize = CGSize(width: 720, height: 430)

    struct DemoWindow {
        let model: OverlayModel
        /// Side by side (act 1).
        let tiled: CGRect
        /// Piled up (act 2).
        let piled: CGRect
        /// Spread out by App Exposé (act 2, ⌘ held).
        let spread: CGRect
    }

    /// Back to front in the pile.
    static let windows: [DemoWindow] = {
        let models = [
            OverlayModel(
                name: "api-server", branch: "fix/rate-limit", color: Color(hex: 0xFF8A4C),
                status: .workflowRunning, detail: "workflow ci-fixes, step 2/3 (wf-coder)", darkTheme: nil),
            OverlayModel(
                name: "docs-site", branch: "main", color: Color(hex: 0x3DDC97),
                status: .waiting, detail: "Publish the changelog page", darkTheme: nil),
            OverlayModel(
                name: "mobile-client", branch: "main", color: Color(hex: 0x38C6F4),
                status: .idle, detail: nil, darkTheme: nil),
            OverlayModel(
                name: "weather-app", branch: "feat/hourly-chart", color: Color(hex: 0x8B7BFF),
                status: .running, detail: "Add an hourly forecast chart", darkTheme: nil),
        ]
        let ws = windowSize
        // Act 1: a 2 x 2 grid filling the screen below the menu bar.
        let tw = 616.0, th = tw * ws.height / ws.width, gap = 16.0, top = 44.0
        let left = (size.width - 2 * tw - gap) / 2
        func tile(_ col: Double, _ row: Double) -> CGRect {
            CGRect(x: left + col * (tw + gap), y: top + row * (th + gap), width: tw, height: th)
        }
        let tiles = [tile(0, 1), tile(1, 0), tile(1, 1), tile(0, 0)]
        // App Exposé's grid, above the shelf: columns close together and centred.
        let eTop = 46.0, eBottom = 516.0, eGap = 48.0
        let cellH = (eBottom - eTop) / 2
        let scale = min((size.width - 80) / 2 - 40, (cellH - 24) * ws.width / ws.height) / ws.width
        let sw = ws.width * scale, sh = ws.height * scale
        let x0 = (size.width - (2 * sw + eGap)) / 2
        func spread(_ cell: Int) -> CGRect {
            let col = Double(cell % 2), row = Double(cell / 2)
            return CGRect(x: x0 + col * (sw + eGap), y: eTop + row * cellH + (cellH - sh) / 2, width: sw, height: sh)
        }
        let cells = [1, 0, 3, 2]
        return models.enumerated().map { i, m in
            DemoWindow(
                model: m, tiled: tiles[i],
                piled: CGRect(x: 60 + Double(i) * 110, y: 66 + Double(i) * 58, width: ws.width, height: ws.height),
                spread: spread(cells[i]))
        }
    }()

    static let minimizedModel = OverlayModel(
        name: "infra-cdk", branch: "feat/vpc-endpoints", color: Color(hex: 0xF2C14E),
        status: .doneUnchecked, detail: nil, darkTheme: nil)

    struct FrameState {
        /// 0 = no tiles, 1 = fully shown.
        var overlay: Double
        /// ⌃⌥ held.
        var keys: Bool
        /// nil = no ⌘ key cap (act 1); otherwise whether ⌘ is held.
        var command: Bool?
        /// The setup on screen before the current wipe: false = side by side, true = piled.
        var fromPiled: Bool
        /// How far the other setup has wiped in from the left, 0...1 (0 = no wipe).
        var wipe: Double
        /// 0 = where they sit, 1 = spread out by App Exposé.
        var expose: Double
    }

    static func state(at t: Double) -> FrameState {
        func ease(_ x: Double) -> Double { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }
        // One hold of ⌃⌥: keys down at `down`, tiles in 0.5 s later, keys up at `up`.
        func hold(_ down: Double, _ up: Double) -> (Double, Bool)? {
            let shown = down + 0.5
            guard t >= down, t < up + 0.2 else { return nil }
            if t < shown { return (0, true) }
            if t < up { return (ease((t - shown) / 0.18), true) }
            return (1 - ease((t - up) / 0.14), false)
        }
        let (overlay, keys) = hold(0.5, 2.6) ?? hold(4.3, 9.2) ?? (0, false)
        // Wipe to the pile, and back to side by side so the GIF loops.
        let fromPiled: Bool, wipe: Double
        switch t {
        case ..<3.0: (fromPiled, wipe) = (false, 0)
        case ..<3.8: (fromPiled, wipe) = (false, ease((t - 3.0) / 0.8))
        case ..<9.6: (fromPiled, wipe) = (true, 0)
        case ..<10.4: (fromPiled, wipe) = (true, ease((t - 9.6) / 0.8))
        default: (fromPiled, wipe) = (false, 0)
        }
        let cmdDown = 5.6, cmdUp = 8.2
        let command: Bool? = t >= 4.0 && t < 9.6 ? (t >= cmdDown && t < cmdUp) : nil
        let expose: Double =
            t < cmdDown ? 0 : t < cmdUp ? ease((t - cmdDown) / 0.45) : 1 - ease((t - cmdUp) / 0.4)
        return FrameState(
            overlay: overlay, keys: keys, command: command, fromPiled: fromPiled, wipe: wipe, expose: expose)
    }

    static func render(to dir: URL) throws {
        _ = NSApplication.shared
        let style = Style.shared
        style.persists = false
        style.reset()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        snapshots = try windows.map { try snapshot(name: $0.model.name) }
        let count = Int(duration * fps)
        for i in 0..<count {
            let renderer = ImageRenderer(content: Scene(state: state(at: Double(i) / fps)))
            renderer.scale = frameScale
            guard let cg = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
            try png(cg, to: dir.appendingPathComponent(String(format: "frame-%03d.png", i)))
        }
        if let icon = Ghost.appIcon(size: 512) {
            try png(icon, to: dir.appendingPathComponent("icon.png"))
        }
    }

    /// Sharp and blurred images of each mock window, rendered once. SwiftUI's .blur does
    /// not render correctly through ImageRenderer, so the blur is done with Core Image.
    struct Snapshot {
        let sharp: CGImage
        let blurred: CGImage
    }
    static var snapshots: [Snapshot] = []

    static func snapshot(name: String) throws -> Snapshot {
        let r = ImageRenderer(
            content: MockKiroWindow(name: name, dark: true).frame(width: windowSize.width, height: windowSize.height))
        r.scale = 2
        guard let sharp = r.cgImage else { throw CocoaError(.fileWriteUnknown) }
        let input = CIImage(cgImage: sharp)
        let radius = Style.shared.blurRadius * 2  // points to pixels at scale 2
        let blurredCI = input.clampedToExtent()
            .applyingGaussianBlur(sigma: radius)
            .cropped(to: input.extent)
        guard let blurred = CIContext().createCGImage(blurredCI, from: input.extent) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return Snapshot(sharp: sharp, blurred: blurred)
    }

    static func png(_ cg: CGImage, to url: URL) throws {
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
    }

    // MARK: Scene

    struct Scene: View {
        let state: FrameState

        var body: some View {
            let w = Demo.size.width, h = Demo.size.height
            ZStack(alignment: .topLeading) {
                Setup(piled: state.fromPiled, state: state)
                if state.wipe > 0 {
                    // The other setup wipes in from the left along a slanted edge, with a
                    // soft bright line on that edge.
                    let edge = WipeEdge(progress: state.wipe, size: Demo.size)
                    Setup(piled: !state.fromPiled, state: state)
                        .mask { edge.covered }
                    edge.line
                        .stroke(Color.white.opacity(0.6), lineWidth: 10)
                        .blur(radius: 6)
                }
                KeyCaps(down: state.keys, command: state.command)
                    .padding(.bottom, 26)
                    .frame(width: w, height: h, alignment: .bottom)
            }
            .frame(width: w, height: h)
            .clipped()
        }
    }

    /// One setup: the desktop with the windows side by side or piled (and then spread by
    /// App Exposé while ⌘ is held).
    struct Setup: View {
        let piled: Bool
        let state: FrameState

        var body: some View {
            let w = Demo.size.width
            let e = piled ? state.expose : 0
            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [Color(hex: 0x2B1E5C), Color(hex: 0x5A3E9E), Color(hex: 0x2F6E9E)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                MenuBar()
                // App Exposé darkens the desktop behind the spread windows.
                Color.black.opacity(0.35 * e)
                ForEach(Array(Demo.windows.enumerated()), id: \.offset) { i, x in
                    let f = lerp(piled ? x.piled : x.tiled, x.spread, e)
                    WindowWithOverlay(model: x.model, snapshot: Demo.snapshots[i], overlay: state.overlay)
                        .frame(width: Demo.windowSize.width, height: Demo.windowSize.height)
                        .scaleEffect(f.width / Demo.windowSize.width, anchor: .topLeading)
                        .offset(x: f.minX, y: f.minY)
                }
                // The shelf of minimized windows, only in App Exposé with ⌃⌥ held.
                let shelf = ShelfLayout.size(count: 1)
                ShelfView(models: [Demo.minimizedModel])
                    .environment(\.colorScheme, .dark)
                    .opacity(e * state.overlay)
                    .offset(x: (w - shelf.width) / 2, y: 700 - shelf.height)
            }
            .frame(width: Demo.size.width, height: Demo.size.height, alignment: .topLeading)
        }

        private func lerp(_ a: CGRect, _ b: CGRect, _ t: Double) -> CGRect {
            CGRect(
                x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
                width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
        }
    }

    /// A wipe edge tilted from vertical, so the next setup sweeps in at an angle.
    struct WipeEdge {
        let progress: Double
        let size: CGSize
        static let angle = 14.0  // degrees from vertical

        /// The edge's x at the top; the bottom is `slant` further left. It runs from fully
        /// off screen on the left to fully off screen on the right.
        private var slant: Double { size.height * tan(Self.angle * .pi / 180) }
        private var topX: Double { progress * (size.width + slant + 40) - 20 }

        var covered: Path {
            Path { p in
                p.move(to: CGPoint(x: -slant - 40, y: 0))
                p.addLine(to: CGPoint(x: topX, y: 0))
                p.addLine(to: CGPoint(x: topX - slant, y: size.height))
                p.addLine(to: CGPoint(x: -slant - 40, y: size.height))
                p.closeSubpath()
            }
        }

        var line: Path {
            Path { p in
                p.move(to: CGPoint(x: topX, y: 0))
                p.addLine(to: CGPoint(x: topX - slant, y: size.height))
            }
        }
    }

    struct WindowWithOverlay: View {
        let model: OverlayModel
        let snapshot: Snapshot
        let overlay: Double

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            ZStack {
                Image(decorative: snapshot.sharp, scale: 2).resizable()
                Image(decorative: snapshot.blurred, scale: 2).resizable().opacity(overlay)
                Color.black.opacity(Style.shared.dimAlpha * overlay)
                if overlay > 0 {
                    OverlayView(model: model).tile
                        .environment(\.colorScheme, .dark)
                        .scaleEffect(0.91 * (0.94 + 0.06 * overlay))
                        .opacity(overlay)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        }
    }

    // MARK: Mock desktop pieces

    struct MenuBar: View {
        var body: some View {
            HStack(spacing: 18) {
                Image(systemName: "apple.logo").font(.system(size: 15, weight: .semibold))
                Text("Kiro").font(.system(size: 13, weight: .bold))
                ForEach(["File", "Edit", "Selection", "View", "Go", "Run", "Terminal", "Window", "Help"], id: \.self) {
                    Text($0).font(.system(size: 13))
                }
                Spacer()
                MenuBarIcon(dot: Color(nsColor: .systemOrange))
                Image(systemName: "wifi").font(.system(size: 13, weight: .semibold))
                Image(systemName: "battery.75percent").font(.system(size: 15))
                Text("Thu 9:41").font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(width: Demo.size.width, height: 28)
            .background(Color.black.opacity(0.18))
        }
    }

    /// The menu-bar icon with the status indicator, as the app draws it: a ring cleared
    /// round the bottom-right corner and the colored dot in it. Built from the template
    /// icon here because the colored NSImage picks its ink from the drawing appearance,
    /// which ImageRenderer doesn't set to the menu bar's.
    struct MenuBarIcon: View {
        let dot: Color

        var body: some View {
            let s = Ghost.menuBarSize, r = Ghost.indicatorRect, gap = Ghost.indicatorGap
            let dotRect = CGRect(x: r.minX, y: s - r.maxY, width: r.width, height: r.height)  // y down
            ZStack(alignment: .topLeading) {
                Image(nsImage: Ghost.menuBarImage()).renderingMode(.template)
                    .mask {
                        Canvas { ctx, size in
                            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                            ctx.blendMode = .destinationOut
                            ctx.fill(Path(ellipseIn: dotRect.insetBy(dx: -gap, dy: -gap)), with: .color(.black))
                        }
                    }
                Circle().fill(dot)
                    .frame(width: dotRect.width, height: dotRect.height)
                    .offset(x: dotRect.minX, y: dotRect.minY)
            }
            .frame(width: s, height: s)
        }
    }

    struct KeyCaps: View {
        let down: Bool
        /// nil: no ⌘ key. Otherwise a ⌘ cap after the others, shown while true.
        var command: Bool? = nil

        var body: some View {
            HStack(spacing: 10) {
                cap("⌃", "control").opacity(down ? 1 : 0)
                cap("⌥", "option").opacity(down ? 1 : 0)
                if let command {
                    cap("⌘", "command").opacity(command ? 1 : 0)
                }
            }
        }

        private func cap(_ glyph: String, _ name: String) -> some View {
            VStack(spacing: 2) {
                Text(glyph).font(.system(size: 26, weight: .medium))
                Text(name).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Color(hex: 0x2A2A33))
            .frame(width: 84, height: 66)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(hex: 0xF4F4F7))
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 4))
        }
    }

    /// A Kiro-like window: title bar, activity bar, file tree, editor, and the agent chat.
    struct MockKiroWindow: View {
        let name: String
        let dark: Bool

        private var bg: Color { dark ? Color(hex: 0x1B1B22) : Color(hex: 0xFAFAFC) }
        private var panel: Color { dark ? Color(hex: 0x15151B) : Color(hex: 0xF0F0F4) }
        private var line: Color { dark ? Color.white.opacity(0.14) : Color.black.opacity(0.12) }
        private var text: Color { dark ? Color.white.opacity(0.72) : Color.black.opacity(0.7) }
        private let accent = Color(hex: 0x8B5CF6)

        var body: some View {
            VStack(spacing: 0) {
                titleBar
                HStack(spacing: 0) {
                    activityBar
                    sidebar
                    editor
                    chat
                }
            }
            .background(bg)
        }

        private var titleBar: some View {
            ZStack {
                HStack(spacing: 7) {
                    ForEach([Color(hex: 0xFF5F57), Color(hex: 0xFEBC2E), Color(hex: 0x28C840)], id: \.self) {
                        Circle().fill($0).frame(width: 11, height: 11)
                    }
                    Spacer()
                }
                .padding(.leading, 12)
                Text("\(name) — Kiro").font(.system(size: 11, weight: .medium)).foregroundStyle(text)
            }
            .frame(height: 28)
            .background(panel)
        }

        private var activityBar: some View {
            VStack(spacing: 14) {
                ForEach(0..<5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(i == 4 ? accent : line)
                        .frame(width: 16, height: 16)
                }
                Spacer()
            }
            .padding(.top, 12)
            .frame(width: 34)
            .background(panel)
        }

        private var sidebar: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(name.uppercased()).font(.system(size: 9, weight: .bold)).foregroundStyle(text.opacity(0.7))
                ForEach(Array([70, 54, 88, 62, 46, 80, 58, 72, 50].enumerated()), id: \.offset) { i, w in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill([Color(hex: 0x6CB6FF), Color(hex: 0xF2C14E), accent][i % 3].opacity(0.8))
                            .frame(width: 8, height: 8)
                        Capsule().fill(line).frame(width: CGFloat(w), height: 6)
                    }
                    .padding(.leading, i % 3 == 0 ? 0 : 12)
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 128)
            .background(panel.opacity(0.6))
        }

        private var editor: some View {
            let palette = [Color(hex: 0xC792EA), Color(hex: 0x82AAFF), Color(hex: 0xC3E88D), Color(hex: 0xF78C6C)]
            return VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Capsule().fill(accent.opacity(0.35)).frame(width: 70, height: 14)
                    Capsule().fill(line).frame(width: 56, height: 14)
                }
                .padding(.bottom, 4)
                ForEach(Array([120, 180, 90, 210, 150, 60, 170, 130, 200, 80, 140, 110, 160].enumerated()), id: \.offset) {
                    i, w in
                    HStack(spacing: 6) {
                        Capsule().fill(palette[i % 4].opacity(dark ? 0.75 : 0.9)).frame(width: CGFloat(w) * 0.3, height: 6)
                        Capsule().fill(line.opacity(1.6)).frame(width: CGFloat(w) * 0.7, height: 6)
                    }
                    .padding(.leading, CGFloat([0, 14, 28, 14, 0][i % 5]))
                }
                Spacer()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var chat: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text("Kiro").font(.system(size: 10, weight: .bold)).foregroundStyle(accent)
                bubble(width: 120, lines: 2, mine: true)
                bubble(width: 140, lines: 4, mine: false)
                bubble(width: 100, lines: 1, mine: true)
                bubble(width: 140, lines: 3, mine: false)
                Spacer()
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(line, lineWidth: 1)
                    .frame(height: 30)
            }
            .padding(10)
            .frame(width: 166)
            .background(panel.opacity(0.6))
        }

        private func bubble(width: CGFloat, lines: Int, mine: Bool) -> some View {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<lines, id: \.self) { i in
                    Capsule().fill(mine ? Color.white.opacity(0.8) : line.opacity(1.5))
                        .frame(width: i == lines - 1 ? width * 0.6 : width, height: 5)
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(mine ? accent.opacity(0.85) : (dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))))
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        }
    }

    // MARK: Icon sheet

    /// A sheet for reviewing icon changes: the app icon at 512, 128 and 32 px, then the
    /// menu-bar icon at 8x on a light and a dark bar for every indicator state (no dot,
    /// idle, running, done, failed, waiting).
    static func renderIconSheet(to url: URL) throws {
        _ = NSApplication.shared
        let W = 1400, H = 900
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let gc = NSGraphicsContext(bitmapImageRep: rep)
        else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = gc
        NSColor(white: 0.95, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: W, height: H).fill()
        let ctx = gc.cgContext
        var x: CGFloat = 40
        for px in [512, 128, 32] {
            if let img = Ghost.appIcon(size: px) {
                let y = CGFloat(H) - 40 - 512 + CGFloat(512 - px) / 2
                ctx.draw(img, in: CGRect(x: x, y: y, width: CGFloat(px), height: CGFloat(px)))
            }
            x += CGFloat(px) + 40
        }
        let states: [(NSColor?, Bool)] = [
            (nil, false), (nil, true), (.systemGreen, false), (.systemBlue, false), (.systemRed, false),
            (.systemOrange, false),
        ]
        let cell: CGFloat = 144
        for (row, dark) in [true, false].enumerated() {
            let y = CGFloat(row) * (cell + 20) + 20
            let bg = dark ? NSColor(white: 0.18, alpha: 1) : NSColor(white: 0.97, alpha: 1)
            let fg = dark ? NSColor.white : NSColor.black
            for (i, st) in states.enumerated() {
                let r = NSRect(x: 40 + CGFloat(i) * (cell + 16), y: y, width: cell, height: cell)
                bg.setFill()
                r.fill()
                let img = Ghost.menuBarImage(dot: st.0, plainDot: st.1, darkMenuBar: dark)
                if img.isTemplate {
                    let tinted = NSImage(size: img.size, flipped: false) { rr in
                        img.draw(in: rr)
                        fg.setFill()
                        rr.fill(using: .sourceAtop)
                        return true
                    }
                    tinted.draw(in: r)
                } else {
                    NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance { img.draw(in: r) }
                }
            }
        }
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}
