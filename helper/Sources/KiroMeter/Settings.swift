import Foundation
import KiroMeterCore

/// User settings in UserDefaults (domain me.kairyu.kiro-meter), e.g.
/// `defaults write me.kairyu.kiro-meter holdMs -int 400`.
enum Settings {
    static let combos: [Modifiers] = [
        [.control, .option],
        [.control, .command],
        [.option, .command],
        [.control, .option, .command],
    ]
    static let holdChoices = [300, 500, 800]
    /// Keys that can start App Exposé while the overlays are up. One that is part of the combo
    /// cannot be picked.
    static let exposeChoices: [(key: Modifiers, name: String)] = [
        (.command, "Command"), (.shift, "Shift"), (.option, "Option"), (.control, "Control"),
    ]

    /// The extra key for App Exposé, nil when turned off. Default (or when the saved key
    /// has become part of the combo): ⌘, or ⇧ when the combo has ⌘.
    /// `defaults write me.kairyu.kiro-meter exposeKey -int 0` turns it off.
    static var exposeKey: Modifiers? {
        get {
            guard let raw = UserDefaults.standard.object(forKey: "exposeKey") as? Int else {
                return HoldDetector.extraKey(for: combo)
            }
            if raw == 0 { return nil }
            let m = Modifiers(rawValue: raw)
            return m.isDisjoint(with: combo) ? m : HoldDetector.extraKey(for: combo)
        }
        set { UserDefaults.standard.set(newValue?.rawValue ?? 0, forKey: "exposeKey") }
    }

    /// The key combo that shows the overlays; empty ("None") turns holding keys off, so
    /// the overlays only show in App Exposé (`autoExpose`) and from the menu.
    static var combo: Modifiers {
        get {
            let raw = UserDefaults.standard.integer(forKey: "modifiers")
            if raw == noCombo { return [] }
            let m = Modifiers(rawValue: raw)
            return m.isEmpty ? [.control, .option] : m
        }
        set { UserDefaults.standard.set(newValue.isEmpty ? noCombo : newValue.rawValue, forKey: "modifiers") }
    }
    private static let noCombo = -1
    /// Show the overlays by themselves while Kiro is in App Exposé, however it was opened.
    /// Default on. Off also stops the watching (a window-list read 4 times a second).
    static var autoExpose: Bool {
        get { UserDefaults.standard.object(forKey: "autoExpose") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoExpose") }
    }

    // The overlay's look lives in Style (Style.swift), adjustable in the Style Tuner window.

    /// The status indicator on the menu-bar icon. Default on.
    static var showStatusIndicator: Bool {
        get { UserDefaults.standard.object(forKey: "showStatusIndicator") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showStatusIndicator") }
    }

    /// The shelf of minimized Kiro windows while the overlays are up. Default on.
    static var showShelf: Bool {
        get { UserDefaults.standard.object(forKey: "showShelf") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showShelf") }
    }

    static var holdMs: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: "holdMs")
            return v > 0 ? v : 500
        }
        set { UserDefaults.standard.set(newValue, forKey: "holdMs") }
    }
}
