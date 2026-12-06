import AppKit
import Carbon.HIToolbox

/// The global shortcut, via Carbon `RegisterEventHotKey` — works for menu-bar apps without
/// the Accessibility permission. The handler runs on the main thread.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    private init() {}

    private var combo: KeyCombo?
    private var handler: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var suspended = false

    private func installIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // SnipToolsMac registers a single hot key, so every hot-key event is that one.
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HotKeyCenter.shared.fire() }
            }
            return noErr
        }, 1, &spec, nil, &eventHandler)
        if status != noErr { Log.error("InstallEventHandler failed: \(status)") }
    }

    private func fire() {
        guard !suspended else { return }
        handler?()
    }

    /// Registers (or replaces) the shortcut. Returns false if macOS refused the combination.
    @discardableResult
    func set(_ combo: KeyCombo, handler: @escaping () -> Void) -> Bool {
        installIfNeeded()
        unregister()
        self.combo = combo
        self.handler = handler
        return suspended || register()
    }

    /// Stops the shortcut (used while the shortcut recorder listens), until `resume()`.
    func suspend() {
        guard !suspended else { return }
        suspended = true
        unregister()
    }

    func resume() {
        guard suspended else { return }
        suspended = false
        register()
    }

    private func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    @discardableResult
    private func register() -> Bool {
        guard let combo else { return false }
        let id = EventHotKeyID(signature: 0x534E_4950, id: 1) // 'SNIP'
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, ref != nil else {
            Log.error("RegisterEventHotKey(\(combo.displayString)) failed: \(status)")
            ref = nil
            return false
        }
        Log.info("hot key \(combo.displayString) registered")
        return true
    }
}

// MARK: - Display

extension KeyCombo {
    var displayString: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + KeyCombo.keyName(for: keyCode)
    }

    /// ⌘, ⌃ or ⌥ plus a key, or an F-key on its own (a PC keyboard's Print Screen arrives as F13).
    var isAllowedShortcut: Bool {
        modifiers & UInt32(cmdKey | controlKey | optionKey) != 0 || KeyCombo.functionKeys.contains(Int(keyCode))
    }

    private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        return m
    }

    /// For NSMenuItem key equivalents.
    var menuModifierMask: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        if modifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if modifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        return f
    }

    var menuKeyEquivalent: String {
        (KeyCombo.character(for: keyCode) ?? "").lowercased()
    }

    static func keyName(for keyCode: UInt32) -> String {
        let special: [Int: String] = [
            kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_Escape: "⎋",
            kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑",
            kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
            kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
            kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
        ]
        if let name = special[Int(keyCode)] { return name }
        if let ch = KeyCombo.character(for: keyCode) { return ch.uppercased() }
        return "#\(keyCode)"
    }

    /// The character a key produces on the current keyboard layout (no modifiers).
    static func character(for keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeys: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &deadKeys, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            let s = String(utf16CodeUnits: chars, count: length)
            return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : s
        }
    }
}
