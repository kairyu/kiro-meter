import Foundation

/// sRGB color in 0...1, used to keep the project name readable on the dark label card.
public struct RGB: Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init?(hex: String?) {
        guard var s = hex?.trimmingCharacters(in: .whitespaces), s.hasPrefix("#") else { return nil }
        s.removeFirst()
        guard s.count >= 6, let v = UInt32(s.prefix(6), radix: 16) else { return nil }
        self.init(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }

    /// WCAG relative luminance.
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    public func mixed(withWhite t: Double) -> RGB {
        RGB(r: r + (1 - r) * t, g: g + (1 - g) * t, b: b + (1 - b) * t)
    }

    /// Lightens the color until it has at least `minLuminance` (0.35 gives about 8:1 contrast
    /// on a near-black card), keeping its hue. Title-bar colors from dark themes are often too dark.
    public func readableOnDark(minLuminance: Double = 0.35) -> RGB {
        if luminance >= minLuminance { return self }
        var lo = 0.0
        var hi = 1.0
        for _ in 0..<20 {
            let mid = (lo + hi) / 2
            if mixed(withWhite: mid).luminance >= minLuminance { hi = mid } else { lo = mid }
        }
        return mixed(withWhite: hi)
    }
}
