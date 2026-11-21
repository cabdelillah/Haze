import AppKit
import ServiceManagement

/// "Open at Login" via SMAppService (macOS 13+), the same API Monocle uses.
/// macOS registers the app at its current path, so Haze should live somewhere permanent
/// (e.g. /Applications) before this is turned on.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// True when the user has to approve Haze in System Settings → General → Login Items.
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Haze: login item \(enabled ? "register" : "unregister") failed: \(error)")
        }
        if enabled && needsApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
