import AppKit
import XCTest
@testable import SnipToolsMac

/// The menu bar icon and its menu.
final class MenuBarTests: SnipToolsMacTestCase {
    @MainActor private func menu() -> NSMenu {
        let m = NSMenu()
        StatusItemController.shared.menuNeedsUpdate(m)
        return m
    }

    @MainActor private func pick(_ title: String) {
        let m = menu()
        m.performActionForItem(at: m.indexOfItem(withTitle: title))
    }

    @MainActor func testTheMenuOffersEveryWayToSnip() throws {
        let m = menu()
        let titles = m.items.map(\.title).filter { !$0.isEmpty }
        XCTAssertEqual(titles.first, "New snip")
        XCTAssertFalse(titles.contains("Snip with delay"))
        for tool in CaptureTool.allCases { XCTAssertTrue(titles.contains(tool.title)) }
        for t in ["Record screen", "Open image…", "Settings…", "Quit SnipToolsMac"] { XCTAssertTrue(titles.contains(t)) }
        let snip = try XCTUnwrap(m.item(withTitle: "New snip"))
        XCTAssertEqual(snip.keyEquivalent, TestEnv.testCombo.menuKeyEquivalent)
        XCTAssertEqual(snip.keyEquivalentModifierMask, TestEnv.testCombo.menuModifierMask)
    }

    @MainActor func testMenuItemsDoWhatTheySay() throws {
        pick("Freeform")
        XCTAssertTrue(waitUntil { SnipController.shared.session?.tool == .freeform })
        SnipController.shared.session?.cancel()

        pick("New snip")
        XCTAssertTrue(waitUntil { SnipController.shared.session?.tool == .freeform }, "the last mode")
        SnipController.shared.session?.cancel()

        pick("Record screen")
        XCTAssertTrue(waitUntil { SnipController.shared.session?.kind == .video })
        SnipController.shared.session?.cancel()

        pick("Open image…")
        XCTAssertEqual(Calls.chooserShown, 1)
        pick("Settings…")
        XCTAssertNotNil(window(titled: "SnipToolsMac Settings"))
        pick("Quit SnipToolsMac")
        XCTAssertEqual(Calls.terminated, 1)
    }

    @MainActor func testWhileRecordingTheMenuOffersStop() throws {
        let fake = try useFakeRecorder()
        armRecording()
        XCTAssertTrue(startRecording(fake))
        let m = menu()
        XCTAssertEqual(m.items.first?.title, "Stop recording")
        m.performActionForItem(at: 0)
        XCTAssertTrue(waitUntil { !RecordingController.shared.isActive })
        XCTAssertEqual(fake.calls.last, "stop")
    }

    @MainActor func testReopenLastSnipAppearsOnceThereIsOne() throws {
        let c = try openEditor()
        c.closeEditor()
        XCTAssertTrue(waitUntil { visibleWindow(EditorWindowController.self) == nil })
        pick("Reopen last snip")
        XCTAssertNotNil(waitForWindow(EditorWindowController.self))
    }

    @MainActor func testTheIconShowsRecordingTime() {
        launchAppOnce()
        let s = StatusItemController.shared
        s.setRecording(true, elapsed: "1:05")
        XCTAssertEqual(s.item?.button?.title, " 1:05")
        XCTAssertEqual(s.item?.length, NSStatusItem.variableLength)
        s.setRecording(false)
        XCTAssertEqual(s.item?.button?.title, "")
        XCTAssertEqual(s.item?.length, NSStatusItem.squareLength)
    }
}

/// The app's own menu bar menus (shown while a SnipToolsMac window is in front).
final class MainMenuTests: SnipToolsMacTestCase {
    @MainActor func testTheMenusHaveTheEditorCommands() throws {
        let main = MainMenu.build()
        XCTAssertEqual(main.items.compactMap { $0.submenu?.title }, ["", "File", "Edit", "View", "Window"])
        let file = try XCTUnwrap(main.items[1].submenu)
        XCTAssertEqual(file.item(withTitle: "Save…")?.keyEquivalent, "s")
        XCTAssertEqual(file.item(withTitle: "Print…")?.keyEquivalent, "p")
        XCTAssertEqual(main.items[3].submenu?.item(withTitle: "Zoom In")?.keyEquivalent, "+")
        XCTAssertEqual(main.items[4].submenu?.items.map(\.title), ["Minimize", "Zoom"])
        XCTAssertTrue(file.item(withTitle: "New Snip")?.target === MenuActions.shared)
    }

    @MainActor func testTheMenuActions() {
        MenuActions.shared.newSnip(nil)
        XCTAssertTrue(waitUntil { SnipController.shared.session != nil })
        SnipController.shared.session?.cancel()
        MenuActions.shared.openImage(nil)
        XCTAssertEqual(Calls.chooserShown, 1)
        MenuActions.shared.openSettings(nil)
        XCTAssertNotNil(window(titled: "SnipToolsMac Settings"))
    }
}

/// First run without the Screen Recording permission, and the permission helpers.
final class PermissionTests: SnipToolsMacTestCase {
    @MainActor func testMacOSIsAskedOnceThenTheWindowExplainsIt() throws {
        TestEnv.hasPermission = false
        SnipController.shared.start()
        XCTAssertNil(SnipController.shared.session)
        XCTAssertEqual(Calls.screenRequests, 1, "the very first time, macOS's own prompt asks")
        XCTAssertNil(window(titled: "SnipToolsMac"), "and nothing else")

        SnipController.shared.start()
        XCTAssertEqual(Calls.screenRequests, 1, "after Deny, macOS isn't asked again")
        let w = try XCTUnwrap(window(titled: "SnipToolsMac"))
        XCTAssertTrue(labels(in: w.contentView).contains("SnipToolsMac can't see your screen"))
        XCTAssertEqual(views(NSButton.self, in: w.contentView).map(\.title), ["Quit", "Open System Settings"])
        Onboarding.shared.show()
        XCTAssertEqual(Calls.screenRequests, 1, "showing it again just brings it forward")
        try XCTUnwrap(button("Open System Settings", in: w.contentView)).performClick(nil)
        XCTAssertEqual(Calls.opened.first?.absoluteString.contains("Privacy_ScreenCapture"), true)
        try XCTUnwrap(button("Quit", in: w.contentView)).performClick(nil)
        XCTAssertEqual(Calls.terminated, 1)
        w.close()
    }

    @MainActor func testANewBuildClearsTheOldPermissionsAndMacOSAsksAgain() {
        TestEnv.defaults.removeObject(forKey: "build")
        defer { TestEnv.defaults.removeObject(forKey: "build") }
        Prefs.shared.askedForScreenRecording = true
        Permissions.forgetOldBuild("first")
        Permissions.forgetOldBuild("first")
        XCTAssertEqual(Calls.permissionResets, 0, "a first run, and the same build again, keep what macOS gave")
        Permissions.forgetOldBuild("second")
        XCTAssertEqual(Calls.permissionResets, 1)
        XCTAssertFalse(Prefs.shared.askedForScreenRecording, "so macOS's own prompt asks again")
        Permissions.forgetOldBuild(nil)
        XCTAssertEqual(Calls.permissionResets, 1, "an unsigned build changes nothing")
        XCTAssertNotNil(Permissions.thisBuild, "the test runner is signed too")
    }

    @MainActor func testWhenTheFirstSettingsLinkFailsTheOlderOneIsTried() {
        var tried: [URL] = []
        Outside.open = { tried.append($0); return tried.count > 1 }
        Permissions.openScreenRecordingSettings()
        XCTAssertEqual(tried.count, 2)
        Permissions.openMicrophoneSettings()
        XCTAssertTrue(tried.last?.absoluteString.contains("Privacy_Microphone") == true)
    }

    @MainActor func testMicrophoneAccessIsAskedForOnlyWhenNeeded() {
        var answers: [Bool] = []
        TestEnv.micStatus = .authorized
        Permissions.requestMicrophone { answers.append($0) }
        TestEnv.micStatus = .denied
        Permissions.requestMicrophone { answers.append($0) }
        XCTAssertTrue(waitUntil { answers.count == 2 })
        XCTAssertEqual(Calls.micRequests, 0)
        TestEnv.micStatus = .notDetermined
        TestEnv.micAnswer = false
        Permissions.requestMicrophone { answers.append($0) }
        XCTAssertTrue(waitUntil { answers.count == 3 })
        XCTAssertEqual(answers, [true, false, false])
        XCTAssertEqual(Calls.micRequests, 1)
        XCTAssertEqual(Permissions.microphoneStatus, .notDetermined)
        XCTAssertTrue(Permissions.hasScreenRecording)
        XCTAssertFalse(Permissions.requestScreenRecording())
    }
}

/// Launching, reopening, quitting, sniptoolsmac:// links and handing focus back.
final class AppLifecycleTests: SnipToolsMacTestCase {
    @MainActor func testLaunchSetsUpTheMenuBarIconMenusAndShortcut() {
        launchAppOnce()
        AppDelegate.applyShortcut()
        let icon = StatusItemController.shared.item?.button?.image
        XCTAssertEqual(icon?.isTemplate, true, "the menu bar tints SnipToolsMac's mark")
        XCTAssertNotNil(icon?.cgImage(forProposedRect: nil, context: nil, hints: nil), "the mark draws")
        XCTAssertEqual(NSApp.mainMenu?.items.count, 5)
        pressHotKey()
        XCTAssertTrue(waitUntil { SnipController.shared.session != nil }, "the shortcut works right away")
    }

    @MainActor func testLaunchingWithoutPermissionShowsTheWelcomeWindow() {
        launchAppOnce()
        let icon = StatusItemController.shared.item
        TestEnv.hasPermission = false
        AppDelegate().applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        XCTAssertEqual(Calls.screenRequests, 1, "first run: macOS asks")
        AppDelegate().applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        XCTAssertNotNil(window(titled: "SnipToolsMac"), "later runs show the window instead")
        XCTAssertEqual(Calls.screenRequests, 1)
        XCTAssertTrue(StatusItemController.shared.item === icon, "launching again doesn't add a second icon")
    }

    @MainActor func testOpeningSnipToolsMacAgainShowsSettings() {
        let d = launchAppOnce()
        XCTAssertFalse(d.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        XCTAssertNotNil(window(titled: "SnipToolsMac Settings"))
    }

    @MainActor func testQuittingKeepsAPendingSnipOnTheClipboardAndFinishesARecording() throws {
        let d = launchAppOnce()
        let fake = try useFakeRecorder()
        armRecording()
        XCTAssertTrue(startRecording(fake))
        Clipboard.shared.copy(image: image(width: 30, height: 20))
        d.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        XCTAssertNotNil(TestEnv.pasteboard.data(forType: .png), "the picture is still pasteable after SnipToolsMac quits")
        XCTAssertEqual(fake.calls.last, "stop")
    }

    @MainActor func testSnipToolsMacLinksRunCommands() throws {
        URLCommands.handle(URL(string: "sniptoolsmac://capture?kind=image&tool=color")!)
        XCTAssertTrue(waitUntil { SnipController.shared.session?.tool == .color })
        SnipController.shared.session?.cancel()
        URLCommands.handle(URL(string: "sniptoolsmac://snip?tool=window")!)
        XCTAssertTrue(waitUntil { SnipController.shared.session?.tool == .window })
        SnipController.shared.session?.cancel()
        URLCommands.handle(URL(string: "sniptoolsmac://record")!)
        XCTAssertTrue(waitUntil { SnipController.shared.session?.kind == .video })
        SnipController.shared.session?.cancel()
        URLCommands.handle(URL(string: "https://example.com")!)
        URLCommands.handle(URL(string: "sniptoolsmac://nonsense")!)
        XCTAssertTrue(waitForLog("unknown URL sniptoolsmac://nonsense"))

        TestEnv.loginItem.status = .enabled
        let quits = Calls.terminated
        URLCommands.handle(URL(string: "sniptoolsmac://uninstall")!)
        XCTAssertEqual(TestEnv.loginItem.status, .notRegistered, "no longer opens at login")
        XCTAssertEqual(Calls.terminated, quits + 1, "and quits")

        let d = launchAppOnce()
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kInternetEventClass), eventID: AEEventID(kAEGetURL),
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "sniptoolsmac://settings"), forKeyword: keyDirectObject)
        d.handleURL(event, reply: NSAppleEventDescriptor.null())
        XCTAssertNotNil(window(titled: "SnipToolsMac Settings"))
        d.handleURL(NSAppleEventDescriptor.null(), reply: NSAppleEventDescriptor.null())
    }

    @MainActor func testClosingTheLastWindowHandsFocusBackAndHidesTheDockIcon() throws {
        let previous = try XCTUnwrap(TestEnv.previousApp)
        let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 300, height: 200), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        AppActivation.bringToFront(w)
        XCTAssertEqual(NSApp.activationPolicy(), .regular)
        XCTAssertTrue(w.isVisible)
        w.orderOut(nil)
        AppActivation.windowClosed(w)
        XCTAssertTrue(waitUntil { NSApp.activationPolicy() == .accessory })

        AppActivation.returnFocus()
        XCTAssertEqual(Calls.activated.last, previous)
        XCTAssertFalse(AppActivation.activate(nil))
        AppActivation.previousApp = nil
        AppActivation.returnFocus()
        XCTAssertTrue(waitUntil { NSApp.isHidden }, "with nowhere to go, SnipToolsMac just steps aside")
        NSApp.unhide(nil)
    }

    @MainActor func testSnipToolsMacFollowsWhichAppTheUserIsIn() throws {
        let previous = try XCTUnwrap(TestEnv.previousApp)
        AppActivation.startTracking()
        AppActivation.startTracking()
        AppActivation.previousApp = nil
        let center = NSWorkspace.shared.notificationCenter
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                    userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current])
        spin(0.1)
        XCTAssertNil(AppActivation.previousApp, "SnipToolsMac itself doesn't count")
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                    userInfo: [NSWorkspace.applicationUserInfoKey: previous])
        XCTAssertTrue(waitUntil { AppActivation.previousApp == previous })
    }

    @MainActor func testHomebrewsCopyPutsALinkToItselfInApplications() {
        let link = ApplicationsLink.path
        let homebrew = "/opt/homebrew/Cellar/sniptoolsmac/1.0.1/SnipToolsMac.app"
        let newest = PathEntry.link(to: "/opt/homebrew/opt/sniptoolsmac/SnipToolsMac.app")
        ApplicationsLink.update(for: homebrew)
        XCTAssertEqual(TestEnv.files[link], newest, "through Homebrew's opt folder, so it outlives upgrades")
        ApplicationsLink.update(for: homebrew)
        XCTAssertEqual(Calls.links.count, 1, "a link that's already right stays as it is")

        TestEnv.files[link] = PathEntry.link(to: "/usr/local/opt/sniptoolsmac/SnipToolsMac.app")
        ApplicationsLink.update(for: homebrew)
        XCTAssertEqual(TestEnv.files[link], newest, "an old link is replaced")

        TestEnv.files[link] = PathEntry.other
        ApplicationsLink.update(for: homebrew)
        XCTAssertEqual(TestEnv.files[link], PathEntry.other, "a copy from ./install.sh stays")

        TestEnv.files = [:]
        ApplicationsLink.update(for: link)
        XCTAssertNil(TestEnv.files[link], "./install.sh's own copy needs no link")

        TestEnv.linkFailure = CocoaError(.fileWriteNoPermission)
        ApplicationsLink.update(for: homebrew)
        XCTAssertNil(TestEnv.files[link], "when it isn't allowed to, it just carries on")
    }
}
