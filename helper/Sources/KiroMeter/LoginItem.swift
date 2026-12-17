import AppKit
import ServiceManagement

/// "Open at Login" through SMAppService: macOS keeps the setting itself (System Settings →
/// General → Login Items), so there is no copy of it in our defaults. Off by default.
@MainActor
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// Registered, but the user turned it off in System Settings, which is the only place
    /// it can be turned back on.
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// Returns the error, if any.
    static func set(_ on: Bool) -> Error? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error
        }
    }

    static func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
