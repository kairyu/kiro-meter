import Foundation

/// The status indicator (a colored dot) on the menu-bar icon: the most urgent status across all Kiro windows.
public enum StatusIndicator: Int, Sendable, Comparable {
    /// No Kiro window reports a status (none open, or none with the extension): no dot.
    case off
    /// Kiro is open and nothing is going on: a dot in the icon's own color.
    case idle
    case running
    /// A chat or workflow finished in a background window and has not been looked at.
    case done
    case failed
    /// Waiting for approval, or a workflow needs you: the one to act on, so it wins.
    case waiting

    public static func < (a: StatusIndicator, b: StatusIndicator) -> Bool { a.rawValue < b.rawValue }

    public init(_ status: KiroMeterStatus) {
        switch status {
        case .running, .workflowRunning: self = .running
        case .doneUnchecked, .workflowDone: self = .done
        case .workflowFailed: self = .failed
        case .waiting, .workflowNeedsYou: self = .waiting
        case .idle: self = .idle
        case .starting, .unknown: self = .off
        }
    }

    /// A window that needs a reload still runs a working (older) extension, so it counts.
    /// One whose extension is newer than this app does not: its status isn't read.
    public static func summarize(_ records: [WindowRecord]) -> StatusIndicator {
        records
            .filter { !$0.needsAppUpdate }
            .map { StatusIndicator($0.status) }
            .max() ?? .off
    }
}
