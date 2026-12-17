import CoreGraphics
import Foundation

public enum TitleMatcher {
    /// Kiro's Agent Focus window (title exactly "Agent Focus", verified Kiro 1.7.25). It
    /// has no workspace, so no extension publishes a record for it.
    public static func isAgentFocus(title: String) -> Bool {
        title.trimmingCharacters(in: .whitespaces) == "Agent Focus"
    }

    /// Kiro's default window.title joins parts with " — " (em dash), e.g.
    /// "product.md — kiro-meter — Untracked" or "README.md — anyway-connect (Workspace)".
    static let separators = [" — ", " - "]

    public static func segments(of title: String) -> [String] {
        var parts = [title]
        for sep in separators {
            parts = parts.flatMap { $0.components(separatedBy: sep) }
        }
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Best record for a window title. A title segment must equal the workspace name.
    /// When several records share the name, the focused one wins for the focused window,
    /// otherwise the first in a stable order.
    public static func match(title: String, records: [WindowRecord], windowIsMain: Bool = false) -> WindowRecord? {
        let segs = Set(segments(of: title))
        let hits = records
            .filter { segs.contains($0.workspaceName) || segs.contains($0.displayName) }
            .sorted { $0.instanceId < $1.instanceId }
        if hits.count > 1, windowIsMain, let f = hits.first(where: { $0.focused }) { return f }
        return hits.first
    }

    /// Fallback label for a window with no record: the last segment that is not Kiro's own suffix.
    public static func guessName(from title: String) -> String {
        let ignored: Set<String> = ["Kiro", "Untracked", "Read-only"]
        let segs = segments(of: title).filter { !ignored.contains($0) }
        return segs.count >= 2 ? segs[1] : (segs.first ?? title)
    }
}

public enum Geometry {
    /// Convert a rect in global "top-left origin" coordinates (AX / CGWindow) to Cocoa's
    /// bottom-left origin, given the height of the primary screen.
    public static func cocoaRect(fromTopLeft r: CGRect, primaryScreenHeight h: CGFloat) -> CGRect {
        CGRect(x: r.origin.x, y: h - r.origin.y - r.height, width: r.width, height: r.height)
    }

    public static func approxEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 2) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }
}
