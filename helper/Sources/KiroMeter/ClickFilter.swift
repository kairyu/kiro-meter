import AppKit

/// While the overlays are up the combo keys are held, so clicking a window would be a
/// Control-click (a right click: a context menu). While on, this drops Control from left
/// clicks so a click just brings the window forward (and puts its overlay away). An active
/// event tap, which Accessibility already allows; it is on only from the moment the
/// overlays come up until they go away, and only when the combo has Control.
@MainActor
final class ClickFilter {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// Whether the filter should be running. Read by the tap callback, so a tap that macOS
    /// re-enables, or an event already queued when it was turned off, never strips Control.
    nonisolated(unsafe) private var wanted = false

    /// Turns the filter on or off. Creates the tap on first use (needs Accessibility).
    func setActive(_ on: Bool) {
        wanted = on
        if on, tap == nil { install() }
        if let tap { CGEvent.tapEnable(tap: tap, enable: on) }
    }

    private func install() {
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
        guard let t = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask), callback: ClickFilter.callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: false)
    }

    private static let callback: CGEventTapCallBack = { _, type, event, info in
        guard let info else { return Unmanaged.passUnretained(event) }
        let filter = Unmanaged<ClickFilter>.fromOpaque(info).takeUnretainedValue()
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS turns a slow tap off; turn it back on only if it should be running.
            MainActor.assumeIsolated {
                if filter.wanted, let t = filter.tap { CGEvent.tapEnable(tap: t, enable: true) }
            }
        default:
            if filter.wanted, event.flags.contains(.maskControl) { event.flags.remove(.maskControl) }
        }
        return Unmanaged.passUnretained(event)
    }
}
