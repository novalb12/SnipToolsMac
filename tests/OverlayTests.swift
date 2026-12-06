import AppKit
import Carbon.HIToolbox
import XCTest
@testable import SnipToolsMac

/// The snipping overlay itself: the toolbar, keyboard shortcuts, cancelling, the last-used mode.
final class OverlayTests: SnipToolsMacTestCase {
    @MainActor func testTheOverlayKeepsOneWayOfFollowingThePointer() throws {
        _ = try XCTUnwrap(openOverlay())
        let view = try XCTUnwrap(views(OverlayView.self, in: overlayPanels().first?.contentView).first)
        view.updateTrackingAreas()
        view.updateTrackingAreas()
        let mine = view.trackingAreas.filter { $0.owner === view }
        XCTAssertEqual(mine.count, 1, "refreshing replaces the tracking area")
        XCTAssertTrue(mine[0].options.isSuperset(of: [.mouseMoved, .cursorUpdate, .inVisibleRect]))
    }

    @MainActor func testTheShortcutOpensTheLastUsedModeAndPressingItAgainCloses() throws {
        Prefs.shared.lastKind = .image
        Prefs.shared.lastImageTool = .freeform
        SnipController.shared.shortcutPressed()
        XCTAssertTrue(waitUntil { !overlayPanels().isEmpty })
        let session = try XCTUnwrap(SnipController.shared.session)
        XCTAssertEqual(session.kind, .image)
        XCTAssertEqual(session.tool, .freeform)
        XCTAssertEqual(overlayPanels().count, NSScreen.screens.count, "one overlay per display")

        SnipController.shared.shortcutPressed()
        XCTAssertTrue(session.isFinished)
        XCTAssertNil(SnipController.shared.session)
    }

    @MainActor func testLetterKeysSwitchToolsAndAreRemembered() throws {
        let session = try XCTUnwrap(openOverlay())
        let panel = try XCTUnwrap(mainPanel())
        let keys: [(Int, String, CaptureTool)] = [
            (kVK_ANSI_W, "w", .window), (kVK_ANSI_F, "f", .fullscreen), (kVK_ANSI_E, "e", .freeform),
            (kVK_ANSI_T, "t", .text), (kVK_ANSI_C, "c", .color), (kVK_ANSI_R, "r", .rectangle),
        ]
        for (code, ch, tool) in keys {
            panel.sendEvent(key(code, ch, window: panel))
            XCTAssertEqual(session.tool, tool)
            XCTAssertEqual(Prefs.shared.lastImageTool, tool)
            let selected = views(ToolButton.self, in: toolbar()).filter(\.isSelectedTool).compactMap(\.identifier?.rawValue)
            XCTAssertTrue(selected.contains(tool.rawValue))
        }
        XCTAssertFalse(session.keyDown(key(kVK_ANSI_R, "r", .command)), "⌘ shortcuts are left alone")
        XCTAssertFalse(session.keyDown(key(kVK_ANSI_Z, "z")), "other letters are left alone")
    }

    @MainActor func testVSwitchesBetweenPictureAndVideo() throws {
        Prefs.shared.lastVideoTool = .fullscreen
        let session = try XCTUnwrap(openOverlay(.image, .text))
        let panel = try XCTUnwrap(mainPanel())
        panel.sendEvent(key(kVK_ANSI_V, "v", window: panel))
        XCTAssertEqual(session.kind, .video)
        XCTAssertEqual(session.tool, .fullscreen)
        XCTAssertEqual(Prefs.shared.lastKind, .video)
        let textButton = try XCTUnwrap(views(ToolButton.self, in: toolbar()).first { $0.identifier?.rawValue == "text" })
        XCTAssertFalse(textButton.isEnabled, "the text extractor has no video version")
        session.select(tool: .color)
        XCTAssertEqual(session.tool, .fullscreen, "image-only tools can't be picked in video mode")

        panel.sendEvent(key(kVK_ANSI_V, "v", window: panel))
        XCTAssertEqual(session.kind, .image)
        XCTAssertEqual(session.tool, .text)
        XCTAssertEqual(session.busyMessage, "Preparing…", "the screen is frozen again")
        XCTAssertTrue(overlayTexts(panel).contains("Preparing…"))
        XCTAssertTrue(waitUntil { session.busyMessage == nil })
        XCTAssertNotNil(session.loupeSample(surface: 0), "a fresh picture of the screen is back")
    }

    @MainActor func testToolbarButtonsSwitchToolsAndKindAndClose() throws {
        let session = try XCTUnwrap(openOverlay())
        let bar = try XCTUnwrap(toolbar())
        try XCTUnwrap(button("Window (W)", in: bar)).performClick(nil)
        XCTAssertEqual(session.tool, .window)
        try XCTUnwrap(button("Record (video)", in: bar)).performClick(nil)
        XCTAssertEqual(session.kind, .video)
        try XCTUnwrap(button("Snip (image)", in: bar)).performClick(nil)
        XCTAssertEqual(session.kind, .image)
        XCTAssertTrue(waitUntil { session.busyMessage == nil })
        try XCTUnwrap(button("Close (Esc)", in: bar)).performClick(nil)
        XCTAssertTrue(session.isFinished)
        XCTAssertNil(clipboardImageSize(), "closing copies nothing")
    }

    @MainActor func testClicksOnTheToolbarDontStartASelection() throws {
        let session = try XCTUnwrap(openOverlay())
        let bar = try XCTUnwrap(toolbar())
        let w = try XCTUnwrap(bar.window)
        let edge = w.convertPoint(toScreen: bar.convert(NSPoint(x: 2, y: bar.bounds.midY), to: nil))
        drag(w, from: edge, to: CGPoint(x: edge.x + 200, y: edge.y - 200))
        bar.mouseDown(with: mouse(.leftMouseDown, edge, in: w))
        bar.mouseDragged(with: mouse(.leftMouseDragged, edge, in: w))
        bar.mouseUp(with: mouse(.leftMouseUp, edge, in: w))
        XCTAssertNil(session.dragStart)
        XCTAssertFalse(session.isFinished)
        XCTAssertTrue(bar.acceptsFirstMouse(for: nil))
        bar.resetCursorRects()
    }

    @MainActor func testEscapeOrARightClickCancels() throws {
        var session = try XCTUnwrap(openOverlay())
        var panel = try XCTUnwrap(mainPanel())
        panel.sendEvent(key(kVK_Escape, "\u{1b}", window: panel))
        XCTAssertTrue(session.isFinished)

        session = try XCTUnwrap(openOverlay())
        panel = try XCTUnwrap(mainPanel())
        panel.sendEvent(mouse(.rightMouseDown, screenPoint(300, 300), in: panel))
        XCTAssertTrue(session.isFinished)
        XCTAssertNil(clipboardImageSize())
    }

    @MainActor func testChangingDisplaysClosesTheOverlay() throws {
        let session = try XCTUnwrap(openOverlay())
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        XCTAssertTrue(waitUntil { session.isFinished })
    }

    @MainActor func testSwitchingToAnotherAppClosesTheOverlay() throws {
        let session = try XCTUnwrap(openOverlay())
        spin(0.6)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertTrue(waitUntil { session.isFinished })
    }

    @MainActor func testOnlyOneOverlayAtATimeAndNoneWhileRecording() throws {
        let first = try XCTUnwrap(openOverlay())
        SnipController.shared.start(kind: .image, tool: .color)
        spin(0.2)
        XCTAssertTrue(SnipController.shared.session === first)
        first.cancel()

        armRecording()
        SnipController.shared.start()
        spin(0.2)
        XCTAssertNil(SnipController.shared.session)
    }

    @MainActor func testWhileBusyTheOverlayIgnoresInput() throws {
        let session = try XCTUnwrap(openOverlay(.image, .text))
        let panel = try XCTUnwrap(mainPanel())
        drag(panel, from: screenPoint(100, 400), to: screenPoint(500, 500))
        XCTAssertEqual(session.busyMessage, "Reading text…")
        session.select(tool: .window)
        session.select(kind: .video)
        session.mouseDown(at: screenPoint(10, 10), surface: 0)
        XCTAssertFalse(session.keyDown(key(kVK_ANSI_W, "w")))
        XCTAssertEqual(session.tool, .text)
        XCTAssertEqual(session.kind, .image)
        XCTAssertTrue(waitUntil(15) { session.isFinished })
    }

    @MainActor func testOurOwnWindowsAreKeptOutOfSnips() throws {
        let session = try XCTUnwrap(openOverlay())
        XCTAssertEqual(session.panelWindowNumbers.count, NSScreen.screens.count)
        let excluded = try XCTUnwrap(ScreenGrabber.shared.excludedWindowNumbers)()
        XCTAssertTrue(session.panelWindowNumbers.isSubset(of: excluded))
    }

    @MainActor func testTheOverlayLooksAndBehavesLikePartOfTheScreen() throws {
        _ = try XCTUnwrap(openOverlay())
        let panel = try XCTUnwrap(mainPanel())
        let view = try XCTUnwrap(views(OverlayView.self, in: panel.contentView).first)
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(view.acceptsFirstMouse(for: nil))
        XCTAssertFalse(view.isFlipped)
        view.cursorUpdate(with: mouse(.mouseMoved, screenPoint(5, 5), in: panel))
        XCTAssertEqual(NSCursor.current, NSCursor.crosshair)
        view.resetCursorRects()
        view.scrollWheel(with: NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                                        wheel1: 5, wheel2: 0, wheel3: 0)!)!)
        let button = try XCTUnwrap(views(ToolButton.self, in: toolbar()).first { !$0.isSelectedTool })
        let idle = button.layer?.backgroundColor
        button.mouseEntered(with: enterExit(.mouseEntered))
        XCTAssertNotEqual(button.layer?.backgroundColor, idle, "buttons light up under the pointer")
        button.mouseExited(with: enterExit(.mouseExited))
        XCTAssertEqual(button.layer?.backgroundColor, idle)
        XCTAssertTrue(button.acceptsFirstMouse(for: nil))
        button.resetCursorRects()
    }

    @MainActor func testViewsAreMadeInCodeNotLoadedFromInterfaceFiles() {
        let coder = NSCoder()
        XCTAssertNil(ToolButton(coder: coder))
        XCTAssertNil(CaptureToolbar(coder: coder))
        XCTAssertNil(OverlayView(coder: coder))
        XCTAssertNil(LoupeLayer(coder: coder))
        XCTAssertNil(EditorCommandBar(coder: coder))
        XCTAssertNil(ToolOptionsViewController(coder: coder))
        XCTAssertNil(CanvasView(coder: coder))
        XCTAssertNil(EditorWindowController(coder: coder))
        XCTAssertNil(FlashHUD(coder: coder))
        XCTAssertNil(ToastView(coder: coder))
        XCTAssertNil(RegionFrameView(coder: coder))
        XCTAssertNil(PlayerWindowController(coder: coder))
        XCTAssertNil(ShortcutRecorderButton(coder: coder))
    }
}

final class ColorPickerTests: SnipToolsMacTestCase {
    @MainActor private func pickCenter() throws -> CaptureSession {
        let session = try XCTUnwrap(openOverlay(.image, .color))
        let panel = try XCTUnwrap(mainPanel())
        let f = NSScreen.screens[0].frame
        let center = screenPoint(f.width / 2, f.height / 2)
        panel.sendEvent(mouse(.mouseMoved, center, in: panel))
        click(panel, at: center)
        return session
    }

    @MainActor func testClickingCopiesTheColorAsHexAndThePopupShowsTheOtherFormats() throws {
        let session = try XCTUnwrap(openOverlay(.image, .color))
        let panel = try XCTUnwrap(mainPanel())
        let f = NSScreen.screens[0].frame
        let center = screenPoint(f.width / 2, f.height / 2)
        panel.sendEvent(mouse(.mouseMoved, center, in: panel))
        XCTAssertTrue(overlayTexts(panel).contains("#FFFFFF"), "the loupe shows the color under the pointer")
        click(panel, at: center)

        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(TestEnv.pasteboard.string(forType: .string), "#FFFFFF")
        XCTAssertTrue(waitUntil { toastPanel != nil })
        XCTAssertTrue(toastTexts().contains("Color copied: #FFFFFF"))
        XCTAssertTrue(toastTexts().contains("rgb(255, 255, 255)   hsl(0, 0%, 100%)"))
    }

    @MainActor func testTheColorFormatSettingIsUsed() throws {
        Prefs.shared.colorFormat = .rgb
        _ = try pickCenter()
        XCTAssertEqual(TestEnv.pasteboard.string(forType: .string), "rgb(255, 255, 255)")
        Prefs.shared.colorFormat = .hsl
        _ = try pickCenter()
        XCTAssertEqual(TestEnv.pasteboard.string(forType: .string), "hsl(0, 0%, 100%)")
    }

    @MainActor func testArrowKeysNudgeThePointerByOnePointOrTenWithShift() throws {
        let session = try XCTUnwrap(openOverlay(.image, .color))
        let panel = try XCTUnwrap(mainPanel())
        session.mouseMoved(to: screenPoint(500, 400))
        panel.sendEvent(key(kVK_RightArrow, "", window: panel))
        XCTAssertEqual(session.mouse, screenPoint(501, 400))
        panel.sendEvent(key(kVK_DownArrow, "", .shift, window: panel))
        XCTAssertEqual(session.mouse, screenPoint(501, 410))
        panel.sendEvent(key(kVK_LeftArrow, "", window: panel))
        panel.sendEvent(key(kVK_UpArrow, "", window: panel))
        XCTAssertEqual(session.mouse, screenPoint(500, 409))
        XCTAssertEqual(Calls.mouseMoves.last, CGPoint(x: 500, y: 409), "the real pointer follows")

        panel.sendEvent(key(kVK_Return, "\r", window: panel))
        XCTAssertTrue(session.isFinished, "Return picks the color")
        XCTAssertNotNil(TestEnv.pasteboard.string(forType: .string))
    }

    @MainActor func testTheLoupeKeepsItsSizeAtTheEdgesOfTheScreen() throws {
        let session = try XCTUnwrap(openOverlay(.image, .color))
        let f = NSScreen.screens[0].frame
        for p in [screenPoint(0, 0), screenPoint(f.width - 1, f.height - 1), screenPoint(f.width - 1, 0)] {
            session.mouseMoved(to: p)
            let sample = try XCTUnwrap(session.loupeSample(surface: 0))
            XCTAssertEqual(sample.pixels?.width, LoupeLayer.cells)
            XCTAssertEqual(sample.pixels?.height, LoupeLayer.cells)
        }
        XCTAssertNil(session.loupeSample(surface: 99))
        XCTAssertEqual(session.pixelSize(of: .zero, surface: 99).width, 0)
        let copy = LoupeLayer(layer: LoupeLayer())
        XCTAssertEqual(copy.preferredSize, LoupeLayer().preferredSize, "Core Animation can copy the loupe")
    }
}

final class TextExtractorTests: SnipToolsMacTestCase {
    /// Drags over the white card of the synthetic screen, where its four lines of text are.
    @MainActor private func dragOverTheText() throws -> CaptureSession {
        let session = try XCTUnwrap(openOverlay(.image, .text))
        let panel = try XCTUnwrap(mainPanel())
        let f = NSScreen.screens[0].frame
        drag(panel, from: screenPoint(f.width * 0.1 + 6, f.height * 0.12 + 6),
             to: screenPoint(f.width * 0.9 - 6, f.height * 0.88 - 6))
        XCTAssertEqual(session.busyMessage, "Reading text…")
        XCTAssertTrue(overlayTexts(panel).contains("Reading text…"))
        XCTAssertTrue(waitUntil(20) { session.isFinished })
        return session
    }

    @MainActor func testDraggingOverTextCopiesTheText() throws {
        _ = try dragOverTheText()
        let text = try XCTUnwrap(TestEnv.pasteboard.string(forType: .string))
        XCTAssertTrue(text.contains("Invoice"))
        XCTAssertTrue(text.contains("noreply@example.com"))
        XCTAssertGreaterThanOrEqual(text.split(separator: "\n").count, 4)
        XCTAssertTrue(waitUntil { toastPanel != nil })
        XCTAssertTrue(toastTexts().contains("Text copied to clipboard"))
        XCTAssertTrue(toastTexts().contains { $0.contains(" lines · Click to select text") })
    }

    @MainActor func testTheRemoveLineBreaksSettingJoinsTheLines() throws {
        Prefs.shared.textRemoveLineBreaks = true
        _ = try dragOverTheText()
        let text = try XCTUnwrap(TestEnv.pasteboard.string(forType: .string))
        XCTAssertFalse(text.contains("\n"))
        XCTAssertTrue(toastTexts().contains { $0.hasPrefix("1 line ·") })
    }

    @MainActor func testClickingTheTextPopupOpensTheSnipReadyToSelectText() throws {
        _ = try dragOverTheText()
        XCTAssertTrue(waitUntil { toastPanel != nil })
        clickToast()
        let w = try XCTUnwrap(waitForWindow(EditorWindowController.self))
        XCTAssertEqual((w.windowController as? EditorWindowController)?.currentTool, .textActions)
    }

    @MainActor func testWhereThereIsNoTextThePopupOffersTheSnipInstead() throws {
        let session = try XCTUnwrap(openOverlay(.image, .text))
        let panel = try XCTUnwrap(mainPanel())
        let f = NSScreen.screens[0].frame
        drag(panel, from: screenPoint(10, f.height * 0.9 + 4), to: screenPoint(f.width * 0.08, f.height - 10))
        XCTAssertTrue(waitUntil(20) { session.isFinished })
        XCTAssertNil(TestEnv.pasteboard.string(forType: .string))
        XCTAssertTrue(waitUntil { toastPanel != nil })
        XCTAssertTrue(toastTexts().contains("No text found"))
        clickToast()
        XCTAssertNotNil(waitForWindow(EditorWindowController.self))
    }
}
