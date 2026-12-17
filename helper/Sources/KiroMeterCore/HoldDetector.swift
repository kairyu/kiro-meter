import Foundation

/// Modifier keys Kiro Meter cares about, independent of AppKit so it is testable.
public struct Modifiers: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let control = Modifiers(rawValue: 1 << 0)
    public static let option = Modifiers(rawValue: 1 << 1)
    public static let command = Modifiers(rawValue: 1 << 2)
    public static let shift = Modifiers(rawValue: 1 << 3)

    public var label: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

/// State machine for "hold exactly these modifiers, with no other key, for N ms".
/// The caller owns the timer: `.arm` means start it, `.disarm` means cancel it and hide.
///
/// While armed, also holding `extra` gives `.extraOn`, and letting go of just `extra`
/// gives `.extraOff` (still armed). Kiro Meter uses it for App Exposé.
public struct HoldDetector: Sendable {
    public enum Action: Equatable, Sendable { case none, arm, disarm, extraOn, extraOff }

    public var combo: Modifiers
    public var extra: Modifiers
    public private(set) var armed = false
    public private(set) var extraHeld = false
    /// After another key is pressed during the hold, wait for a full release before re-arming.
    private var spoiled = false

    public init(combo: Modifiers, extra: Modifiers = []) {
        self.combo = combo
        self.extra = extra.subtracting(combo)
    }

    /// The extra key for a combo: ⌘, or ⇧ when the combo already uses ⌘.
    public static func extraKey(for combo: Modifiers) -> Modifiers {
        combo.contains(.command) ? .shift : .command
    }

    public mutating func flagsChanged(_ current: Modifiers) -> Action {
        if current.isEmpty { spoiled = false }
        if !spoiled && !extra.isEmpty && current == combo.union(extra) {
            if extraHeld { return .none }
            extraHeld = true
            if armed { return .extraOn }
            // All keys landed together, the extra one not last (say ⌘⌥ then ⌃): arm with the
            // extra key already held. The caller checks `extraHeld` when the hold time is up,
            // so a shortcut typed on these modifiers still spoils it first.
            armed = true
            return .arm
        }
        if current == combo && !spoiled {
            if extraHeld {
                extraHeld = false
                return .extraOff
            }
            if armed { return .none }
            armed = true
            return .arm
        }
        return disarm()
    }

    /// A non-modifier key while modifiers are held means the user is typing a shortcut, not
    /// calling the roll. Plain typing (no modifiers held) must not spoil anything: no
    /// flagsChanged event follows it to clear the flag, so the next hold was ignored.
    public mutating func keyDown(_ current: Modifiers) -> Action {
        if current.isEmpty { return .none }
        spoiled = true
        return disarm()
    }

    private mutating func disarm() -> Action {
        guard armed else { return .none }
        armed = false
        extraHeld = false
        return .disarm
    }
}
