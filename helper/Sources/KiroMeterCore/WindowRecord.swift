// The ONLY place that parses the per-window JSON written by the extension.
// Every field except the name is optional so format drift does not break the helper.

import Foundation

public enum KiroMeterStatus: String, Sendable, CaseIterable {
    case idle
    case running
    case waiting
    case workflowRunning = "workflow-running"
    case workflowNeedsYou = "workflow-needs-you"
    case workflowFailed = "workflow-failed"
    case workflowDone = "workflow-done"
    /// A chat finished while its window was in the background; clears when it is focused.
    case doneUnchecked = "done-unchecked"
    /// Helper-side only: the window had a record moments ago and is reloading its extension.
    case starting
    case unknown
}

public struct WindowRecord: Sendable, Equatable {
    public var instanceId: String
    public var pid: Int32?
    public var appPid: Int32?
    public var workspaceName: String
    public var workspacePaths: [String]
    public var branch: String?
    public var color: String?
    public var focused: Bool
    public var status: KiroMeterStatus
    public var detail: String?
    /// true for a dark Kiro theme, false for light, nil when the extension did not say.
    public var darkTheme: Bool?
    /// The window runs an older extension build than the one installed (or one from before
    /// builds were stamped), so its status cannot be trusted until it is reloaded.
    public var needsReload: Bool
    /// The file's `v` is newer than this helper understands: the extension came from a
    /// newer release than the app. Only the name is trusted; the app needs an update.
    public var needsAppUpdate: Bool

    /// The newest window JSON format (`v`) this helper reads. Bump it, together with
    /// `WindowJson.v` in the extension, only for a change older helpers would misread
    /// (a renamed or retyped field, a changed meaning). Adding an optional field is not one.
    public static let protocolVersion = 1

    public init(
        instanceId: String, pid: Int32? = nil, appPid: Int32? = nil, workspaceName: String,
        workspacePaths: [String] = [], branch: String? = nil, color: String? = nil, focused: Bool = false,
        status: KiroMeterStatus = .unknown, detail: String? = nil, darkTheme: Bool? = nil,
        needsReload: Bool = false, needsAppUpdate: Bool = false
    ) {
        self.instanceId = instanceId
        self.pid = pid
        self.appPid = appPid
        self.workspaceName = workspaceName
        self.workspacePaths = workspacePaths
        self.branch = branch
        self.color = color
        self.focused = focused
        self.status = status
        self.detail = detail
        self.darkTheme = darkTheme
        self.needsReload = needsReload
        self.needsAppUpdate = needsAppUpdate
    }

    /// "kiro-meter (Workspace)" -> "kiro-meter"
    public var displayName: String {
        let suffix = " (Workspace)"
        return workspaceName.hasSuffix(suffix) ? String(workspaceName.dropLast(suffix.count)) : workspaceName
    }

    public static func parse(_ data: Data, fallbackId: String) -> WindowRecord? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let name = obj["workspaceName"] as? String, !name.isEmpty else { return nil }
        func int32(_ key: String) -> Int32? { (obj[key] as? NSNumber).map { $0.int32Value } }
        // A missing `v` reads as 1: the format had no other version before it was checked.
        if let v = (obj["v"] as? NSNumber)?.intValue, v > protocolVersion {
            return WindowRecord(
                instanceId: (obj["instanceId"] as? String) ?? fallbackId,
                pid: int32("pid"),
                workspaceName: name,
                needsAppUpdate: true)
        }
        return WindowRecord(
            instanceId: (obj["instanceId"] as? String) ?? fallbackId,
            pid: int32("pid"),
            appPid: int32("appPid"),
            workspaceName: name,
            workspacePaths: (obj["workspacePaths"] as? [String]) ?? [],
            branch: obj["branch"] as? String,
            color: obj["color"] as? String,
            focused: (obj["focused"] as? Bool) ?? false,
            status: (obj["status"] as? String).flatMap(KiroMeterStatus.init(rawValue:)) ?? .unknown,
            detail: obj["detail"] as? String,
            darkTheme: (obj["themeKind"] as? String).flatMap { $0 == "dark" ? true : $0 == "light" ? false : nil },
            needsReload: obj["build"] == nil || (obj["stale"] as? Bool) == true
        )
    }
}

public enum WindowRecordStore {
    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/me.kairyu.kiro-meter/windows", isDirectory: true)
    }

    public static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Reads all records, skipping files whose extension host is gone.
    public static func load(
        from dir: URL = defaultDirectory,
        isAlive: (Int32) -> Bool = WindowRecordStore.isAlive
    ) -> [WindowRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> WindowRecord? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                guard let rec = WindowRecord.parse(data, fallbackId: url.deletingPathExtension().lastPathComponent)
                else { return nil }
                if let pid = rec.pid, !isAlive(pid) { return nil }
                return rec
            }
    }
}
