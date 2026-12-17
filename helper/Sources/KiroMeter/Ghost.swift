import AppKit
import SwiftUI

/// Kiro Meter's ghost and icons. Our own drawing, not Kiro's logo (Kiro Meter is unofficial).
/// One ghost path feeds the overlay tiles (raising one arm, "here!"), the
/// menu-bar icon, the About window and the app icon (both without the arm), so they match.
@MainActor
enum Ghost {
    /// Body in a unit square, y up.
    static let body: CGPath = {
        let p = CGMutablePath()
        // Round head, straight sides, three scallops along the bottom.
        p.move(to: CGPoint(x: 0.2, y: 0.56))
        p.addArc(center: CGPoint(x: 0.5, y: 0.56), radius: 0.3, startAngle: .pi, endAngle: 0, clockwise: true)
        p.addLine(to: CGPoint(x: 0.8, y: 0.2))
        p.addQuadCurve(to: CGPoint(x: 0.6, y: 0.2), control: CGPoint(x: 0.7, y: 0.05))
        p.addQuadCurve(to: CGPoint(x: 0.4, y: 0.2), control: CGPoint(x: 0.5, y: 0.05))
        p.addQuadCurve(to: CGPoint(x: 0.2, y: 0.2), control: CGPoint(x: 0.3, y: 0.05))
        p.closeSubpath()
        return p
    }()

    /// Raised arm: the ghost's right hand, a capsule from the viewer's left side, up and out.
    /// Used by the overlay tiles only. Filled on its own, because its winding would cancel the
    /// body where they overlap.
    static let arm: CGPath = {
        var t = CGAffineTransform(translationX: 0.26, y: 0.41).scaledBy(x: -1, y: 1).rotated(by: .pi / 3.3)
        return CGPath(
            roundedRect: CGRect(x: -0.04, y: -0.065, width: 0.36, height: 0.13),
            cornerWidth: 0.065, cornerHeight: 0.065, transform: &t)
    }()

    static let eyes: [CGRect] = [
        CGRect(x: 0.37, y: 0.52, width: 0.075, height: 0.12),
        CGRect(x: 0.555, y: 0.52, width: 0.075, height: 0.12),
    ]

    /// Draws the ghost into `rect`. With `eyeColor` nil the eyes are punched out, which is
    /// what a template (menu-bar) image needs.
    static func draw(in ctx: CGContext, rect: CGRect, body: CGColor, eyeColor: CGColor?, withArm: Bool = true) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width, y: rect.height)
        ctx.setFillColor(body)
        for part in withArm ? [Self.body, arm] : [Self.body] {
            ctx.addPath(part)
            ctx.fillPath()
        }
        if let eyeColor {
            ctx.setFillColor(eyeColor)
        } else {
            ctx.setBlendMode(.clear)
        }
        for e in eyes { ctx.fillEllipse(in: e) }
        ctx.restoreGState()
    }

    static let menuBarSize: CGFloat = 18
    /// The status indicator's dot in the menu-bar image (points, y up), lower right.
    /// 6 pt, like the dot on Kiro's chat tabs (`.tab-bar-item-indicator`), right in the
    /// bottom-right corner so it covers as little of the icon as possible.
    static let indicatorRect = CGRect(x: menuBarSize - 6, y: 0, width: 6, height: 6)
    /// The clear gap between the dot and the icon around it.
    static let indicatorGap: CGFloat = 1

    /// Parts of `appIcon`, so the About window can turn the sweep and bounce the ghost on
    /// their own. Drawn in this order: base, sweep, glow, ghost.
    struct MeterParts: OptionSet, Sendable {
        let rawValue: Int
        /// Squircle, white rim, dark screen, rings and crosshair.
        static let base = MeterParts(rawValue: 1)
        /// The fading shade and the beam, at 45° toward the upper right.
        static let sweep = MeterParts(rawValue: 2)
        /// The green glow where the ghost is picked up.
        static let glow = MeterParts(rawValue: 4)
        /// The ghost's body; its eyes are `.eyes`, so the About window can move them.
        static let ghost = MeterParts(rawValue: 8)
        static let eyes = MeterParts(rawValue: 16)
        static let all: MeterParts = [.base, .sweep, .glow, .ghost, .eyes]
    }

    /// App icon artwork at `size` pixels, following the macOS icon grid (824/1024 content
    /// with a continuous corner): a violet squircle holding a round meter screen with rings,
    /// crosshair and a beam sweeping clockwise, and a big ghost (no arm) picked up in the
    /// middle. The meter's center is the image's center, so a part can be rotated about it.
    static func appIcon(size: Int, parts: MeterParts = .all) -> CGImage? {
        let s = CGFloat(size)
        guard
            let ctx = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)
        let tile = CGRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)
        let c = CGPoint(x: tile.midX, y: tile.midY)
        let rim = tile.width * 0.40
        let r = tile.width * 0.365
        let disc = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        let green = (r: 0.19, g: 0.82, b: 0.35)
        func greenColor(_ a: CGFloat) -> CGColor { CGColor(srgbRed: green.r, green: green.g, blue: green.b, alpha: a) }

        if parts.contains(.base) {
            let squircle = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225).cgPath
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: CGColor(gray: 0, alpha: 0.3))
            ctx.addPath(squircle)
            ctx.setFillColor(CGColor(srgbRed: 0.42, green: 0.2, blue: 0.86, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(squircle)
            ctx.clip()
            ctx.drawLinearGradient(
                CGGradient(colorsSpace: srgb, colors: [
                    CGColor(srgbRed: 0.6, green: 0.4, blue: 1.0, alpha: 1),
                    CGColor(srgbRed: 0.36, green: 0.16, blue: 0.78, alpha: 1),
                ] as CFArray, locations: [0, 1])!,
                start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
            ctx.restoreGState()

            // White rim and dark screen.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.008), blur: s * 0.02, color: CGColor(gray: 0, alpha: 0.3))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: c.x - rim, y: c.y - rim, width: 2 * rim, height: 2 * rim))
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addEllipse(in: disc)
            ctx.clip()
            ctx.drawRadialGradient(
                CGGradient(colorsSpace: srgb, colors: [
                    CGColor(srgbRed: 0.15, green: 0.10, blue: 0.31, alpha: 1),
                    CGColor(srgbRed: 0.06, green: 0.03, blue: 0.13, alpha: 1),
                ] as CFArray, locations: [0, 1])!,
                startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
            // Rings and crosshair.
            ctx.setStrokeColor(greenColor(0.38))
            ctx.setLineWidth(max(1, s * 0.004))
            for f in [1.0 / 3, 2.0 / 3] {
                ctx.strokeEllipse(in: disc.insetBy(dx: r * (1 - f), dy: r * (1 - f)))
            }
            ctx.move(to: CGPoint(x: c.x - r, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + r, y: c.y))
            ctx.move(to: CGPoint(x: c.x, y: c.y - r)); ctx.addLine(to: CGPoint(x: c.x, y: c.y + r))
            ctx.strokePath()
            ctx.restoreGState()
        }

        if parts.contains(.sweep) {
            ctx.saveGState()
            ctx.addEllipse(in: disc)
            ctx.clip()
            // The beam turns clockwise, so the fading wedges trail behind it on the
            // counter-clockwise side (larger angles in this y-up context), then the beam.
            let beam: CGFloat = .pi / 4  // 45°, toward the upper right
            // One conic gradient round the whole screen, like the old Find My icon: brightest
            // just behind the beam, fading slowly the whole way round to nothing just ahead
            // of it, so the beam is the edge where the two meet.
            // The shade trails 135° behind the beam, fading out gently, like the old Find My
            // icon.
            let trail: CGFloat = .pi * 3 / 4
            let steps = 54
            for i in 0..<steps {
                let a0 = beam + trail * CGFloat(i) / CGFloat(steps)
                let a1 = beam + trail * CGFloat(i + 1) / CGFloat(steps)
                ctx.move(to: c)
                ctx.addArc(center: c, radius: r, startAngle: a0, endAngle: a1, clockwise: false)
                ctx.closePath()
                ctx.setFillColor(greenColor(0.45 * pow(1 - CGFloat(i) / CGFloat(steps), 1.1)))
                ctx.fillPath()
            }
            ctx.setStrokeColor(greenColor(0.9))
            ctx.setLineWidth(max(1, s * 0.007))
            ctx.setLineCap(.round)
            ctx.move(to: c)
            ctx.addLine(to: CGPoint(x: c.x + r * cos(beam), y: c.y + r * sin(beam)))
            ctx.strokePath()
            ctx.restoreGState()
        }

        if parts.contains(.glow) {
            ctx.saveGState()
            ctx.addEllipse(in: disc)
            ctx.clip()
            ctx.drawRadialGradient(
                CGGradient(colorsSpace: srgb, colors: [greenColor(0.45), greenColor(0)] as CFArray, locations: [0, 1])!,
                startCenter: c, startRadius: 0, endCenter: c, endRadius: r * 0.75, options: [])
            ctx.restoreGState()
        }

        // The ghost, big: its body about 90% of the screen's radius wide.
        let ghostRect = iconGhostRect(size: s)
        if parts.contains(.ghost) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.006), blur: s * 0.02, color: CGColor(gray: 0, alpha: 0.35))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.saveGState()
            ctx.translateBy(x: ghostRect.minX, y: ghostRect.minY)
            ctx.scaleBy(x: ghostRect.width, y: ghostRect.height)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.addPath(Self.body)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        if parts.contains(.eyes) {
            ctx.saveGState()
            ctx.translateBy(x: ghostRect.minX, y: ghostRect.minY)
            ctx.scaleBy(x: ghostRect.width, y: ghostRect.height)
            ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.06, blue: 0.2, alpha: 1))
            for e in eyes { ctx.fillEllipse(in: e) }
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }

    /// The menu-bar icon: a meter ring with a thin crosshair and the ghost (no arm) inside.
    /// Without `dot`: a black template image that macOS tints for light and dark menu bars.
    /// With `dot`: a ring around the bottom-right corner is cleared and the colored dot drawn
    /// there. A colored image can't be a template, so the icon is drawn white on a dark menu
    /// bar and black on a light one, re-drawn on every draw. With `plainDot` (idle), the dot
    /// is in the icon's own color and the whole image stays a template that macOS tints.
    static func menuBarImage(dot: NSColor? = nil, plainDot: Bool = false, darkMenuBar: Bool = false) -> NSImage {
        let s = menuBarSize
        let dot = plainDot ? NSColor.black : dot
        let colored = dot != nil && !plainDot
        let img = NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            var body = NSColor.black.cgColor
            if colored {
                // The appearance it is drawn in right now (the menu bar's); `darkMenuBar` only
                // when drawn outside any appearance.
                let current = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua])
                let dark = current.map { $0 == .darkAqua } ?? darkMenuBar
                body = (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.85).cgColor
            }
            let c = CGPoint(x: 9, y: 9)
            let ring: CGFloat = 7.7
            ctx.setStrokeColor(body)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: c.x - ring, y: c.y - ring, width: 2 * ring, height: 2 * ring))
            // A thin full crosshair, ring to ring. Where it would touch the ghost, a clear
            // outline keeps the two apart (both are one color in a template image).
            ctx.setLineWidth(0.6)
            ctx.move(to: CGPoint(x: c.x - ring, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + ring, y: c.y))
            ctx.move(to: CGPoint(x: c.x, y: c.y - ring)); ctx.addLine(to: CGPoint(x: c.x, y: c.y + ring))
            ctx.strokePath()
            let L: CGFloat = 12
            let ghostRect = CGRect(x: c.x - L / 2, y: c.y - L * 0.455, width: L, height: L)
            ctx.saveGState()
            ctx.translateBy(x: ghostRect.minX, y: ghostRect.minY)
            ctx.scaleBy(x: L, y: L)
            ctx.addPath(Self.body)
            ctx.setBlendMode(.clear)
            ctx.setLineWidth(1.4 / L)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.restoreGState()
            draw(in: ctx, rect: ghostRect, body: body, eyeColor: nil, withArm: false)
            if let dot {
                ctx.saveGState()
                ctx.setBlendMode(.clear)
                ctx.fillEllipse(in: indicatorRect.insetBy(dx: -indicatorGap, dy: -indicatorGap))
                ctx.restoreGState()
                ctx.setFillColor(dot.cgColor)
                ctx.fillEllipse(in: indicatorRect)
            }
            return true
        }
        img.isTemplate = !colored
        // Draw again each time, so the icon follows the menu bar turning light or dark.
        if colored { img.cacheMode = .never }
        img.accessibilityDescription = "Kiro Meter"
        return img
    }

    /// Where the app icon's ghost sits in an icon `s` pixels square (y up), in the unit
    /// square its body path is drawn in.
    static func iconGhostRect(size s: CGFloat) -> CGRect {
        let tile = CGRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)
        let L = tile.width * 0.365 * 1.5
        return CGRect(x: tile.midX - L / 2, y: tile.midY - L * 0.455, width: L, height: L)
    }

    /// Writes an .iconset (all sizes iconutil wants) into `dir`. Used by scripts/bundle.sh.
    static func writeIconset(to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = base * scale
                guard let img = appIcon(size: px) else { continue }
                let rep = NSBitmapImageRep(cgImage: img)
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                try rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name))
            }
        }
    }
}

/// Where the pointer is, in the coordinates of the view hierarchy it is put in (y down,
/// like SwiftUI's .global space). An overlay panel updates it while it is up, so the
/// ghost markers on it look at the pointer.
@MainActor
@Observable
final class GhostPointer {
    var location: CGPoint?
}

/// The ghost (no arm) in a project's color, with dark eyes and a thin light outline, as
/// the project marker next to a name on the overlay tile and the shelf. With a
/// GhostPointer in the environment, its eyes look toward the pointer.
struct GhostMark: View {
    let color: Color
    /// Height of the ghost itself; the width follows its shape.
    let height: CGFloat
    @Environment(GhostPointer.self) private var pointer: GhostPointer?

    /// How far the eyes can move, as a share of the ghost's unit square, and the pointer
    /// distance (in ghost heights) at which they reach it.
    private static let lookReach: CGFloat = 0.035
    private static let lookDistance: CGFloat = 4

    /// The body's bounds in its unit square (y up): head top 0.86, scallop tips ~0.125.
    private static let bounds = CGRect(x: 0.2, y: 0.125, width: 0.6, height: 0.735)

    private var line: CGFloat { max(1, height / 20) }

    var body: some View {
        let b = Self.bounds
        let width = height * b.width / b.height
        // Room for the outline, which is centered on the body's edge.
        let pad = line / 2
        GeometryReader { geo in
            let look = lookOffset(center: CGPoint(x: geo.frame(in: .global).midX, y: geo.frame(in: .global).midY))
            Canvas { ctx, _ in
                // Unit square (y up) to this view (y down), cropped to the body, inset by `pad`.
                let t = CGAffineTransform(translationX: pad, y: pad + height)
                    .scaledBy(x: width / b.width, y: -height / b.height)
                    .translatedBy(x: -b.minX, y: -b.minY)
                let body = Path(Ghost.body).applying(t)
                ctx.fill(body, with: .color(color))
                ctx.stroke(body, with: .color(.white.opacity(0.6)), lineWidth: line)
                for e in Ghost.eyes {
                    ctx.fill(
                        Path(ellipseIn: e.offsetBy(dx: look.dx, dy: look.dy)).applying(t),
                        with: .color(Color(red: 0.1, green: 0.06, blue: 0.2)))
                }
            }
        }
        .frame(width: width + 2 * pad, height: height + 2 * pad)
        // In an HStack aligned on .firstTextBaseline, the ghost's scallop tips sit on the
        // text's baseline.
        .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - pad }
        .accessibilityHidden(true)
    }

    /// The eyes' shift in the unit square (y up): toward the pointer, further the further
    /// away it is, up to `lookReach`.
    private func lookOffset(center: CGPoint) -> CGVector {
        guard let p = pointer?.location else { return .zero }
        return Self.look(from: center, to: p, ghostHeight: height)
    }

    /// The eyes' shift in the ghost's unit square (y up) for a ghost `ghostHeight` points
    /// tall centered at `center`, looking at `pointer` (both in the same y-down space).
    static func look(from center: CGPoint, to pointer: CGPoint, ghostHeight: CGFloat) -> CGVector {
        let dx = pointer.x - center.x, dy = center.y - pointer.y  // y up
        let d = hypot(dx, dy)
        guard d > 0.5 else { return .zero }
        let k = min(d / (ghostHeight * lookDistance), 1) * lookReach
        return CGVector(dx: dx / d * k, dy: dy / d * k)
    }
}
