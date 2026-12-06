import Foundation
import ServiceManagement

/// SnipToolsMac's login item: SMAppService in the app, a stand-in in the tests.
protocol LoginItem {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItem {}

@MainActor
enum LaunchAtLogin {
    static var isEnabled: Bool {
        Outside.loginItem.status == .enabled
    }

    static func set(_ enabled: Bool) {
        do {
            if enabled {
                if Outside.loginItem.status != .enabled { try Outside.loginItem.register() }
            } else {
                if Outside.loginItem.status == .enabled { try Outside.loginItem.unregister() }
            }
        } catch {
            Log.error("launch at login \(enabled ? "on" : "off") failed: \(error)")
        }
    }

    /// SnipToolsMac is meant to always be there, so it turns this on the first time it runs
    /// (it can be switched off in Settings).
    static func enableOnFirstRun() {
        let key = "didConfigureLaunchAtLogin"
        guard !Outside.defaults.bool(forKey: key) else { return }
        Outside.defaults.set(true, forKey: key)
        set(true)
    }
}
