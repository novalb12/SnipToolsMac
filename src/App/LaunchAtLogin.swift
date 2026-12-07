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

    /// Homebrew keeps each version of SnipToolsMac in its own folder, so after an upgrade the login
    /// item would still point at the old one. When SnipToolsMac runs from a new place, it registers again.
    static func followMove(to path: String = Bundle.main.bundleURL.resolvingSymlinksInPath().path) {
        let last = Outside.defaults.string(forKey: "appPath")
        Outside.defaults.set(path, forKey: "appPath")
        guard last != nil, last != path, isEnabled else { return }
        do {
            try Outside.loginItem.unregister()
            try Outside.loginItem.register()
        } catch {
            Log.error("moving the login item failed: \(error)")
        }
    }
}
