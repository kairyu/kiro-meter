import AppKit
import KiroMeterCore

#if canImport(Sparkle)
    import Sparkle
#endif

// In-app updates, ported from kairyu/anyway-connect. Sparkle 2 checks the appcast that
// the approval-gated publish job attaches to each final GitHub release. By default it asks
// before downloading or installing anything; the menu can turn the checks off, or let it
// download and install updates on its own. Only release builds signed with the real update
// key take part: local (-dev) and rc builds never create an updater, so they make no
// update requests at all. Builds made without the Sparkle tree (plain `swift build`)
// have no updater either.

@MainActor
final class AppUpdater: NSObject {
    private(set) var decision: UpdatePolicy.Decision
    /// Set while Sparkle is showing a scheduled update the user has not dealt with.
    private(set) var pendingUpdateVersion: String?
    private let currentVersion: String

    #if canImport(Sparkle)
        private var controller: SPUStandardUpdaterController?
    #endif

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        decision = UpdatePolicy.decide(info)
        currentVersion = info["CFBundleVersion"] as? String ?? ""
        super.init()
        #if canImport(Sparkle)
            guard decision == .enabled else { return }
            let c = SPUStandardUpdaterController(
                startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
            // Started here rather than by the controller: its own start path shows a
            // "contact the developer" alert on failure, which is no help to a user.
            do {
                try c.updater.start()
                controller = c
            } catch {
                NSLog("Kiro Meter: updater failed to start: \(error.localizedDescription)")
                decision = .disabled("Updates couldn't start: \(error.localizedDescription)")
            }
        #else
            if decision == .enabled { decision = .disabled("This build has no updater.") }
        #endif
    }

    var isActive: Bool {
        #if canImport(Sparkle)
            controller != nil
        #else
            false
        #endif
    }

    var canCheckForUpdates: Bool {
        #if canImport(Sparkle)
            controller?.updater.canCheckForUpdates ?? false
        #else
            false
        #endif
    }

    func checkForUpdates() {
        #if canImport(Sparkle)
            controller?.checkForUpdates(nil)
        #endif
    }

    /// Sparkle's own setting, saved in its user defaults (on by default, SUEnableAutomaticChecks).
    var checksAutomatically: Bool {
        get {
            #if canImport(Sparkle)
                controller?.updater.automaticallyChecksForUpdates ?? false
            #else
                false
            #endif
        }
        set {
            #if canImport(Sparkle)
                controller?.updater.automaticallyChecksForUpdates = newValue
            #endif
        }
    }

    /// Download and install found updates without asking (off by default). Sparkle installs
    /// them when the app quits; see `willInstallUpdateOnQuit` for a menu-bar app that rarely does.
    var installsAutomatically: Bool {
        get {
            #if canImport(Sparkle)
                controller?.updater.automaticallyDownloadsUpdates ?? false
            #else
                false
            #endif
        }
        set {
            #if canImport(Sparkle)
                controller?.updater.automaticallyDownloadsUpdates = newValue
            #endif
        }
    }

    /// The menu row: nil when this build does not update.
    func menuItem(target: AnyObject, action: Selector) -> NSMenuItem? {
        guard isActive else { return nil }
        let title = pendingUpdateVersion.map { "Update Available: \($0)…" } ?? "Check for Updates…"
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target
        item.isEnabled = pendingUpdateVersion != nil || canCheckForUpdates
        return item
    }
}

#if canImport(Sparkle)
    extension AppUpdater: SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
        /// Never offer a pre-release, and never anything not newer than this build. The
        /// release pipeline already keeps rcs out of the appcast; this is the second line.
        nonisolated func bestValidUpdate(in appcast: SUAppcast, for updater: SPUUpdater) -> SUAppcastItem? {
            let items = appcast.items
            if items.allSatisfy({ UpdatePolicy.isReleaseVersion($0.versionString) }) { return nil }
            let current = MainActor.assumeIsolated { currentVersion }
            let cmp = SUStandardVersionComparator.default
            let releases = items.filter { UpdatePolicy.isReleaseVersion($0.versionString) }
            guard
                let best = releases.max(by: {
                    cmp.compareVersion($0.versionString, toVersion: $1.versionString) == .orderedAscending
                })
            else { return SUAppcastItem.empty() }
            guard cmp.compareVersion(best.versionString, toVersion: current) == .orderedDescending
            else { return SUAppcastItem.empty() }
            return best
        }

        /// A downloaded automatic update normally waits for the app to quit, which a
        /// menu-bar app hardly ever does: install it (and relaunch) right away instead.
        nonisolated func updater(
            _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
            immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
        ) -> Bool {
            // Sparkle calls this on the main thread; run the block after it returns.
            nonisolated(unsafe) let install = immediateInstallHandler
            DispatchQueue.main.async { install() }
            return true
        }

        /// Required for an app without a Dock icon: otherwise Sparkle's scheduled alerts
        /// can open behind other windows.
        nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

        nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
            _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
        ) -> Bool { true }

        nonisolated func standardUserDriverWillHandleShowingUpdate(
            _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
        ) {
            let v = update.displayVersionString
            MainActor.assumeIsolated { pendingUpdateVersion = v }
        }

        nonisolated func standardUserDriverWillFinishUpdateSession() {
            MainActor.assumeIsolated { pendingUpdateVersion = nil }
        }
    }
#endif
