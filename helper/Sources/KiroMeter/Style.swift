import AppKit
import Observation
import SwiftUI
import KiroMeterCore

/// All overlay look settings in one observable place, so the Style Tuner window can change
/// them live. Each value is saved to UserDefaults (domain me.kairyu.kiro-meter) under its own key.
@MainActor
@Observable
final class Style {
    static let shared = Style()

    enum TileGlass: String, CaseIterable, Identifiable {
        case regular, clear, none
        var id: String { rawValue }
    }

    /// The status pill: `light` is a frosted Control Center button with a colored glyph,
    /// `solid` is a pill filled with the status color.
    enum StatusLook: String, CaseIterable, Identifiable {
        case light, solid
        var id: String { rawValue }
    }

    /// `auto` follows macOS (raw value kept for saved settings), `kiro` follows the Kiro
    /// window's color theme and falls back to macOS when it is unknown.
    enum Appearance: String, CaseIterable, Identifiable {
        case auto, kiro, light, dark
        var id: String { rawValue }
        var label: String { self == .auto ? "macOS" : rawValue }
        func nsAppearance(kiroDark: Bool?) -> NSAppearance? {
            switch self {
            case .auto: nil
            case .kiro: kiroDark.map { NSAppearance(named: $0 ? .darkAqua : .aqua)! }
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    struct Defaults {
        static let windowCornerRadius = 17.0
        static let blurRadius = 4.0
        static let dimAlpha = 0.08
        static let washAlpha = 0.0
        static let hideMaterialTint = false
        static let tileGlass = TileGlass.none
        static let tileWhite = 0.22
        static let tileBlack = 0.0
        static let tileRadius = 32.0
        static let rimStrength = 1.5
        static let rimWidth = 1.2
        static let rimGlow = 1.0
        static let shadowOpacity = 0.2
        static let shadowRadius = 18.0
        static let appearance = Appearance.kiro
        static let statusLook = StatusLook.light
        static let statusWhite = 0.35
    }

    // Backdrop (the Kiro window behind)
    var windowCornerRadius = Style.double("cornerRadius", Defaults.windowCornerRadius) { didSet { save("cornerRadius", windowCornerRadius) } }
    var blurRadius = Style.double("blurRadius", Defaults.blurRadius) { didSet { save("blurRadius", blurRadius) } }
    var dimAlpha = Style.double("dimAlpha", Defaults.dimAlpha) { didSet { save("dimAlpha", dimAlpha) } }
    var washAlpha = Style.double("washAlpha", Defaults.washAlpha) { didSet { save("washAlpha", washAlpha) } }
    var hideMaterialTint = Style.bool("hideMaterialTint", Defaults.hideMaterialTint) { didSet { save("hideMaterialTint", hideMaterialTint) } }

    // Tile
    var tileGlass = TileGlass(rawValue: UserDefaults.standard.string(forKey: "tileGlass") ?? "") ?? Defaults.tileGlass { didSet { save("tileGlass", tileGlass.rawValue) } }
    var tileWhite = Style.double("tileWhite", Defaults.tileWhite) { didSet { save("tileWhite", tileWhite) } }
    var tileBlack = Style.double("tileBlack", Defaults.tileBlack) { didSet { save("tileBlack", tileBlack) } }
    var tileRadius = Style.double("tileRadius", Defaults.tileRadius) { didSet { save("tileRadius", tileRadius) } }
    var rimStrength = Style.double("rimStrength", Defaults.rimStrength) { didSet { save("rimStrength", rimStrength) } }
    var rimWidth = Style.double("rimWidth", Defaults.rimWidth) { didSet { save("rimWidth", rimWidth) } }
    var rimGlow = Style.double("rimGlow", Defaults.rimGlow) { didSet { save("rimGlow", rimGlow) } }
    var shadowOpacity = Style.double("shadowOpacity", Defaults.shadowOpacity) { didSet { save("shadowOpacity", shadowOpacity) } }
    var shadowRadius = Style.double("shadowRadius", Defaults.shadowRadius) { didSet { save("shadowRadius", shadowRadius) } }
    var statusLook = StatusLook(rawValue: UserDefaults.standard.string(forKey: "statusLook") ?? "") ?? Defaults.statusLook { didSet { save("statusLook", statusLook.rawValue) } }
    var statusWhite = Style.double("statusWhite", Defaults.statusWhite) { didSet { save("statusWhite", statusWhite) } }
    var appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? Defaults.appearance { didSet { save("appearance", appearance.rawValue) } }

    /// Testing only, not saved: show this status on every window, and on the menu-bar
    /// status indicator, instead of the real one.
    var statusOverride: KiroMeterStatus? {
        didSet { NotificationCenter.default.post(name: Style.statusOverrideChanged, object: nil) }
    }
    static let statusOverrideChanged = Notification.Name("me.kairyu.kiro-meter.statusOverrideChanged")

    func reset() {
        windowCornerRadius = Defaults.windowCornerRadius
        blurRadius = Defaults.blurRadius
        dimAlpha = Defaults.dimAlpha
        washAlpha = Defaults.washAlpha
        hideMaterialTint = Defaults.hideMaterialTint
        tileGlass = Defaults.tileGlass
        tileWhite = Defaults.tileWhite
        tileBlack = Defaults.tileBlack
        tileRadius = Defaults.tileRadius
        rimStrength = Defaults.rimStrength
        rimWidth = Defaults.rimWidth
        rimGlow = Defaults.rimGlow
        shadowOpacity = Defaults.shadowOpacity
        shadowRadius = Defaults.shadowRadius
        appearance = Defaults.appearance
        statusLook = Defaults.statusLook
        statusWhite = Defaults.statusWhite
    }

    /// Current values as JSON, keyed by the UserDefaults keys, so they can be pasted back
    /// into chat or into `Style.Defaults` one to one.
    var summary: String {
        // Decimal, not Double: JSONSerialization prints 0.08 as 0.080000000000000002.
        func r(_ v: Double) -> NSDecimalNumber {
            NSDecimalNumber(decimal: Decimal(string: String(format: "%.3f", v)) ?? Decimal(v))
        }
        let values: [String: Any] = [
            "cornerRadius": r(windowCornerRadius), "blurRadius": r(blurRadius), "dimAlpha": r(dimAlpha),
            "washAlpha": r(washAlpha), "hideMaterialTint": hideMaterialTint,
            "tileGlass": tileGlass.rawValue, "tileWhite": r(tileWhite), "tileBlack": r(tileBlack),
            "tileRadius": r(tileRadius), "appearance": appearance.rawValue,
            "rimStrength": r(rimStrength), "rimWidth": r(rimWidth), "rimGlow": r(rimGlow),
            "shadowOpacity": r(shadowOpacity), "shadowRadius": r(shadowRadius),
            "statusLook": statusLook.rawValue, "statusWhite": r(statusWhite),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private init() {}

    private static func double(_ key: String, _ fallback: Double) -> Double {
        (UserDefaults.standard.object(forKey: key) as? Double) ?? fallback
    }

    private static func bool(_ key: String, _ fallback: Bool) -> Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool) ?? fallback
    }

    /// Off for the README demo renderer, which uses the defaults without touching the
    /// user's saved settings.
    var persists = true

    private func save(_ key: String, _ value: Any) {
        guard persists else { return }
        UserDefaults.standard.set(value, forKey: key)
    }
}
