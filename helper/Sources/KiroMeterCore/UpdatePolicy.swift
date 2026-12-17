import Foundation

/// Which builds update themselves, and how versions compare. Pure, so it is testable
/// without Sparkle. Ported from kairyu/anyway-connect's Updater.swift.
public enum UpdatePolicy {
    public enum Decision: Equatable, Sendable {
        case enabled
        /// The reason, for logs.
        case disabled(String)
    }

    /// Plain dotted integers (`0.2.0`), not all zeros. `0.1.0-dev` (local builds) and
    /// `0.2.0-rc.1` are not releases.
    public static func isReleaseVersion(_ v: String) -> Bool {
        let parts = v.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return false }
        for p in parts {
            guard !p.isEmpty, p.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        }
        return parts.contains { $0.contains { $0 != "0" } }
    }

    /// A base64 Ed25519 public key: exactly 32 bytes once decoded. The placeholder in
    /// helper/config/sparkle-public-ed-key.txt is not base64, so it fails here.
    public static func isRealPublicKey(_ k: String?) -> Bool {
        guard let k, let d = Data(base64Encoded: k) else { return false }
        return d.count == 32
    }

    public static func decide(_ info: [String: Any]) -> Decision {
        let version = info["CFBundleVersion"] as? String ?? ""
        guard isReleaseVersion(version) else {
            return .disabled("This build (\(version.isEmpty ? "no version" : version)) is not a final release, so it does not check for updates.")
        }
        guard isRealPublicKey(info["SUPublicEDKey"] as? String) else {
            return .disabled("This build has no update signing key, so it cannot verify updates.")
        }
        guard let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:)),
            feed.scheme == "https", feed.host != nil
        else {
            return .disabled("This build has no update feed.")
        }
        return .enabled
    }

    /// Numeric comparison of the leading dotted part (`0.10.0` > `0.9.2`). A suffix such
    /// as `-dev` is ignored. Missing components count as 0. nil when either is not a
    /// version at all.
    public static func compare(_ a: String, _ b: String) -> ComparisonResult? {
        func nums(_ s: String) -> [Int]? {
            let head = s.split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
            let parts = head.split(separator: ".", omittingEmptySubsequences: false)
            guard !parts.isEmpty else { return nil }
            var out: [Int] = []
            for p in parts {
                guard let n = Int(p), n >= 0 else { return nil }
                out.append(n)
            }
            return out
        }
        guard let x = nums(a), let y = nums(b) else { return nil }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0
            let r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
}

/// What to do about the Kiro extension that ships inside the app.
public enum ExtensionPlan: Equatable, Sendable {
    /// Nothing installed yet: offer "Install Kiro Extension" in the menu.
    case offerInstall
    /// An older version is installed and this is a release build: update it quietly.
    /// The windows then show "reload needed" until each one reloads.
    case autoUpdate
    /// Installed and current (or this build cannot tell): nothing to do.
    case upToDate

    /// `bundled` is the VSIX version inside the app, `installed` the newest installed
    /// kairyu.kiro-meter version, nil when none is installed.
    public static func decide(bundled: String?, installed: String?) -> ExtensionPlan {
        guard let bundled else { return .upToDate }  // no VSIX in this build
        guard let installed else { return .offerInstall }
        guard UpdatePolicy.isReleaseVersion(bundled),
            UpdatePolicy.compare(bundled, installed) == .orderedDescending
        else { return .upToDate }
        return .autoUpdate
    }
}
