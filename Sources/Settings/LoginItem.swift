import ServiceManagement

/// START AT LOGIN, in Settings and on the welcome card: macOS opens the app when you log in. Only a copy in an
/// Applications folder can have it, since one in Downloads or on a disk image may move or go. Switching it off works
/// from anywhere.
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    /// Both a running registration and one awaiting approval can be switched off.
    static func requested(_ status: SMAppService.Status) -> Bool {
        status == .enabled || status == .requiresApproval
    }

    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// Return macOS's actual state, including a pending approval.
    static func set(_ on: Bool) -> SMAppService.Status {
        if !on || AppInfo.inApplications {
            do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
            catch { Log.failed(.settings, "macOS refused to change the login item", error: error) }
        }
        return status
    }
}
