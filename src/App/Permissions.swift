import AppKit
import AVFoundation

@MainActor
enum Permissions {
    /// Screen Recording ("Screen & System Audio Recording") permission.
    static var hasScreenRecording: Bool { Outside.hasScreenRecording() }

    /// Shows macOS's prompt (only the first time it is asked).
    @discardableResult
    static func requestScreenRecording() -> Bool { Outside.requestScreenRecording() }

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
