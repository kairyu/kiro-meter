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

    /// Kiro's process ids, cached for 2 s: asking NSRunningApplication on every look of the
    /// App Exposé watcher was a large part of its CPU use.
    static func kiroPids() -> [pid_t] {
        if let c = pidCache, Date().timeIntervalSince(c.at) < 2 { return c.pids }
        let pids = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).map(\.processIdentifier)
        pidCache = (pids, Date())
        return pids
    }
    nonisolated(unsafe) private static var pidCache: (pids: [pid_t], at: Date)?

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
    /// What the screen shows right now, as far as Kiro is concerned.
    enum ExposeMode: Equatable { case none, appExpose, missionControl }

    /// The on-screen frames of Kiro's normal windows and of other apps' normal windows,
    /// cheap (CGWindowList only). Input for `exposeMode`.
    struct ScreenSignature: Equatable {
        var kiro: [CGWindowID: CGRect] = [:]
        var others: [CGWindowID: CGRect] = [:]
    }

    static func screenSignature() -> ScreenSignature {
        let pids = Set(kiroPids())
        let me = ProcessInfo.processInfo.processIdentifier
        let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        var sig = ScreenSignature()
        for w in info where (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                let r = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }
            guard let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            if pids.contains(pid) {
                sig.kiro[id] = r
            } else if (w[kCGWindowOwnerName as String] as? String) != "WindowManager", r.width >= 50, r.height >= 50 {
                sig.others[id] = r
            }
        }
        return sig
    }

    /// App Exposé or Mission Control, told from the window list (verified on macOS 27):
    /// in both, CGWindowList reports Kiro's windows scaled down while Accessibility still
    /// reports their real size. The other apps' windows tell the two apart (sampled frame
    /// by frame): App Exposé shrinks them away and drops them from the list after ~0.35 s;
    /// Mission Control spreads them out and keeps them. Where they shrink to is no help (with
    /// many windows, App Exposé uses many spots). So: none of them moved compared with
    /// `othersBefore` (their frames before Exposé), or none left, means App Exposé.
    /// Costs one Accessibility read per Kiro window.
    static func exposeMode(_ sig: ScreenSignature, othersBefore: [CGWindowID: CGRect]? = nil) -> ExposeMode {
        guard kiroScaled(sig.kiro) else { return .none }
        return classify(sig, othersBefore: othersBefore)
    }

    /// Whether CGWindowList shows Kiro's windows smaller than Accessibility says they are
    /// (App Exposé or Mission Control). The Accessibility read is the costly part.
    static func kiroScaled(_ kiro: [CGWindowID: CGRect]) -> Bool {
        guard !kiro.isEmpty else { return false }
        var real: [CGWindowID: CGSize] = [:]
        for pid in kiroPids() {
            for w in axWindows(pid: pid) where !w.minimized { if let id = w.id { real[id] = w.frame.size } }
        }
        return kiro.contains { id, cg in
            guard let ax = real[id], ax.width > 0 else { return false }
            return cg.width < ax.width - 4
        }
    }

    /// With Kiro's windows scaled: App Exposé or Mission Control, from the other apps'
    /// windows alone (cheap).
    static func classify(_ sig: ScreenSignature, othersBefore: [CGWindowID: CGRect]?) -> ExposeMode {
        // No baseline (asked once, not watched): any other window on screen means Mission
        // Control, which is right once App Exposé has settled and dropped them.
        guard let before = othersBefore else { return sig.others.isEmpty ? .appExpose : .missionControl }
        func near(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.width - b.width) <= 4 && abs(a.minX - b.minX) <= 4 && abs(a.minY - b.minY) <= 4
        }
        let moved = sig.others.filter { id, r in before[id].map { !near(r, $0) } ?? true }.map(\.value)
        return moved.isEmpty ? .appExpose : .missionControl
    }

    /// The real (unscaled) frames of Kiro's windows, top-left-origin, from Accessibility.
    static func realFrames() -> [CGWindowID: CGRect] {
        var out: [CGWindowID: CGRect] = [:]
        for pid in kiroPids() {
            for w in axWindows(pid: pid) where !w.minimized { if let id = w.id { out[id] = w.frame } }
        }
        return out
    }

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
