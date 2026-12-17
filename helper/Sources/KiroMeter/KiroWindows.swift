import AppKit
import ApplicationServices
import KiroMeterCore

/// One on-screen Kiro window: frame and z-order from CGWindowList (no permission needed),
/// title from the Accessibility API.
struct KiroWindow {
    var windowNumber: CGWindowID
    /// Top-left-origin global coordinates.
    var frame: CGRect
    var title: String
    var isMain: Bool
}

/// The window number behind an Accessibility window element. Private but long-stable API
/// (used by window managers such as Rectangle). If it ever fails, frames are matched instead.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

private struct AXWindow {
    var id: CGWindowID?
    var frame: CGRect
    var title: String
    var isMain: Bool
    var minimized: Bool
    var element: AXUIElement
}

/// A minimized Kiro window. CGWindowList reports it off screen, so it has no overlay;
/// the overlays show it on the shelf instead (Shelf.swift).
struct MinimizedKiroWindow {
    var windowNumber: CGWindowID?
    var title: String
    /// Where the window was before it was minimized (top-left-origin). macOS keeps
    /// reporting it (checked on macOS 27), so the shelf can go on that screen.
    var frame: CGRect
    fileprivate var element: AXUIElement

    /// Un-minimizes the window and brings it (and Kiro) to the front. Off the main thread:
    /// while App Exposé is up the call can take a couple of seconds to return, and the
    /// overlays must keep drawing meanwhile.
    func restore() {
        nonisolated(unsafe) let element = element
        let title = title
        DispatchQueue.global(qos: .userInitiated).async {
            let start = Date()
            let r = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
            var pid: pid_t = 0
            if AXUIElementGetPid(element, &pid) == .success {
                AXUIElementSetAttributeValue(
                    AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
            DebugLog.write(String(
                format: "restore \"%@\": AXMinimized=false -> %d in %.2f s", title, r.rawValue,
                Date().timeIntervalSince(start)))
        }
    }
}

enum KiroWindows {
    static let bundleId = "dev.kiro.desktop"

    static func kiroPids() -> [pid_t] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).map(\.processIdentifier)
    }

    /// The topmost normal window (layer 0) of any app at `point` (top-left-origin), skipping
    /// Kiro Meter's own panels, which are click-through. So a click on another app's window
    /// that covers part of a Kiro window is not taken for a click on Kiro.
    static func topmostWindow(at point: CGPoint) -> CGWindowID? {
        let me = ProcessInfo.processInfo.processIdentifier
        let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        for w in info {  // front to back
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                (w[kCGWindowOwnerPID as String] as? pid_t) != me,
                let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                let id = w[kCGWindowNumber as String] as? CGWindowID
            else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            if r.contains(point) { return id }
        }
        return nil
    }

    /// Front-to-back list of visible Kiro windows on the current Space.
    static func list() -> [KiroWindow] {
        let pids = Set(kiroPids())
        guard !pids.isEmpty else { return [] }
        let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []

        var axByPid: [pid_t: [AXWindow]] = [:]
        var result: [KiroWindow] = []
        for w in info {
            guard let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pids.contains(pid),
                (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                let num = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict),
                bounds.width > 200, bounds.height > 150
            else { continue }
            if axByPid[pid] == nil { axByPid[pid] = axWindows(pid: pid) }
            // By window number first. Matching by frame alone gave two Kiro windows stacked on
            // the same spot the same title, so a covered window showed the front one's name.
            // Each AX window is used once.
            var ax = axByPid[pid]!
            let i = ax.firstIndex { $0.id == num }
                ?? ax.firstIndex { $0.id == nil && Geometry.approxEqual($0.frame, bounds) }
            let match = i.map { ax.remove(at: $0) }
            axByPid[pid] = ax
            result.append(KiroWindow(windowNumber: num, frame: bounds, title: match?.title ?? "", isMain: match?.isMain ?? false))
        }
        return result
    }

    /// Current frames of the given windows (top-left-origin), from CGWindowList only. No
    /// Accessibility calls, so it is cheap enough to poll while the overlay is up. A window
    /// that is gone (closed, minimized, moved to another Space) is missing from the result.
    static func frames(of ids: Set<CGWindowID>) -> [CGWindowID: CGRect] {
        guard !ids.isEmpty else { return [:] }
        let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        var out: [CGWindowID: CGRect] = [:]
        for w in info {
            guard let num = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value, ids.contains(num),
                let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }
            out[num] = bounds
        }
        return out
    }

    private static func axWindows(pid: pid_t) -> [AXWindow] {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
            let windows = value as? [AXUIElement]
        else { return [] }
        return windows.compactMap { w in
            guard let pos = point(w, kAXPositionAttribute), let size = size(w, kAXSizeAttribute) else { return nil }
            var id: CGWindowID = 0
            let known = _AXUIElementGetWindow(w, &id) == .success && id != 0
            return AXWindow(
                id: known ? id : nil, frame: CGRect(origin: pos, size: size),
                title: string(w, kAXTitleAttribute) ?? "", isMain: bool(w, kAXMainAttribute) ?? false,
                minimized: bool(w, kAXMinimizedAttribute) ?? false, element: w)
        }
    }

    /// Minimized Kiro windows, from the Accessibility API (the only source that lists them
    /// with their titles). Standard windows only, so dialogs and panels don't show up.
    static func minimized() -> [MinimizedKiroWindow] {
        kiroPids().flatMap { pid in
            axWindows(pid: pid)
                .filter { $0.minimized && string($0.element, kAXSubroleAttribute) == kAXStandardWindowSubrole as String }
                .map { MinimizedKiroWindow(windowNumber: $0.id, title: $0.title, frame: $0.frame, element: $0.element) }
        }
    }

    private static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func string(_ e: AXUIElement, _ name: String) -> String? { attr(e, name) as? String }
    private static func bool(_ e: AXUIElement, _ name: String) -> Bool? { (attr(e, name) as? NSNumber)?.boolValue }

    private static func point(_ e: AXUIElement, _ name: String) -> CGPoint? {
        guard let v = attr(e, name), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }

    private static func size(_ e: AXUIElement, _ name: String) -> CGSize? {
        guard let v = attr(e, name), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }
}
