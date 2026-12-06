import AppKit
import Carbon.HIToolbox

/// macOS's own keyboard shortcuts (System Settings › Keyboard › Keyboard Shortcuts). macOS handles
/// them before any app sees the keys, so SnipToolsMac can't use one while macOS has it switched on.
@MainActor
enum MacShortcuts {
    /// On until the user changes them; macOS only writes them to its settings once they're changed.
    private static let builtIn: [String: KeyCombo] = [
        "28": KeyCombo(keyCode: UInt32(kVK_ANSI_3), modifiers: UInt32(cmdKey | shiftKey)),               // screenshot
        "29": KeyCombo(keyCode: UInt32(kVK_ANSI_3), modifiers: UInt32(cmdKey | shiftKey | controlKey)),  // … to clipboard
        "30": KeyCombo(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(cmdKey | shiftKey)),               // area
        "31": KeyCombo(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(cmdKey | shiftKey | controlKey)),  // … to clipboard
        "184": KeyCombo(keyCode: UInt32(kVK_ANSI_5), modifiers: UInt32(cmdKey | shiftKey)),              // screenshot toolbar
        "64": KeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey)),                           // Spotlight
    ]

    /// Whether macOS itself uses `combo` right now.
    static func uses(_ combo: KeyCombo) -> Bool {
        CFPreferencesAppSynchronize(Outside.shortcutsDomain)
        let saved = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, Outside.shortcutsDomain)
            as? [String: Any] ?? [:]
        var inUse = builtIn.filter { saved[$0.key] == nil }.map(\.value)
        for case let entry as [String: Any] in saved.values {
            guard entry["enabled"] as? Bool == true,
                  let p = (entry["value"] as? [String: Any])?["parameters"] as? [Int], p.count == 3 else { continue }
            inUse.append(KeyCombo(keyCode: UInt32(p[1]),
                                  modifiers: KeyCombo.carbonModifiers(from: NSEvent.ModifierFlags(rawValue: UInt(p[2])))))
        }
        return inUse.contains(combo)
    }
}
