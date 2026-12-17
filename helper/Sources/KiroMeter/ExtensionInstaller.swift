import AppKit
import KiroMeterCore

/// Installs and updates the Kiro Meter extension that ships inside the app
/// (Contents/Resources/kiro-meter.vsix), so the extension follows app updates. Uses
/// Kiro's own CLI (`code --install-extension`), the same as installing a VSIX by hand.
/// Open windows keep the old extension until they reload; they show "reload needed".
@MainActor
final class ExtensionInstaller {
    enum State: Equatable {
        case idle
        case installing
        case failed(String)
    }

    private(set) var state = State.idle

    static let extensionId = "kairyu.kiro-meter"

    var bundledVSIX: URL? {
        Bundle.main.url(forResource: "kiro-meter", withExtension: "vsix")
    }

    /// From Info.plist, written by bundle.sh; "-dev" marks a local build.
    var bundledVersion: String? {
        bundledVSIX == nil ? nil : Bundle.main.infoDictionary?["KiroMeterExtensionVersion"] as? String
    }

    /// The installed version, nil when none. Kiro's own list (`extensions.json`) is the
    /// truth: an uninstalled or replaced version keeps its folder for a while, only marked
    /// in `.obsolete`, so folder names alone report extensions that are gone. Folders
    /// (minus obsolete ones) are the fallback when the list can't be read.
    var installedVersion: String? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kiro/extensions")
        let newest: ([String]) -> String? = { versions in
            versions.max { (UpdatePolicy.compare($0, $1) ?? .orderedSame) == .orderedAscending }
        }
        if let data = try? Data(contentsOf: dir.appendingPathComponent("extensions.json")),
            let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        {
            return newest(list.compactMap { e in
                let id = (e["identifier"] as? [String: Any])?["id"] as? String
                return id?.lowercased() == Self.extensionId ? e["version"] as? String : nil
            })
        }
        let obsolete = (try? Data(contentsOf: dir.appendingPathComponent(".obsolete")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let prefix = Self.extensionId + "-"
        return newest(names.filter { $0.hasPrefix(prefix) && obsolete[$0] == nil }.map { String($0.dropFirst(prefix.count)) })
    }

    var plan: ExtensionPlan {
        ExtensionPlan.decide(bundled: bundledVersion, installed: installedVersion)
    }

    private var kiroCLI: URL? {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.kiro.desktop") else {
            return nil
        }
        let cli = app.appendingPathComponent("Contents/Resources/app/bin/code")
        return FileManager.default.isExecutableFile(atPath: cli.path) ? cli : nil
    }

    func install(completion: (@MainActor (Bool) -> Void)? = nil) {
        guard state != .installing else { return }
        guard let vsix = bundledVSIX else {
            state = .failed("This build has no bundled extension.")
            completion?(false)
            return
        }
        guard let cli = kiroCLI else {
            state = .failed("Kiro.app was not found.")
            completion?(false)
            return
        }
        state = .installing
        Task.detached {
            let p = Process()
            p.executableURL = cli
            p.arguments = ["--install-extension", vsix.path, "--force"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            var ok = false
            var output = ""
            do {
                try p.run()
                p.waitUntilExit()
                output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                ok = p.terminationStatus == 0
            } catch {
                output = error.localizedDescription
            }
            let success = ok
            let message = output
            await MainActor.run {
                self.state = success ? .idle : .failed(message.trimmingCharacters(in: .whitespacesAndNewlines))
                if !success { NSLog("Kiro Meter: extension install failed: \(message)") }
                completion?(success)
            }
        }
    }
}
