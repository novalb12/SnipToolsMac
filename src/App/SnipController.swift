import AppKit

/// Starts capture sessions and routes their results (clipboard, pop-up, editor, recorder).
@MainActor
final class SnipController {
    static let shared = SnipController()
    private init() {
        ScreenGrabber.shared.excludedWindowNumbers = { [weak self] in
            var ids = ToastController.shared.windowNumbers
            if let s = self?.session { ids.formUnion(s.panelWindowNumbers) }
            ids.formUnion(RecordingController.shared.chromeWindowNumbers)
            return ids
        }
    }

    private(set) var session: CaptureSession?

    /// The global shortcut: opens the overlay in whatever was used last.
    /// Pressing it again closes the overlay; while recording it stops the recording.
    func shortcutPressed() {
        if RecordingController.shared.isActive {
            RecordingController.shared.stopFromShortcut()
            return
        }
        if let s = session {
            s.cancel()
            return
        }
        start()
    }

    func start(kind: CaptureKind? = nil, tool: CaptureTool? = nil) {
        guard session == nil, !RecordingController.shared.isActive else { return }
        guard Permissions.hasScreenRecording else {
            Onboarding.shared.show()
            return
        }
        let k = kind ?? Prefs.shared.lastKind
        var t = tool ?? (k == .image ? Prefs.shared.lastImageTool : Prefs.shared.lastVideoTool)
        if k == .video && !t.supportsVideo { t = .rectangle }
        Prefs.shared.lastKind = k
        if k == .image { Prefs.shared.lastImageTool = t } else { Prefs.shared.lastVideoTool = t }

        open(kind: k, tool: t)
    }

    private func open(kind: CaptureKind, tool: CaptureTool) {
        guard session == nil else { return }
        ToastController.shared.dismiss(animated: false)
        let s = CaptureSession(kind: kind, tool: tool) { [weak self] outcome in
            self?.session = nil
            self?.handle(outcome)
        }
        session = s
        Task { @MainActor in await s.begin() }
    }

    private func handle(_ outcome: CaptureSession.Outcome) {
        switch outcome {
        case .cancelled:
            Log.info("snip cancelled")

        case .failed(let error):
            Log.error("snip failed: \(error)")
            if case CaptureError.noPermission = error {
                Onboarding.shared.show()
            } else {
                ToastController.shared.show(.init(title: "Couldn't take the snip",
                                                  subtitle: error.localizedDescription),
                                            on: NSScreen.underMouse)
            }

        case let .image(image, scale, screen):
            let toEditor = Prefs.shared.afterCapture == .editor
            if !toEditor { EditorController.shared.close() }   // first, so the last snip's edits can't land on top
            Clipboard.shared.copy(image: image)
            Clipboard.shared.keepInHistory()
            if toEditor {
                EditorController.shared.open(image: image, scale: scale)
            } else {
                ToastController.shared.show(.init(
                    title: "Snip copied to clipboard",
                    subtitle: "Click here to mark up and share",
                    image: image, imageScale: scale,
                    onClick: { EditorController.shared.open(image: image, scale: scale) }), on: screen)
            }

        case let .text(text, image, scale, screen):
            EditorController.shared.close()
            let cleaned = TextRecognizer.applyLineBreakSetting(text)
            if cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ToastController.shared.show(.init(
                    title: "No text found",
                    subtitle: "Click to open the snip instead",
                    image: image, imageScale: scale,
                    onClick: { EditorController.shared.open(image: image, scale: scale) }), on: screen)
            } else {
                Clipboard.shared.copy(text: cleaned)
                let lines = cleaned.split(separator: "\n", omittingEmptySubsequences: false).count
                ToastController.shared.show(.init(
                    title: "Text copied to clipboard",
                    subtitle: "\(lines) line\(lines == 1 ? "" : "s") · Click to select text in the snip",
                    text: String(cleaned.prefix(400)),
                    onClick: { EditorController.shared.open(image: image, scale: scale, showText: true) }), on: screen)
            }

        case let .color(color, screen):
            let text = ColorText.format(color, as: Prefs.shared.colorFormat)
            Clipboard.shared.copy(text: text)
            ToastController.shared.show(.init(title: "Color copied: \(text)",
                                              subtitle: alternateFormats(color),
                                              swatch: color), on: screen)

        case .video(let target):
            RecordingController.shared.prepare(target: target)
        }
    }

    private func alternateFormats(_ color: NSColor) -> String {
        ColorFormat.allCases.filter { $0 != Prefs.shared.colorFormat }
            .map { ColorText.format(color, as: $0) }
            .joined(separator: "   ")
    }
}
