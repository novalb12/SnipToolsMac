import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if let w = window {
            AppActivation.bringToFront(w)
            return
        }
        let host = NSHostingController(rootView: SettingsView())
        let w = NSWindow(contentViewController: host)
        w.title = "SnipToolsMac Settings"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.setContentSize(host.view.fittingSize)
        w.center()
        window = w
        AppActivation.bringToFront(w)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        HotKeyCenter.shared.resume()   // the shortcut box may still be listening
        AppActivation.windowClosed(notification.object as? NSWindow)
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var launchAtLogin = LaunchAtLogin.isEnabled { didSet { LaunchAtLogin.set(launchAtLogin) } }
    @Published var shortcut = Prefs.shared.hotkey
    /// Why the last shortcut pressed in the shortcut box couldn't be used.
    @Published var shortcutProblem: String?
    @Published var afterCapture = Prefs.shared.afterCapture { didSet { Prefs.shared.afterCapture = afterCapture } }
    @Published var toastSeconds = Prefs.shared.toastSeconds { didSet { Prefs.shared.toastSeconds = toastSeconds } }
    @Published var saveToHistory = Prefs.shared.snipsInClipboardHistory { didSet { Prefs.shared.snipsInClipboardHistory = saveToHistory } }
    @Published var autoCopyEdits = Prefs.shared.autoCopyEdits { didSet { Prefs.shared.autoCopyEdits = autoCopyEdits } }
    @Published var copyClosesEditor = Prefs.shared.copyClosesEditor { didSet { Prefs.shared.copyClosesEditor = copyClosesEditor } }
    @Published var showSelectionSize = Prefs.shared.showSelectionSize { didSet { Prefs.shared.showSelectionSize = showSelectionSize } }
    @Published var removeLineBreaks = Prefs.shared.textRemoveLineBreaks { didSet { Prefs.shared.textRemoveLineBreaks = removeLineBreaks } }
    @Published var colorFormat = Prefs.shared.colorFormat { didSet { Prefs.shared.colorFormat = colorFormat } }
    @Published var recordMic = Prefs.shared.recordMic { didSet { Prefs.shared.recordMic = recordMic } }
    @Published var recordSystemAudio = Prefs.shared.recordSystemAudio { didSet { Prefs.shared.recordSystemAudio = recordSystemAudio } }
    @Published var recordCountdown = Prefs.shared.recordCountdown { didSet { Prefs.shared.recordCountdown = recordCountdown } }

    /// Turns the new shortcut down, with the reason, if macOS or another app already uses it.
    func setShortcut(_ combo: KeyCombo) {
        if MacShortcuts.uses(combo) {
            shortcutProblem = "\(combo.displayString) is one of macOS's own shortcuts. Pick another one."
            shortcut = Prefs.shared.hotkey
            return
        }
        let old = Prefs.shared.hotkey
        Prefs.shared.hotkey = combo
        guard AppDelegate.applyShortcut() else {
            Prefs.shared.hotkey = old
            AppDelegate.applyShortcut()
            shortcutProblem = "\(combo.displayString) is already used by another app. Pick another one."
            shortcut = old
            return
        }
        shortcut = combo
        shortcutProblem = nil
    }
}

struct SettingsView: View {
    @StateObject private var model = SettingsModel()

    var body: some View {
        Form {
            Section("General") {
                LabeledContent("Snip shortcut") {
                    ShortcutRecorderView(combo: model.shortcut) { model.setShortcut($0) }
                        .frame(width: 140, height: 24)
                }
                if let problem = model.shortcutProblem {
                    Text(problem).foregroundStyle(Color.orange)
                }
                Text("macOS's own shortcuts, like ⇧⌘3 and ⇧⌘4, can't be used: macOS takes them first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Open SnipToolsMac at login", isOn: $model.launchAtLogin)
            }
            Section("After a snip") {
                Picker("When a snip is taken", selection: $model.afterCapture) {
                    Text("Copy and show a pop-up").tag(AfterCapture.toast)
                    Text("Copy and open the editor").tag(AfterCapture.editor)
                }
                if model.afterCapture == .toast {
                    Stepper(value: $model.toastSeconds, in: 2...20, step: 1) {
                        Text("Pop-up stays for \(Int(model.toastSeconds)) seconds")
                    }
                }
                Toggle("Save snips to the clipboard history", isOn: $model.saveToHistory)
                Toggle("Show selection size while dragging", isOn: $model.showSelectionSize)
            }
            Section("Editor") {
                Toggle("Automatically copy changes", isOn: $model.autoCopyEdits)
                Toggle("⌘C copies and closes the editor", isOn: $model.copyClosesEditor)
            }
            Section("Text extractor & color picker") {
                Toggle("Remove line breaks from copied text", isOn: $model.removeLineBreaks)
                Picker("Color format", selection: $model.colorFormat) {
                    ForEach(ColorFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Section("Screen recording") {
                Toggle("Record system audio by default", isOn: $model.recordSystemAudio)
                Toggle("Record microphone by default", isOn: $model.recordMic)
                Toggle("3-second countdown", isOn: $model.recordCountdown)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Click, then press the new shortcut. Esc cancels, Delete resets to ⇧⌘2.
struct ShortcutRecorderView: NSViewRepresentable {
    var combo: KeyCombo
    var onChange: (KeyCombo) -> Void

    func makeNSView(context: Context) -> ShortcutRecorderButton {
        let b = ShortcutRecorderButton()
        b.onChange = onChange
        b.combo = combo
        return b
    }

    func updateNSView(_ nsView: ShortcutRecorderButton, context: Context) {
        nsView.combo = combo
        nsView.onChange = onChange
    }
}

final class ShortcutRecorderButton: NSButton {
    var onChange: ((KeyCombo) -> Void)?
    var combo: KeyCombo = .defaultSnip { didSet { if !recording { title = combo.displayString } } }
    private var recording = false {
        didSet {
            title = recording ? "Press shortcut…" : combo.displayString
            if recording { HotKeyCenter.shared.suspend() } else { HotKeyCenter.shared.resume() }
        }
    }
    private var monitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .rounded
        target = self
        action = #selector(toggle)
        title = combo.displayString
    }

    required init?(coder: NSCoder) { nil }

    @objc private func toggle() {
        recording ? stop() : start()
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            guard let self, self.recording else { return e }
            let key = Int(e.keyCode)
            if key == kVK_Escape { self.stop(); return nil }
            if key == kVK_Delete || key == kVK_ForwardDelete {
                self.finish(.defaultSnip)
                return nil
            }
            let mods = KeyCombo.carbonModifiers(from: e.modifierFlags)
            let candidate = KeyCombo(keyCode: UInt32(key), modifiers: mods)
            guard candidate.isAllowedShortcut else { NSSound.beep(); return nil }
            self.finish(candidate)
            return nil
        }
    }

    private func finish(_ c: KeyCombo) {
        stop()
        combo = c
        title = c.displayString
        onChange?(c)
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
    }
}
