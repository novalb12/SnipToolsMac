import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self,
                                                     andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass),
                                                     andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppActivation.startTracking()
        Log.info("SnipToolsMac \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?") launched, macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        NSApp.mainMenu = MainMenu.build()
        StatusItemController.shared.install()
        AppDelegate.applyShortcut()
        TempFiles.cleanUp()
        ApplicationsLink.update()
        LaunchAtLogin.enableOnFirstRun()
        LaunchAtLogin.followMove()
        Permissions.forgetOldBuild()

        if Permissions.hasScreenRecording {
            ScreenGrabber.shared.prewarm()
        } else {
            Onboarding.shared.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Clipboard.shared.flushPromises()
        RecordingController.shared.abortForQuit()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Double-clicking the app in Finder/Launchpad while it's running opens Settings.
        SettingsWindowController.shared.show()
        return false
    }

    /// Registers the global shortcut. Returns false when macOS refuses it (another app already has it).
    @discardableResult
    static func applyShortcut() -> Bool {
        let combo = Prefs.shared.hotkey
        let ok = HotKeyCenter.shared.set(combo) {
            SnipController.shared.shortcutPressed()
        }
        if !ok { Log.error("could not register \(combo.displayString)") }
        return ok
    }

    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: s) else { return }
        URLCommands.handle(url)
    }
}

/// sniptoolsmac://capture?kind=image&tool=rectangle   sniptoolsmac://settings   sniptoolsmac://record
/// sniptoolsmac://uninstall (used by uninstall.sh)
enum URLCommands {
    @MainActor
    static func handle(_ url: URL) {
        guard url.scheme == "sniptoolsmac" else { return }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ k: String) -> String? { q.first { $0.name == k }?.value }
        switch url.host ?? "" {
        case "capture", "snip":
            let kind = value("kind").flatMap(CaptureKind.init(rawValue:))
            let tool = value("tool").flatMap(CaptureTool.init(rawValue:))
            SnipController.shared.start(kind: kind, tool: tool)
        case "record":
            SnipController.shared.start(kind: .video)
        case "settings":
            SettingsWindowController.shared.show()
        case "debug":
            DebugCommands.handle(url)
        case "uninstall":
            // What only the app itself can undo: its login item. Then quit.
            LaunchAtLogin.set(false)
            Log.info("uninstall: login item off")
            Outside.terminate()
        default:
            Log.error("unknown URL \(url)")
        }
    }
}
