import AppKit
import Carbon.HIToolbox
import XCTest
@testable import SnipToolsMac

/// The one global shortcut, macOS's own shortcuts, and the Settings window.
final class ShortcutTests: SnipToolsMacTestCase {
    @MainActor func testShortcutsReadTheWayMacMenusShowThem() {
        XCTAssertEqual(KeyCombo.defaultSnip.displayString, "⇧⌘" + KeyCombo.keyName(for: UInt32(kVK_ANSI_2)))
        XCTAssertEqual(TestEnv.testCombo.displayString, "⌃⌥⇧⌘F19")
        XCTAssertEqual(KeyCombo.keyName(for: UInt32(kVK_Return)), "↩")
        XCTAssertEqual(KeyCombo.keyName(for: 56), "#56", "keys that type nothing are shown by number")
        XCTAssertNotNil(KeyCombo.character(for: UInt32(kVK_ANSI_5)))
        XCTAssertEqual(KeyCombo.defaultSnip.menuModifierMask, [.command, .shift])
        XCTAssertEqual(TestEnv.testCombo.menuModifierMask, [.command, .shift, .option, .control])
        XCTAssertEqual(KeyCombo.defaultSnip.menuKeyEquivalent, KeyCombo.character(for: UInt32(kVK_ANSI_2))?.lowercased())
        XCTAssertEqual(KeyCombo.carbonModifiers(from: [.command, .shift, .option, .control]), TestEnv.testCombo.modifiers)
    }

    @MainActor func testOnlyShortcutsThatCantClashWithTypingAreAllowed() {
        XCTAssertTrue(KeyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(cmdKey)).isAllowedShortcut)
        XCTAssertTrue(KeyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey)).isAllowedShortcut)
        XCTAssertTrue(KeyCombo(keyCode: UInt32(kVK_F13), modifiers: 0).isAllowedShortcut, "Print Screen on a PC keyboard")
        XCTAssertFalse(KeyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: 0).isAllowedShortcut)
        XCTAssertFalse(KeyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(shiftKey)).isAllowedShortcut)
    }

    @MainActor func testTheShortcutFiresUnlessSuspended() {
        var presses = 0
        XCTAssertTrue(HotKeyCenter.shared.set(TestEnv.testCombo) { presses += 1 })
        pressHotKey()
        XCTAssertEqual(presses, 1)
        HotKeyCenter.shared.suspend()
        HotKeyCenter.shared.suspend()
        pressHotKey()
        XCTAssertEqual(presses, 1, "quiet while a new shortcut is being recorded")
        XCTAssertTrue(HotKeyCenter.shared.set(TestEnv.testCombo) { presses += 10 }, "changing it while quiet is fine")
        HotKeyCenter.shared.resume()
        pressHotKey()
        XCTAssertEqual(presses, 11)
    }

    @MainActor func testMacOSsOwnShortcutsAreKnown() {
        let cmdShift = UInt32(cmdKey | shiftKey)
        let three = KeyCombo(keyCode: UInt32(kVK_ANSI_3), modifiers: cmdShift)
        let seven = KeyCombo(keyCode: UInt32(kVK_ANSI_7), modifiers: cmdShift)
        XCTAssertTrue(MacShortcuts.uses(three), "macOS's screenshot shortcut is on until changed")
        XCTAssertFalse(MacShortcuts.uses(.defaultSnip), "macOS doesn't use ⇧⌘2")
        XCTAssertFalse(MacShortcuts.uses(TestEnv.testCombo))

        let cmdShiftFlags = Int(NSEvent.ModifierFlags([.command, .shift]).rawValue)
        let saved: [String: Any] = [
            "28": ["enabled": false, "value": ["parameters": [51, kVK_ANSI_3, cmdShiftFlags], "type": "standard"]],
            "999": ["enabled": true, "value": ["parameters": [55, kVK_ANSI_7, cmdShiftFlags], "type": "standard"]],
        ]
        let key = "AppleSymbolicHotKeys" as CFString
        CFPreferencesSetAppValue(key, saved as CFDictionary, Outside.shortcutsDomain)
        // macOS caches preferences in memory, so deleting the file between tests isn't enough.
        defer { CFPreferencesSetAppValue(key, nil, Outside.shortcutsDomain); CFPreferencesAppSynchronize(Outside.shortcutsDomain) }
        CFPreferencesAppSynchronize(Outside.shortcutsDomain)
        XCTAssertFalse(MacShortcuts.uses(three), "switched off in System Settings")
        XCTAssertTrue(MacShortcuts.uses(seven), "one the user added")
    }

    @MainActor func testUsingTheShortcutOpensTheOverlay() {
        launchAppOnce()
        Prefs.shared.hotkey = TestEnv.testCombo
        XCTAssertTrue(AppDelegate.applyShortcut())
        pressHotKey()
        XCTAssertTrue(waitUntil { SnipController.shared.session != nil }, "the shortcut opens the overlay")
        SnipController.shared.session?.cancel()
    }

    @MainActor func testShortcutsMacOSOrAnotherAppUseAreTurnedDown() throws {
        launchAppOnce()
        let m = SettingsModel()
        m.setShortcut(TestEnv.testCombo)
        XCTAssertNil(m.shortcutProblem)

        m.setShortcut(KeyCombo(keyCode: UInt32(kVK_ANSI_3), modifiers: UInt32(cmdKey | shiftKey)))
        XCTAssertEqual(m.shortcutProblem, "⇧⌘3 is one of macOS's own shortcuts. Pick another one.")
        XCTAssertEqual(Prefs.shared.hotkey, TestEnv.testCombo, "the old shortcut stays")
        XCTAssertEqual(m.shortcut, TestEnv.testCombo)

        // Stands in for another app holding a shortcut.
        let taken = KeyCombo(keyCode: UInt32(kVK_F18), modifiers: UInt32(cmdKey | shiftKey | optionKey | controlKey))
        var other: EventHotKeyRef?
        XCTAssertEqual(RegisterEventHotKey(taken.keyCode, taken.modifiers, EventHotKeyID(signature: 0x4F_54_48_52, id: 9),
                                           GetApplicationEventTarget(), 0, &other), noErr)
        defer { if let other { UnregisterEventHotKey(other) } }
        m.setShortcut(taken)
        XCTAssertEqual(m.shortcutProblem, "\(taken.displayString) is already used by another app. Pick another one.")
        XCTAssertEqual(Prefs.shared.hotkey, TestEnv.testCombo, "the old shortcut stays")
        XCTAssertEqual(m.shortcut, TestEnv.testCombo)
        pressHotKey()
        XCTAssertTrue(waitUntil { SnipController.shared.session != nil }, "and still works")
        SnipController.shared.session?.cancel()

        m.setShortcut(TestEnv.testCombo)
        XCTAssertNil(m.shortcutProblem, "a good shortcut clears the message")
    }
}

final class SettingsTests: SnipToolsMacTestCase {
    @MainActor func testTheSettingsWindowOpensOnceAndShowsTheShortcut() throws {
        Prefs.shared.hotkey = TestEnv.testCombo
        SettingsWindowController.shared.show()
        let w = try XCTUnwrap(window(titled: "SnipToolsMac Settings"))
        SettingsWindowController.shared.show()
        XCTAssertEqual(NSApp.windows.filter { $0.isVisible && $0.title == "SnipToolsMac Settings" }.count, 1)
        XCTAssertEqual(NSApp.activationPolicy(), .regular, "SnipToolsMac shows in the Dock while a window is open")
        spin(0.2)
        let recorder = try XCTUnwrap(views(ShortcutRecorderButton.self, in: w.contentView).first)
        XCTAssertEqual(recorder.title, TestEnv.testCombo.displayString)
        w.close()
        XCTAssertTrue(waitUntil { NSApp.activationPolicy() == .accessory })
    }

    @MainActor func testEverySettingIsSaved() {
        let m = SettingsModel()
        m.afterCapture = .editor
        m.toastSeconds = 9
        m.saveToHistory = true
        m.autoCopyEdits = false
        m.copyClosesEditor = false
        m.showSelectionSize = false
        m.removeLineBreaks = true
        m.colorFormat = .rgb
        m.recordMic = true
        m.recordSystemAudio = false
        m.recordCountdown = true
        let p = Prefs.shared
        XCTAssertEqual(p.afterCapture, .editor)
        XCTAssertEqual(p.toastSeconds, 9)
        XCTAssertTrue(p.snipsInClipboardHistory)
        XCTAssertFalse(p.autoCopyEdits)
        XCTAssertFalse(p.copyClosesEditor)
        XCTAssertFalse(p.showSelectionSize)
        XCTAssertTrue(p.textRemoveLineBreaks)
        XCTAssertEqual(p.colorFormat, .rgb)
        XCTAssertTrue(p.recordMic)
        XCTAssertFalse(p.recordSystemAudio)
        XCTAssertTrue(p.recordCountdown)
    }

    @MainActor func testOpenAtLoginTurnsTheLoginItemOnAndOff() {
        let m = SettingsModel()
        XCTAssertFalse(m.launchAtLogin)
        m.launchAtLogin = true
        XCTAssertEqual(TestEnv.loginItem.status, .enabled)
        XCTAssertTrue(LaunchAtLogin.isEnabled)
        m.launchAtLogin = false
        XCTAssertEqual(TestEnv.loginItem.status, .notRegistered)
        TestEnv.loginItem.failure = CaptureError.failed("Not allowed")
        LaunchAtLogin.set(true)
        XCTAssertFalse(LaunchAtLogin.isEnabled, "a refusal is logged, not shown")
        XCTAssertTrue(waitForLog("launch at login on failed"))
    }

    @MainActor func testTheFirstRunTurnsOnOpenAtLoginButOnlyOnce() {
        TestEnv.defaults.removeObject(forKey: "didConfigureLaunchAtLogin")
        LaunchAtLogin.enableOnFirstRun()
        XCTAssertEqual(TestEnv.loginItem.status, .enabled)
        LaunchAtLogin.set(false)
        LaunchAtLogin.enableOnFirstRun()
        XCTAssertEqual(TestEnv.loginItem.status, .notRegistered, "switching it off sticks")
    }

    @MainActor func testAfterAHomebrewUpgradeTheLoginItemFollowsTheApp() {
        TestEnv.defaults.removeObject(forKey: "appPath")
        defer { TestEnv.defaults.removeObject(forKey: "appPath") }
        LaunchAtLogin.set(true)
        LaunchAtLogin.followMove(to: "/opt/homebrew/Cellar/sniptoolsmac/1.0.0/SnipToolsMac.app")
        LaunchAtLogin.followMove(to: "/opt/homebrew/Cellar/sniptoolsmac/1.0.0/SnipToolsMac.app")
        XCTAssertEqual(TestEnv.loginItem.registrations, 1, "a first run, and the same place again, change nothing")
        LaunchAtLogin.followMove(to: "/opt/homebrew/Cellar/sniptoolsmac/1.0.1/SnipToolsMac.app")
        XCTAssertEqual(TestEnv.loginItem.registrations, 2, "a new place registers it again")
        XCTAssertTrue(LaunchAtLogin.isEnabled)
        LaunchAtLogin.set(false)
        LaunchAtLogin.followMove(to: "/Applications/SnipToolsMac.app")
        XCTAssertFalse(LaunchAtLogin.isEnabled, "switched off, it stays off")
    }

    @MainActor func testTheShortcutBoxRecordsANewShortcut() throws {
        var got: KeyCombo?
        let b = ShortcutRecorderButton()
        b.onChange = { got = $0 }
        b.combo = TestEnv.testCombo
        XCTAssertEqual(b.title, "⌃⌥⇧⌘F19")
        var presses = 0
        HotKeyCenter.shared.set(TestEnv.testCombo) { presses += 1 }

        b.performClick(nil)
        XCTAssertEqual(b.title, "Press shortcut…")
        pressHotKey()
        XCTAssertEqual(presses, 0, "the old shortcut is quiet while recording")
        NSApp.postEvent(key(kVK_ANSI_K, "k"), atStart: false)
        spin(0.1)
        XCTAssertNil(got, "a plain letter isn't allowed")
        NSApp.postEvent(key(kVK_ANSI_K, "k", [.command, .option]), atStart: false)
        spin(0.1)
        let combo = try XCTUnwrap(got)
        XCTAssertEqual(combo, KeyCombo(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | optionKey)))
        XCTAssertEqual(b.title, combo.displayString)

        b.performClick(nil)
        NSApp.postEvent(key(kVK_Escape, "\u{1b}"), atStart: false)
        spin(0.1)
        XCTAssertEqual(b.title, combo.displayString, "Esc keeps the old one")
        b.performClick(nil)
        NSApp.postEvent(key(kVK_Delete, "\u{7f}"), atStart: false)
        spin(0.1)
        XCTAssertEqual(got, .defaultSnip, "Delete goes back to ⇧⌘2")
        pressHotKey()
        XCTAssertEqual(presses, 1)
    }

    @MainActor func testTheShortcutBoxInsideTheSettingsWindowChangesTheShortcut() throws {
        SettingsWindowController.shared.show()
        let w = try XCTUnwrap(window(titled: "SnipToolsMac Settings"))
        spin(0.2)
        let recorder = try XCTUnwrap(views(ShortcutRecorderButton.self, in: w.contentView).first)
        recorder.performClick(nil)
        NSApp.postEvent(key(kVK_F18, ""), atStart: false)
        spin(0.3)
        XCTAssertEqual(Prefs.shared.hotkey, KeyCombo(keyCode: UInt32(kVK_F18), modifiers: 0))
        XCTAssertTrue(waitUntil { recorder.title == "F18" })

        recorder.performClick(nil)
        NSApp.postEvent(key(kVK_ANSI_3, "3", [.command, .shift]), atStart: false)
        spin(0.3)
        XCTAssertEqual(Prefs.shared.hotkey, KeyCombo(keyCode: UInt32(kVK_F18), modifiers: 0), "macOS's ⇧⌘3 is turned down")
        XCTAssertTrue(waitUntil { recorder.title == "F18" }, "the box shows the old shortcut again")

        var presses = 0
        HotKeyCenter.shared.set(TestEnv.testCombo) { presses += 1 }
        recorder.performClick(nil)
        pressHotKey()
        XCTAssertEqual(presses, 0)
        w.close()
        pressHotKey()
        XCTAssertEqual(presses, 1, "closing Settings while the box listens brings the shortcut back")
        NSApp.postEvent(key(kVK_Escape, "\u{1b}"), atStart: false)
        spin(0.1)
    }
}
