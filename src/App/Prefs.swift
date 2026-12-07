import AppKit
import Carbon.HIToolbox

/// Image snip vs. screen recording.
enum CaptureKind: String {
    case image, video
}

/// The tools on the capture toolbar.
enum CaptureTool: String, CaseIterable {
    case rectangle, window, fullscreen, freeform, text, color

    var title: String {
        switch self {
        case .rectangle: return "Rectangle"
        case .window: return "Window"
        case .fullscreen: return "Full screen"
        case .freeform: return "Freeform"
        case .text: return "Text extractor"
        case .color: return "Color picker"
        }
    }

    /// Tools that make sense while recording video.
    var supportsVideo: Bool {
        switch self {
        case .rectangle, .window, .fullscreen: return true
        default: return false
        }
    }
}

/// What happens right after an image snip is taken.
enum AfterCapture: String {
    case toast      // Windows: copy + pop-up
    case editor     // Shottr: open the editor straight away
}

enum ColorFormat: String, CaseIterable {
    case hex, rgb, hsl
    var title: String {
        switch self {
        case .hex: return "HEX"
        case .rgb: return "RGB"
        case .hsl: return "HSL"
        }
    }
}

/// A key + Carbon modifier mask.
struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    /// The default shortcut, ⇧⌘2: macOS doesn't use it.
    static let defaultSnip = KeyCombo(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(cmdKey | shiftKey))
}

/// All user settings, stored in UserDefaults.
@MainActor
final class Prefs {
    static let shared = Prefs()
    private var d: UserDefaults { Outside.defaults }

    private init() {
        d.register(defaults: [
            "lastKind": CaptureKind.image.rawValue,
            "lastImageTool": CaptureTool.rectangle.rawValue,
            "lastVideoTool": CaptureTool.rectangle.rawValue,
            "afterCapture": AfterCapture.toast.rawValue,
            "toastSeconds": 6.0,
            "snipsInClipboardHistory": false,
            "autoCopyEdits": true,
            "copyClosesEditor": true,
            "showSelectionSize": true,
            "textRemoveLineBreaks": false,
            "colorFormat": ColorFormat.hex.rawValue,
            "recordMic": false,
            "recordSystemAudio": true,
            "recordCountdown": true,
            "penColor": 0,
            "penWidth": 3.0,
            "highlighterColor": 0,
            "highlighterWidth": 16.0,
            "shapeColor": 1,
            "shapeWidth": 3.0,
            "shapeKind": "rectangle",
            "shapeFill": false,
            "textColor": 1,
            "textSize": 18.0,
        ])
    }

    var lastKind: CaptureKind {
        get { CaptureKind(rawValue: d.string(forKey: "lastKind") ?? "") ?? .image }
        set { d.set(newValue.rawValue, forKey: "lastKind") }
    }
    var lastImageTool: CaptureTool {
        get { CaptureTool(rawValue: d.string(forKey: "lastImageTool") ?? "") ?? .rectangle }
        set { d.set(newValue.rawValue, forKey: "lastImageTool") }
    }
    var lastVideoTool: CaptureTool {
        get {
            let t = CaptureTool(rawValue: d.string(forKey: "lastVideoTool") ?? "") ?? .rectangle
            return t.supportsVideo ? t : .rectangle
        }
        set { if newValue.supportsVideo { d.set(newValue.rawValue, forKey: "lastVideoTool") } }
    }

    var hotkey: KeyCombo {
        get {
            guard let data = d.data(forKey: "hotkey"),
                  let combo = try? JSONDecoder().decode(KeyCombo.self, from: data) else { return .defaultSnip }
            return combo
        }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "hotkey") }
    }

    var afterCapture: AfterCapture {
        get { AfterCapture(rawValue: d.string(forKey: "afterCapture") ?? "") ?? .toast }
        set { d.set(newValue.rawValue, forKey: "afterCapture") }
    }
    var toastSeconds: Double {
        get { max(2, d.double(forKey: "toastSeconds")) }
        set { d.set(newValue, forKey: "toastSeconds") }
    }
    /// Snips also go on the clipboard as finished PNGs, so macOS's clipboard history keeps them (see Clipboard).
    var snipsInClipboardHistory: Bool {
        get { d.bool(forKey: "snipsInClipboardHistory") }
        set { d.set(newValue, forKey: "snipsInClipboardHistory") }
    }
    var autoCopyEdits: Bool {
        get { d.bool(forKey: "autoCopyEdits") }
        set { d.set(newValue, forKey: "autoCopyEdits") }
    }
    var copyClosesEditor: Bool {
        get { d.bool(forKey: "copyClosesEditor") }
        set { d.set(newValue, forKey: "copyClosesEditor") }
    }
    var showSelectionSize: Bool {
        get { d.bool(forKey: "showSelectionSize") }
        set { d.set(newValue, forKey: "showSelectionSize") }
    }
    var textRemoveLineBreaks: Bool {
        get { d.bool(forKey: "textRemoveLineBreaks") }
        set { d.set(newValue, forKey: "textRemoveLineBreaks") }
    }
    var colorFormat: ColorFormat {
        get { ColorFormat(rawValue: d.string(forKey: "colorFormat") ?? "") ?? .hex }
        set { d.set(newValue.rawValue, forKey: "colorFormat") }
    }
    var recordMic: Bool {
        get { d.bool(forKey: "recordMic") }
        set { d.set(newValue, forKey: "recordMic") }
    }
    var recordSystemAudio: Bool {
        get { d.bool(forKey: "recordSystemAudio") }
        set { d.set(newValue, forKey: "recordSystemAudio") }
    }
    var recordCountdown: Bool {
        get { d.bool(forKey: "recordCountdown") }
        set { d.set(newValue, forKey: "recordCountdown") }
    }
    /// macOS's Screen Recording prompt is shown once only (see Onboarding).
    var askedForScreenRecording: Bool {
        get { d.bool(forKey: "askedForScreenRecording") }
        set { d.set(newValue, forKey: "askedForScreenRecording") }
    }

    var recordingsFolder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("SnipToolsMac", isDirectory: true)
    }
    var lastSaveFolder: URL {
        get {
            if let path = d.string(forKey: "lastSaveFolder"),
               FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path, isDirectory: true) }
            return FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        }
        set { d.set(newValue.path, forKey: "lastSaveFolder") }
    }

    // Annotation tool memory (indexes into Palette.colors)
    func int(_ key: String) -> Int { d.integer(forKey: key) }
    func double(_ key: String) -> Double { d.double(forKey: key) }
    func string(_ key: String) -> String { d.string(forKey: key) ?? "" }
    func bool(_ key: String) -> Bool { d.bool(forKey: key) }
    func set(_ value: Any?, _ key: String) { d.set(value, forKey: key) }
}
