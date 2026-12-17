import Foundation

/// Opt-in diagnostics (NSLog from Kiro Meter does not reach `log show`): with
/// `defaults write me.kairyu.kiro-meter debugLog -bool true`, lines are appended to
/// ~/Library/Application Support/me.kairyu.kiro-meter/debug.log. Window titles only, never
/// window contents. Off by default.
enum DebugLog {
    static func write(_ line: String) {
        guard UserDefaults.standard.bool(forKey: "debugLog") else { return }
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/me.kairyu.kiro-meter", isDirectory: true)
        let url = dir.appendingPathComponent("debug.log")
        let text = "\(ISO8601DateFormatter().string(from: Date())) \(line)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(text.utf8))
            try? h.close()
        } else {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: url)
        }
    }
}
