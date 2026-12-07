import AppKit
import AVFoundation
import Security

@MainActor
enum Permissions {
    /// Screen Recording ("Screen & System Audio Recording") permission.
    static var hasScreenRecording: Bool { Outside.hasScreenRecording() }

    /// Shows macOS's prompt (only the first time it is asked).
    @discardableResult
    static func requestScreenRecording() -> Bool { Outside.requestScreenRecording() }

    /// A new build of SnipToolsMac (from ./install.sh or a Homebrew upgrade) can't use the permissions
    /// macOS gave the last one, yet System Settings would still show them switched on. So a new build
    /// clears them on its first run, and macOS's own prompt asks again.
    static func forgetOldBuild(_ build: String? = thisBuild) {
        guard let build else { return }
        let last = Outside.defaults.string(forKey: "build")
        Outside.defaults.set(build, forKey: "build")
        guard last != nil, last != build else { return }
        Outside.resetPermissions()
        Prefs.shared.askedForScreenRecording = false
        Log.info("new build: macOS will ask for the permissions again")
    }

    /// This build's code signature hash. macOS ties an ad hoc signed app's permissions to it.
    nonisolated static var thisBuild: String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let running = code,
              SecCodeCopyStaticCode(running, [], &staticCode) == errSecSuccess, let onDisk = staticCode,
              SecCodeCopySigningInformation(onDisk, [], &info) == errSecSuccess,
              let hash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return nil }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    static func openScreenRecordingSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
        ]
        for s in urls {
            if let url = URL(string: s), Outside.open(url) { return }
        }
    }

    static var microphoneStatus: AVAuthorizationStatus { Outside.microphoneStatus() }

    static func requestMicrophone(_ done: @escaping @MainActor (Bool) -> Void) {
        switch microphoneStatus {
        case .authorized:
            Task { @MainActor in done(true) }
        case .notDetermined:
            Outside.requestMicrophone { granted in
                Task { @MainActor in done(granted) }
            }
        default:
            Task { @MainActor in done(false) }
        }
    }

    static func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            _ = Outside.open(url)
        }
    }
}
