import Foundation
import Observation

/// Reads and switches Kiro's color theme (`workbench.colorTheme` in Kiro's user settings.json).
/// Kiro watches that file and repaints every window right away. This is the only place the
/// helper touches Kiro's own files. The file is JSON with comments, so only the one line is
/// rewritten and everything else is left byte for byte.
@MainActor
@Observable
final class KiroTheme {
    static let shared = KiroTheme()

    static let light = "Kiro Light"
    static let dark = "Kiro Dark"

    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Kiro/User/settings.json")
    private static let pattern = #/"workbench\.colorTheme"\s*:\s*"([^"]*)"/#

    /// The theme in settings.json, or nil when the file or key is missing (Kiro's default).
    private(set) var current: String?
    private(set) var error: String?

    /// Guess from the theme name in settings.json, used until a window reports its own theme.
    var isDark: Bool? {
        guard let name = current?.lowercased() else { return nil }
        if name.contains("light") { return false }
        if name.contains("dark") { return true }
        return nil
    }

    private init() { reload() }

    func reload() {
        guard let text = try? String(contentsOf: Self.url, encoding: .utf8) else {
            current = nil
            return
        }
        current = text.firstMatch(of: Self.pattern).map { String($0.1) }
    }

    func set(_ theme: String) {
        do {
            var text = (try? String(contentsOf: Self.url, encoding: .utf8)) ?? "{\n}\n"
            let line = "\"workbench.colorTheme\": \"\(theme)\""
            if let match = text.firstMatch(of: Self.pattern) {
                text.replaceSubrange(match.range, with: line)
            } else if let close = text.lastIndex(of: "}") {
                // Add the key as the last entry. A comma is needed unless the object is empty.
                let before = text[..<close].trimmingCharacters(in: .whitespacesAndNewlines)
                let comma = before.hasSuffix("{") || before.hasSuffix(",") ? "" : ","
                text = before + comma + "\n  " + line + "\n" + text[close...]
            } else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try text.write(to: Self.url, atomically: true, encoding: .utf8)
            error = nil
        } catch {
            self.error = "Could not update Kiro settings: \(error.localizedDescription)"
        }
        reload()
    }
}
