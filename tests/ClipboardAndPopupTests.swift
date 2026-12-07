import AppKit
import XCTest
@testable import SnipToolsMac

/// What other apps get when they paste.
final class ClipboardTests: SnipToolsMacTestCase {
    @MainActor func testImagesPasteAsPNGOrTIFF() throws {
        Clipboard.shared.copy(image: image(width: 40, height: 30))
        XCTAssertEqual(NSBitmapImageRep(data: try XCTUnwrap(TestEnv.pasteboard.data(forType: .png)))?.pixelsWide, 40)
        XCTAssertEqual(NSBitmapImageRep(data: try XCTUnwrap(TestEnv.pasteboard.data(forType: .tiff)))?.pixelsHigh, 30)
    }

    @MainActor func testTextAndFilesPaste() {
        Clipboard.shared.copy(text: "hello")
        XCTAssertEqual(TestEnv.pasteboard.string(forType: .string), "hello")
        let url = TestEnv.scratch.appendingPathComponent("clip.mp4")
        Clipboard.shared.copy(fileURL: url)
        XCTAssertEqual(clipboardURL(), url)
    }

    @MainActor func testAPendingImageIsWrittenOutBeforeSnipToolsMacQuits() throws {
        Clipboard.shared.copy(image: image(width: 40, height: 30))
        Clipboard.shared.flushPromises()
        Clipboard.shared.flushPromises()
        XCTAssertEqual(NSBitmapImageRep(data: try XCTUnwrap(TestEnv.pasteboard.data(forType: .png)))?.pixelsWide, 40)
    }

    @MainActor func testQuittingNeverOverwritesWhatAnotherAppCopiedSince() {
        Clipboard.shared.copy(image: image(width: 40, height: 30))
        TestEnv.pasteboard.clearContents()
        TestEnv.pasteboard.setString("from another app", forType: .string)
        spin(0.1)
        Clipboard.shared.flushPromises()
        XCTAssertEqual(TestEnv.pasteboard.string(forType: .string), "from another app")
    }

    @MainActor func testCopyingTheSameSnipAgainLeavesTheClipboardAlone() {
        let snip = image(width: 40, height: 30)
        Clipboard.shared.copy(image: snip)
        let count = TestEnv.pasteboard.changeCount
        Clipboard.shared.copy(image: snip)
        XCTAssertEqual(TestEnv.pasteboard.changeCount, count)
        Clipboard.shared.copy(text: "something else")
        Clipboard.shared.copy(image: snip)
        XCTAssertNotNil(TestEnv.pasteboard.data(forType: .png), "once something else was copied, it goes back on")
    }

    /// macOS's clipboard history skips promises, so with the setting on the finished PNG replaces it.
    @MainActor func testTheClipboardHistorySettingSwapsThePromiseForTheFinishedPNG() {
        Clipboard.shared.copy(image: image(width: 40, height: 30))
        let promised = TestEnv.pasteboard.changeCount
        Clipboard.shared.keepInHistory()
        spin(0.3)
        XCTAssertEqual(TestEnv.pasteboard.changeCount, promised, "off by default: the promise stays")

        Prefs.shared.snipsInClipboardHistory = true
        Clipboard.shared.keepInHistory()
        Clipboard.shared.keepInHistory()   // already under way
        XCTAssertTrue(waitUntil { TestEnv.pasteboard.changeCount == promised + 1 }, "the finished PNG replaces the promise")
        Clipboard.shared.flushPromises()
        XCTAssertEqual(TestEnv.pasteboard.changeCount, promised + 1, "no promise is left to finish")
        XCTAssertEqual(clipboardImageSize(), CGSize(width: 40, height: 30))
    }

    @MainActor func testTheFinishedPNGNeverReplacesWhatWasCopiedMeanwhile() {
        Prefs.shared.snipsInClipboardHistory = true
        Clipboard.shared.copy(image: image(width: 40, height: 30))
        Clipboard.shared.keepInHistory()
        Clipboard.shared.copy(text: "copied meanwhile")
        spin(0.3)
        XCTAssertEqual(TestEnv.pasteboard.string(forType: .string), "copied meanwhile")
    }
}

/// The pop-up in the corner after a snip.
final class PopupTests: SnipToolsMacTestCase {
    @MainActor private func show(_ content: ToastController.Content) throws -> (ToastPanel, ToastView) {
        ToastController.shared.show(content, on: NSScreen.screens[0])
        let panel = try XCTUnwrap(toastPanel)
        return (panel, try XCTUnwrap(panel.contentView as? ToastView))
    }

    @MainActor func testThePopupShowsTheSnipAndNeverTakesFocus() throws {
        var clicks = 0
        let (panel, view) = try show(.init(title: "Snip copied to clipboard", subtitle: "Click here",
                                           image: image(width: 600, height: 400), onClick: { clicks += 1 }))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(view.acceptsFirstMouse(for: nil))
        XCTAssertFalse(view.acceptsFirstResponder)
        XCTAssertEqual(ToastController.shared.windowNumbers, [CGWindowID(panel.windowNumber)])
        XCTAssertTrue(NSScreen.screens[0].visibleFrame.contains(panel.frame.insetBy(dx: 1, dy: 1)) || panel.frame.maxX > 0)
        XCTAssertTrue(waitUntil { NSScreen.screens[0].visibleFrame.contains(panel.frame) }, "slides into the corner")
        clickToast()
        XCTAssertEqual(clicks, 1)
        XCTAssertTrue(waitUntil { toastPanel == nil })
        XCTAssertTrue(ToastController.shared.windowNumbers.isEmpty)
    }

    @MainActor func testTextAndColorPopups() throws {
        _ = try show(.init(title: "Text copied to clipboard", subtitle: "2 lines", text: "first\nsecond"))
        XCTAssertTrue(toastTexts().contains("first\nsecond"))
        let (_, view) = try show(.init(title: "Color copied: #FF0000", subtitle: "rgb(255, 0, 0)", swatch: .red))
        XCTAssertTrue(views(NSView.self, in: view).contains { $0.layer?.backgroundColor == NSColor.red.cgColor })
        XCTAssertEqual(NSApp.windows.filter { $0 is ToastPanel && $0.isVisible }.count, 1, "a new pop-up replaces the old one")
        _ = try show(.init(title: "Couldn't take the snip", subtitle: "Boom"))
        XCTAssertTrue(toastTexts().contains("Boom"))
    }

    @MainActor func testTheCloseButton() throws {
        let (_, view) = try show(.init(title: "Snip copied to clipboard", subtitle: "", image: image(width: 60, height: 40)))
        try XCTUnwrap(views(NSButton.self, in: view).first).performClick(nil)
        XCTAssertTrue(waitUntil { toastPanel == nil })
    }

    @MainActor func testHoveringKeepsThePopupUpAndItHidesByItselfLater() throws {
        Prefs.shared.toastSeconds = 2
        let (_, view) = try show(.init(title: "Snip copied to clipboard", subtitle: "", image: image(width: 60, height: 40)))
        view.mouseEntered(with: enterExit(.mouseEntered))
        spin(2.4)
        XCTAssertNotNil(toastPanel, "paused while the pointer is over it")
        view.mouseExited(with: enterExit(.mouseExited))
        XCTAssertTrue(waitUntil(3) { toastPanel == nil })
    }

    @MainActor func testDraggingThePopupDragsTheSnipIntoOtherApps() throws {
        var clicks = 0
        let (panel, view) = try show(.init(title: "Snip copied to clipboard", subtitle: "",
                                           image: image(width: 600, height: 400), onClick: { clicks += 1 }))
        let start = panel.convertPoint(toScreen: NSPoint(x: view.bounds.midX, y: view.bounds.midY))
        view.mouseDown(with: mouse(.leftMouseDown, start, in: panel))
        view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: start.x + 2, y: start.y), in: panel))
        XCTAssertTrue(Calls.dragged.isEmpty, "a small wobble isn't a drag")
        view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: start.x + 30, y: start.y), in: panel))
        view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: start.x + 60, y: start.y), in: panel))
        view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: start.x + 60, y: start.y), in: panel))
        XCTAssertEqual(Calls.dragged.count, 1)
        let url = try XCTUnwrap(Calls.dragged.first?.item as? URL)
        XCTAssertEqual(NSBitmapImageRep(data: try Data(contentsOf: url))?.pixelsWide, 600)
        XCTAssertEqual(clicks, 0, "a drag isn't a click")
        XCTAssertEqual(view.draggingSession(fakeDraggingSession(), sourceOperationMaskFor: .outsideApplication), .copy)

        view.draggingSession(fakeDraggingSession(), endedAt: .zero, operation: [])
        XCTAssertNotNil(toastPanel, "a cancelled drag leaves it up")
        view.draggingSession(fakeDraggingSession(), endedAt: .zero, operation: .copy)
        XCTAssertTrue(waitUntil { toastPanel == nil }, "a finished drag closes it")
    }

    @MainActor func testOnlyImagesCanBeDragged() throws {
        let (panel, view) = try show(.init(title: "Text copied to clipboard", subtitle: "", text: "hi"))
        let start = panel.convertPoint(toScreen: NSPoint(x: view.bounds.midX, y: view.bounds.midY))
        view.mouseDown(with: mouse(.leftMouseDown, start, in: panel))
        view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: start.x + 60, y: start.y), in: panel))
        view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: start.x + 600, y: start.y), in: panel))
        XCTAssertTrue(Calls.dragged.isEmpty)
        XCTAssertNotNil(toastPanel, "releasing outside the pop-up isn't a click")
    }
}

/// The developer harness (sniptoolsmac://debug/…), used to check the UI on a real Mac. Off unless enabled.
final class DebugHarnessTests: SnipToolsMacTestCase {
    @MainActor func testDebugLinksAreIgnoredUnlessSwitchedOn() {
        TestEnv.defaults.set(false, forKey: "debugCommands")
        DebugCommands.handle(URL(string: "sniptoolsmac://debug/settings")!)
        spin(0.4)
        XCTAssertNil(window(titled: "SnipToolsMac Settings"))
        XCTAssertTrue(waitForLog("debug command ignored (debugCommands is off)"))
    }

    @MainActor func testTheSamplePopUpOpensTheEditorWhenClicked() {
        DebugCommands.handle(URL(string: "sniptoolsmac://debug/toast")!)
        XCTAssertTrue(waitUntil { toastPanel != nil })
        clickToast()
        XCTAssertTrue(waitUntil { visibleWindow(EditorWindowController.self) != nil })
    }

    @MainActor func testDebugRunsPutTheClipboardBackAsItWas() {
        launchAppOnce()
        let custom = NSPasteboard.PasteboardType("app.sniptoolsmac.custom")
        let item = NSPasteboardItem()
        item.setString("copied before", forType: .string)
        item.setData(Data([1, 2, 3]), forType: custom)
        TestEnv.pasteboard.clearContents()
        TestEnv.pasteboard.writeObjects([item])
        for (command, logLine) in [("flow?tool=rectangle", "flow rectangle:"), ("editorcopy", "editor copy&close:")] {
            let before = logText().components(separatedBy: logLine).count - 1
            let changes = TestEnv.pasteboard.changeCount
            DebugCommands.handle(URL(string: "sniptoolsmac://debug/" + command)!)
            XCTAssertTrue(waitForLog(logLine, count: before + 1, timeout: 40), command)
            XCTAssertTrue(waitUntil { TestEnv.pasteboard.string(forType: .string) == "copied before" }, command)
            XCTAssertEqual(TestEnv.pasteboard.data(forType: custom), Data([1, 2, 3]), command)
            XCTAssertGreaterThan(TestEnv.pasteboard.changeCount, changes + 1, "\(command) did copy in between")
        }
    }

    @MainActor func testEveryDebugCommandRuns() throws {
        launchAppOnce()
        let fake = try useFakeRecorder()
        let steps: [(String, String)] = [
            ("overlay?drag=100,100,300,200&hover=50,50", "debug shot failed"),
            ("flow?tool=rectangle", "flow rectangle:"),
            ("flow?tool=window", "flow window:"),
            ("videoreturn", "video return:"),
            ("menu", "debug menu: Freeform opened"),
            ("editorcopy", "editor copy&close:"),
            ("mode", "debug mode:"),
            ("editor?marks=1&tool=pen&flash=Hi", "debug editor window:"),
            ("toast", "debug shot failed"),
            ("settings", "debug shot failed"),
            ("recordbar", "debug shot failed"),
            ("ocr", "debug ocr ("),
            ("clipboard", "debug clipboard:"),
            ("windowcapture", "debug windowcapture"),
            ("record?seconds=1&pause=0.3", "debug record:"),
            ("nonsense", "unknown debug command /nonsense"),
        ]
        for (command, logLine) in steps {
            let before = logText().components(separatedBy: logLine).count - 1
            DebugCommands.handle(URL(string: "sniptoolsmac://debug/" + command)!)
            XCTAssertTrue(waitForLog(logLine, count: before + 1, timeout: 40), command + "\n" + logText().suffix(1500))
            spin(0.3)
        }
        DebugCommands.handle(URL(string: "sniptoolsmac://debug/close")!)
        XCTAssertTrue(waitUntil { visibleWindow(EditorWindowController.self) == nil })
        XCTAssertTrue(fake.calls.contains("pause"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fake.url.path), "the harness deletes its test recording")
        XCTAssertTrue(ScreenGrabber.fakeScreens, "the harness puts the fake-screen switch back as it was")
        XCTAssertEqual(StatusItemController.shared.item?.button?.window?.isVisible, true, "closing windows leaves the menu bar icon alone")
    }
}
