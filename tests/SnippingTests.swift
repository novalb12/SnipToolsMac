import AppKit
import Carbon.HIToolbox
import XCTest
@testable import SnipToolsMac

/// Rectangle, freeform, full screen and window snips: what lands on the clipboard and what the
/// pop-up says.
final class RectangleSnipTests: SnipToolsMacTestCase {
    @MainActor func testDraggingCopiesExactlyTheSelectedAreaAndShowsThePopup() throws {
        let session = try XCTUnwrap(openOverlay(.image, .rectangle))
        let panel = try XCTUnwrap(mainPanel())
        drag(panel, from: screenPoint(80, 120), to: screenPoint(560, 300))

        XCTAssertTrue(session.isFinished)
        XCTAssertNil(SnipController.shared.session)
        XCTAssertTrue(overlayPanels().isEmpty, "the overlay closes as soon as the mouse is released")
        XCTAssertEqual(clipboardImageSize(), expectedPixels(80, 120, 560, 300))
        XCTAssertTrue(waitUntil { toastPanel != nil })
        XCTAssertTrue(toastTexts().contains("Snip copied to clipboard"))
        XCTAssertTrue(toastTexts().contains("Click here to mark up and share"))
    }

    @MainActor func testANewSnipClosesTheEditorOfTheLastOne() throws {
        let first = try XCTUnwrap(openOverlay())
        drag(try XCTUnwrap(mainPanel()), from: screenPoint(80, 120), to: screenPoint(560, 300))
        XCTAssertTrue(first.isFinished)
        XCTAssertTrue(waitUntil { toastPanel != nil })
        clickToast()
        let editor = try XCTUnwrap(waitForWindow(EditorWindowController.self))
        let c = try XCTUnwrap(editor.windowController as? EditorWindowController)
        spin(0.1)
        c.select(tool: .pen)
        draw(on: canvas(of: c), line(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 120, y: 60)))
        spin(0.5)   // the edit is copied automatically

        let cancelled = try XCTUnwrap(openOverlay())
        cancelled.cancel()
        XCTAssertTrue(editor.isVisible, "cancelling a snip keeps the editor")

        let second = try XCTUnwrap(openOverlay())
        drag(try XCTUnwrap(mainPanel()), from: screenPoint(100, 100), to: screenPoint(300, 250))
        XCTAssertTrue(second.isFinished)
        XCTAssertTrue(waitUntil { !editor.isVisible }, "the new snip closes the old editor")
        XCTAssertEqual(clipboardImageSize(), expectedPixels(100, 100, 300, 250), "the old snip's edits don't land on top")
        XCTAssertTrue(waitUntil { toastTexts().contains("Snip copied to clipboard") })
    }

    @MainActor func testTheSelectionSizeShowsWhileDraggingUnlessItIsTurnedOff() throws {
        _ = try XCTUnwrap(openOverlay())
        let panel = try XCTUnwrap(mainPanel())
        panel.sendEvent(mouse(.leftMouseDown, screenPoint(100, 150), in: panel))
        panel.sendEvent(mouse(.leftMouseDragged, screenPoint(300, 250), in: panel))
        let size = expectedPixels(100, 150, 300, 250)
        XCTAssertTrue(overlayTexts(panel).contains("\(Int(size.width)) × \(Int(size.height))"))

        Prefs.shared.showSelectionSize = false
        panel.sendEvent(mouse(.leftMouseDragged, screenPoint(320, 260), in: panel))
        XCTAssertFalse(overlayTexts(panel).contains { $0.contains("×") })
    }

    @MainActor func testATinyDragIsIgnoredAndTheOverlayStaysOpen() throws {
        let session = try XCTUnwrap(openOverlay())
        let panel = try XCTUnwrap(mainPanel())
        drag(panel, from: screenPoint(200, 200), to: screenPoint(201, 201), steps: 1)
        XCTAssertFalse(session.isFinished)
        XCTAssertNil(session.selectionRect)
        XCTAssertNil(clipboardImageSize())
    }

    @MainActor func testHoldingShiftMakesASquare() throws {
        let session = try XCTUnwrap(openOverlay())
        let panel = try XCTUnwrap(mainPanel())
        panel.sendEvent(mouse(.leftMouseDown, screenPoint(100, 100), in: panel))
        panel.sendEvent(key(56, "", .shift, type: .flagsChanged, window: panel))
        panel.sendEvent(mouse(.leftMouseDragged, screenPoint(400, 250), in: panel, .shift))
        XCTAssertEqual(session.selectionRect?.size, CGSize(width: 150, height: 150))

        panel.sendEvent(key(56, "", [], type: .flagsChanged, window: panel))
        XCTAssertEqual(session.selectionRect?.size, CGSize(width: 300, height: 150))
        panel.sendEvent(key(56, "", .shift, type: .flagsChanged, window: panel))
        panel.sendEvent(mouse(.leftMouseUp, screenPoint(400, 250), in: panel, .shift))
        XCTAssertEqual(clipboardImageSize(), expectedPixels(100, 100, 250, 250))
    }

    @MainActor func testHoldingSpaceMovesTheSelectionInsteadOfResizingIt() throws {
        let session = try XCTUnwrap(openOverlay())
        let panel = try XCTUnwrap(mainPanel())
        panel.sendEvent(mouse(.leftMouseDown, screenPoint(100, 100), in: panel))
        panel.sendEvent(mouse(.leftMouseDragged, screenPoint(300, 200), in: panel))
        let before = try XCTUnwrap(session.selectionRect)

        panel.sendEvent(key(kVK_Space, " ", window: panel))
        panel.sendEvent(mouse(.leftMouseDragged, screenPoint(350, 230), in: panel))
        let moved = try XCTUnwrap(session.selectionRect)
        XCTAssertEqual(moved.size, before.size)
        XCTAssertEqual(moved.minX, before.minX + 50)
        XCTAssertEqual(moved.minY, before.minY - 30)

        panel.sendEvent(key(kVK_Space, " ", type: .keyUp, window: panel))
        panel.sendEvent(mouse(.leftMouseDragged, screenPoint(400, 230), in: panel))
        XCTAssertEqual(session.selectionRect?.width, moved.width + 50)
    }

    @MainActor func testWithTheEditorSettingTheSnipOpensInTheEditorInsteadOfThePopup() throws {
        Prefs.shared.afterCapture = .editor
        _ = try XCTUnwrap(openOverlay())
        let panel = try XCTUnwrap(mainPanel())
        drag(panel, from: screenPoint(100, 120), to: screenPoint(400, 320))
        XCTAssertNotNil(waitForWindow(EditorWindowController.self))
        XCTAssertNil(toastPanel)
        XCTAssertEqual(clipboardImageSize(), expectedPixels(100, 120, 400, 320))
    }

    @MainActor func testClickingThePopupOpensTheSnipInTheEditor() throws {
        _ = try XCTUnwrap(openOverlay())
        let panel = try XCTUnwrap(mainPanel())
        drag(panel, from: screenPoint(100, 120), to: screenPoint(400, 320))
        XCTAssertTrue(waitUntil { toastPanel != nil })
        clickToast()
        let w = try XCTUnwrap(waitForWindow(EditorWindowController.self))
        let c = try XCTUnwrap(w.windowController as? EditorWindowController)
        XCTAssertEqual(c.editorDoc.image.width, Int(expectedPixels(100, 120, 400, 320).width))
        XCTAssertTrue(waitUntil { toastPanel == nil })
    }
}

final class FreeformSnipTests: SnipToolsMacTestCase {
    @MainActor func testALassoCopiesTheShapeWithTransparentCorners() throws {
        let session = try XCTUnwrap(openOverlay(.image, .freeform))
        let panel = try XCTUnwrap(mainPanel())
        let c = CGPoint(x: 400, y: 380), r: CGFloat = 150
        panel.sendEvent(mouse(.leftMouseDown, screenPoint(c.x + r, c.y), in: panel))
        for i in 1...48 {
            let a = CGFloat(i) / 48 * 2 * .pi
            panel.sendEvent(mouse(.leftMouseDragged, screenPoint(c.x + r * cos(a), c.y + r * sin(a)), in: panel))
        }
        XCTAssertGreaterThan(session.lasso.count, 40)
        panel.sendEvent(mouse(.leftMouseUp, screenPoint(c.x + r, c.y), in: panel))

        XCTAssertTrue(session.isFinished)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(TestEnv.pasteboard.data(forType: .png))))
        let s = NSScreen.screens[0].pixelScale
        XCTAssertEqual(Double(rep.pixelsWide), Double(2 * r * s), accuracy: 4)
        XCTAssertEqual(rep.colorAt(x: 2, y: 2)?.alphaComponent ?? 1, 0, accuracy: 0.01, "outside the lasso is transparent")
        XCTAssertEqual(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.alphaComponent ?? 0, 1, accuracy: 0.01)
    }

    @MainActor func testAScribbleTooSmallToCutIsIgnored() throws {
        let session = try XCTUnwrap(openOverlay(.image, .freeform))
        let panel = try XCTUnwrap(mainPanel())
        drag(panel, from: screenPoint(300, 300), to: screenPoint(301, 300), steps: 2)
        XCTAssertFalse(session.isFinished)
        XCTAssertTrue(session.lasso.isEmpty)
        XCTAssertNil(clipboardImageSize())
    }
}

final class FullScreenSnipTests: SnipToolsMacTestCase {
    @MainActor func testClickingCopiesTheWholeDisplay() throws {
        let session = try XCTUnwrap(openOverlay(.image, .fullscreen))
        let panel = try XCTUnwrap(mainPanel())
        panel.sendEvent(mouse(.mouseMoved, screenPoint(300, 300), in: panel))
        XCTAssertEqual(session.hoveredSurface, 0)
        click(panel, at: screenPoint(300, 300))

        XCTAssertTrue(session.isFinished)
        let screen = NSScreen.screens[0]
        XCTAssertEqual(clipboardImageSize(), CGSize(width: Int(screen.frame.width * screen.pixelScale),
                                                    height: Int(screen.frame.height * screen.pixelScale)))
    }

    @MainActor func testReturnCapturesTheDisplayUnderThePointer() throws {
        let session = try XCTUnwrap(openOverlay(.image, .fullscreen))
        session.mouseMoved(to: screenPoint(200, 200))
        let panel = try XCTUnwrap(mainPanel())
        panel.sendEvent(key(kVK_Return, "\r", window: panel))
        XCTAssertTrue(session.isFinished)
        XCTAssertNotNil(clipboardImageSize())
    }

    @MainActor func testInVideoModeAFullScreenClickArmsARecordingOfTheWholeDisplay() throws {
        let session = try XCTUnwrap(openOverlay(.video, .fullscreen))
        let panel = try XCTUnwrap(mainPanel())
        click(panel, at: screenPoint(300, 300))
        XCTAssertTrue(session.isFinished)
        XCTAssertTrue(RecordingController.shared.isActive)
        XCTAssertNotNil(recordingBar())
        XCTAssertNil(clipboardImageSize())
    }
}

final class WindowSnipTests: SnipToolsMacTestCase {
    /// Another app's window in the middle of the main display, listed among windows Window mode skips.
    /// The tests never read the Mac's real windows: a fresh Mac, like GitHub's test machines, has none.
    @MainActor private func someWindow() throws -> WindowInfo {
        let main = NSScreen.screens[0].frame
        let middle = main.insetBy(dx: main.width / 4, dy: main.height / 4)   // the same rect in Quartz points
        TestEnv.windows = [
            listedWindow(1, middle, pid: ProcessInfo.processInfo.processIdentifier),   // SnipToolsMac's own
            listedWindow(2, middle, owner: "Dock"),
            listedWindow(3, CGRect(x: 0, y: 0, width: 20, height: 20)),               // too small
            listedWindow(4, middle),
        ]
        let offered = WindowList.snapshot()
        XCTAssertEqual(offered.map(\.id), [4], "Window mode skips its own windows, the Dock and tiny windows")
        return try XCTUnwrap(offered.first)
    }

    /// A window as macOS lists it, with `bounds` in Quartz points (top-left origin).
    private func listedWindow(_ id: CGWindowID, _ bounds: CGRect, owner: String = "TextEdit",
                              pid: pid_t = 1) -> [String: Any] {
        [kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid, kCGWindowOwnerName as String: owner,
         kCGWindowBounds as String: bounds.dictionaryRepresentation as NSDictionary,
         kCGWindowLayer as String: 0, kCGWindowAlpha as String: 1.0]
    }

    @MainActor func testHoveringHighlightsTheWindowAndClickingCopiesIt() throws {
        let target = try someWindow()
        XCTAssertFalse(target.ownerName.isEmpty)
        let session = try XCTUnwrap(openOverlay(.image, .window))
        let panel = try XCTUnwrap(mainPanel())
        let center = CGPoint(x: target.frame.midX, y: target.frame.midY)
        panel.sendEvent(mouse(.mouseMoved, center, in: panel))
        XCTAssertEqual(session.hoveredWindow?.id, target.id)

        click(panel, at: center)
        XCTAssertTrue(waitUntil { session.isFinished })
        let screen = NSScreen.screens[0]
        let px = Geometry.pixelRect(for: target.frame, displayFrame: screen.frame, scale: screen.pixelScale,
                                    imageWidth: Int(screen.frame.width * screen.pixelScale),
                                    imageHeight: Int(screen.frame.height * screen.pixelScale))
        XCTAssertEqual(clipboardImageSize(), px.size)
        XCTAssertTrue(waitUntil { toastPanel != nil })
    }

    @MainActor func testClickingWhereThereIsNoWindowDoesNothing() throws {
        let session = try XCTUnwrap(openOverlay(.image, .window))
        session.mouseMoved(to: CGPoint(x: -100_000, y: -100_000))
        XCTAssertNil(session.hoveredWindow)
        session.mouseUp(at: CGPoint(x: -100_000, y: -100_000))
        XCTAssertFalse(session.isFinished)
    }

    @MainActor func testInVideoModeReturnOnAWindowArmsTheRecordingBarInsteadOfTakingAPicture() throws {
        let target = try someWindow()
        let session = try XCTUnwrap(openOverlay(.video, .window))
        session.mouseMoved(to: CGPoint(x: target.frame.midX, y: target.frame.midY))
        let panel = try XCTUnwrap(mainPanel())
        panel.sendEvent(key(kVK_Return, "\r", window: panel))

        XCTAssertTrue(session.isFinished)
        XCTAssertTrue(RecordingController.shared.isActive)
        XCTAssertNotNil(recordingBar())
        XCTAssertNil(regionFrame(), "a window recording needs no region frame")
        XCTAssertNil(toastPanel)
        XCTAssertNil(clipboardImageSize())
    }
}

final class FailedSnipTests: SnipToolsMacTestCase {
    @MainActor func testWhenTheScreenCantBeCapturedThePopupSaysSo() throws {
        ScreenGrabber.fakeScreens = false
        SnipController.shared.start(kind: .image, tool: .rectangle)
        XCTAssertTrue(waitUntil { toastPanel != nil })
        XCTAssertTrue(toastTexts().contains("Couldn't take the snip"))
        XCTAssertNil(SnipController.shared.session)
    }

    @MainActor func testWhenPermissionIsMissingTheWelcomeWindowExplainsIt() throws {
        ScreenGrabber.fakeScreens = false
        Prefs.shared.askedForScreenRecording = true   // macOS has asked before
        SnipController.shared.start(kind: .image, tool: .rectangle)
        TestEnv.hasPermission = false
        XCTAssertTrue(waitUntil { window(titled: "SnipToolsMac") != nil })
        XCTAssertNil(SnipController.shared.session)
    }

    @MainActor func testTheCaptureErrorsReadWell() {
        XCTAssertEqual(CaptureError.noPermission.localizedDescription, "SnipToolsMac doesn't have Screen Recording permission.")
        XCTAssertEqual(CaptureError.displayNotFound.localizedDescription, "The display couldn't be found.")
        XCTAssertEqual(CaptureError.windowNotFound.localizedDescription, "The window couldn't be found.")
        XCTAssertEqual(CaptureError.failed("Boom").localizedDescription, "Boom")
    }

    @MainActor func testWithoutFakeScreensWindowCaptureAndPrewarmNeedTheRealScreen() throws {
        ScreenGrabber.fakeScreens = false
        XCTAssertThrowsError(try runAsync { try await ScreenGrabber.shared.captureWindow(id: 1) })
        TestEnv.hasPermission = false
        XCTAssertThrowsError(try runAsync { try await ScreenGrabber.shared.freezeAllDisplays() }) {
            XCTAssertEqual($0.localizedDescription, CaptureError.noPermission.localizedDescription)
        }
        XCTAssertThrowsError(try runAsync { try await ScreenGrabber.shared.content() }) {
            XCTAssertEqual($0.localizedDescription, CaptureError.noPermission.localizedDescription)
        }
        TestEnv.hasPermission = true
        ScreenGrabber.shared.prewarm()
        XCTAssertTrue(waitForLog("prewarm failed"))
    }
}
