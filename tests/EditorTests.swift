import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers
import VisionKit
import XCTest
@testable import SnipToolsMac

/// The snip editor: drawing tools, crop, text actions, commands and the window itself.
final class EditorDrawingTests: SnipToolsMacTestCase {
    @MainActor func testTheEditorOpensSizedToTheSnip() throws {
        let c = try openEditor(width: 800, height: 500, scale: 2)
        let cv = canvas(of: c)
        XCTAssertEqual(cv.frame.size, CGSize(width: 400, height: 250))
        XCTAssertEqual(c.window?.firstResponder, cv)
        XCTAssertEqual(c.window?.minSize.width, max(600, commandBar(of: c).minimumWidth()))
        XCTAssertTrue(commandBar(of: c).mouseDownCanMoveWindow, "the bar doubles as the title bar")
        XCTAssertTrue(cv.acceptsFirstMouse(for: nil))
        XCTAssertTrue(EditorController.shared.hasLastImage)
    }

    @MainActor func testPenStrokesAreDrawnAndTheResultIsCopiedAutomatically() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        c.select(tool: .pen)
        XCTAssertEqual(c.currentTool, .pen)
        XCTAssertTrue(toolButton(.pen, of: c)?.isSelectedTool == true)
        TestEnv.pasteboard.clearContents()
        draw(on: cv, line(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 200, y: 90)))
        XCTAssertEqual(c.editorDoc.annotations.count, 1)
        guard case .pen = c.editorDoc.annotations[0].kind else { return XCTFail("expected a pen stroke") }
        XCTAssertEqual(c.editorDoc.annotations[0].width, 3)
        XCTAssertTrue(waitUntil { clipboardImageSize() == CGSize(width: 800, height: 500) })
        c.window?.display()
    }

    @MainActor func testDrawingAShapeAndHoldingStraightensIt() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        c.select(tool: .pen)
        let corners = [CGPoint(x: 60, y: 50), CGPoint(x: 260, y: 50), CGPoint(x: 260, y: 170),
                       CGPoint(x: 60, y: 170), CGPoint(x: 60, y: 54)]
        var points: [CGPoint] = []
        for i in 0..<4 { points += line(from: corners[i], to: corners[i + 1], steps: 12).dropLast() }
        points.append(corners[4])
        draw(on: cv, points, release: false)
        spin(0.9)
        cv.window?.sendEvent(canvasEvent(.leftMouseUp, cv, corners[4]))
        guard case .shape(.rectangle)? = c.editorDoc.annotations.last?.kind else { return XCTFail("expected a rectangle") }
    }

    @MainActor func testHighlighterWithShiftDrawsAStraightLine() throws {
        let c = try openEditor()
        c.select(tool: .highlighter)
        draw(on: canvas(of: c), line(from: CGPoint(x: 40, y: 100), to: CGPoint(x: 200, y: 140)), .shift)
        let mark = try XCTUnwrap(c.editorDoc.annotations.first)
        guard case .highlighter = mark.kind else { return XCTFail("expected a highlighter mark") }
        XCTAssertEqual(mark.points.count, 2)
        XCTAssertEqual(mark.points[0].y, mark.points[1].y)
        XCTAssertEqual(mark.width, 16)
    }

    @MainActor func testTheEraserRemovesWhatItTouches() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        c.select(tool: .pen)
        draw(on: cv, line(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 200, y: 90)))
        c.select(tool: .eraser)
        cv.mouseMoved(with: canvasEvent(.mouseMoved, cv, CGPoint(x: 120, y: 40)))
        c.window?.display()
        draw(on: cv, line(from: CGPoint(x: 120, y: 40), to: CGPoint(x: 120, y: 120)))
        XCTAssertTrue(c.editorDoc.annotations.isEmpty)
        cv.mouseExited(with: enterExit(.mouseExited))
        draw(on: cv, line(from: CGPoint(x: 300, y: 200), to: CGPoint(x: 320, y: 220)))
        XCTAssertEqual(c.window?.undoManager?.undoActionName, "Erase", "erasing nothing adds no undo step")
    }

    @MainActor func testShapesWithShiftAndFill() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        c.select(tool: .shapes)
        draw(on: cv, line(from: CGPoint(x: 50, y: 50), to: CGPoint(x: 150, y: 120), steps: 4))
        var mark = try XCTUnwrap(c.editorDoc.annotations.last)
        guard case .shape(.rectangle) = mark.kind else { return XCTFail("expected a rectangle") }
        XCTAssertEqual(mark.points, [CGPoint(x: 50, y: 50), CGPoint(x: 150, y: 120)])

        Prefs.shared.set("ellipse", "shapeKind")
        Prefs.shared.set(true, "shapeFill")
        draw(on: cv, line(from: CGPoint(x: 50, y: 50), to: CGPoint(x: 150, y: 120), steps: 4), .shift)
        mark = try XCTUnwrap(c.editorDoc.annotations.last)
        XCTAssertTrue(mark.filled)
        XCTAssertEqual(Geometry.rect(mark.points[0], mark.points[1]).size, CGSize(width: 70, height: 70), "Shift: a circle")

        Prefs.shared.set("line", "shapeKind")
        draw(on: cv, line(from: CGPoint(x: 50, y: 50), to: CGPoint(x: 150, y: 140), steps: 4), .shift)
        mark = try XCTUnwrap(c.editorDoc.annotations.last)
        XCTAssertFalse(mark.filled, "lines are never filled")
        XCTAssertEqual(mark.points[1].x - mark.points[0].x, mark.points[1].y - mark.points[0].y, accuracy: 0.001,
                       "Shift: snapped to 45°")

        Prefs.shared.set("arrow", "shapeKind")
        draw(on: cv, line(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 300, y: 150), steps: 4))
        guard case .shape(.arrow)? = c.editorDoc.annotations.last?.kind else { return XCTFail("expected an arrow") }
        c.window?.display()

        let count = c.editorDoc.annotations.count
        draw(on: cv, [CGPoint(x: 10, y: 10), CGPoint(x: 11, y: 11)])
        XCTAssertEqual(c.editorDoc.annotations.count, count, "a click without a drag adds no shape")
    }

    @MainActor func testTypingText() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        let w = try XCTUnwrap(cv.window)
        c.select(tool: .text)
        func clickAt(_ p: CGPoint) {
            w.sendEvent(canvasEvent(.leftMouseDown, cv, p))
            w.sendEvent(canvasEvent(.leftMouseUp, cv, p))
        }
        clickAt(CGPoint(x: 60, y: 80))
        var editor = try XCTUnwrap(views(InlineTextEditor.self, in: cv).first)
        editor.insertText("Hello", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertGreaterThan(editor.frame.width, 40, "the box grows with the text")
        editor.keyDown(with: key(kVK_Return, "\r", .command))
        XCTAssertEqual(c.editorDoc.annotations.last?.text, "Hello")
        XCTAssertEqual(c.editorDoc.annotations.last?.fontSize, 18)

        clickAt(CGPoint(x: 60, y: 150))
        editor = try XCTUnwrap(views(InlineTextEditor.self, in: cv).first)
        editor.insertText("Bye", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.cancelOperation(nil)
        XCTAssertEqual(c.editorDoc.annotations.last?.text, "Bye", "Esc keeps the text")

        clickAt(CGPoint(x: 200, y: 150))
        XCTAssertNotNil(views(InlineTextEditor.self, in: cv).first)
        clickAt(CGPoint(x: 250, y: 200))
        XCTAssertNil(views(InlineTextEditor.self, in: cv).first, "clicking away closes an empty box")
        XCTAssertEqual(c.editorDoc.annotations.count, 2)
        c.window?.display()
    }

    @MainActor func testEachToolHasItsOwnPointer() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        for tool in [EditorTool.none, .pen, .highlighter, .eraser, .shapes, .text, .crop, .textActions] {
            c.select(tool: tool)
            c.toolSettingsChanged()
            cv.resetCursorRects()
        }
        let dot = DotCursor.make(diameter: 10, color: .systemRed)
        XCTAssertEqual(dot.image.size, NSSize(width: 14, height: 14))
        XCTAssertEqual(DotCursor.make(diameter: 200, color: .systemRed, square: true).image.size, NSSize(width: 68, height: 68))
        let ring = DotCursor.ring(diameter: 18)
        XCTAssertEqual(ring.image.size, NSSize(width: 22, height: 22))
        for cursor in [dot, ring, DotCursor.make(diameter: 8, color: .yellow, square: true)] {
            XCTAssertNotNil(cursor.image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
    }
}

final class EditorCropTests: SnipToolsMacTestCase {
    @MainActor func testDraggingACornerAndMovingTheBoxCropsTheSnip() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        c.select(tool: .crop)
        XCTAssertEqual(c.currentTool, .crop)
        let bar = commandBar(of: c)
        c.window?.display()
        draw(on: cv, line(from: CGPoint(x: 398, y: 248), to: CGPoint(x: 300, y: 190), steps: 4))
        draw(on: cv, line(from: CGPoint(x: 150, y: 100), to: CGPoint(x: 170, y: 110), steps: 4))
        try XCTUnwrap(button("Done", in: bar)).performClick(nil)

        XCTAssertEqual(c.currentTool, .none)
        XCTAssertEqual(c.editorDoc.crop, CGRect(x: 20, y: 10, width: 300, height: 190))
        XCTAssertEqual(cv.frame.size, CGSize(width: 300, height: 190))
        XCTAssertTrue(waitUntil { clipboardImageSize() == CGSize(width: 600, height: 380) })

        c.undo()
        XCTAssertEqual(c.editorDoc.crop.size, CGSize(width: 400, height: 250))
        c.redo()
        XCTAssertEqual(c.editorDoc.crop.size, CGSize(width: 300, height: 190))
    }

    @MainActor func testReturnAppliesAndEscapeCancels() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        c.select(tool: .crop)
        draw(on: cv, line(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 50, y: 40), steps: 4))
        cv.keyDown(with: key(kVK_Escape, "\u{1b}"))
        XCTAssertEqual(c.currentTool, .none)
        XCTAssertEqual(c.editorDoc.crop.size, CGSize(width: 400, height: 250))

        c.select(tool: .crop)
        draw(on: cv, line(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 50, y: 40), steps: 4))
        cv.keyDown(with: key(kVK_Return, "\r"))
        XCTAssertEqual(c.editorDoc.crop, CGRect(x: 50, y: 40, width: 350, height: 210))
    }

    @MainActor func testEdgesNewBoxesResetAndCancel() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        let bar = commandBar(of: c)
        c.select(tool: .crop)
        draw(on: cv, line(from: CGPoint(x: 1, y: 120), to: CGPoint(x: 40, y: 120), steps: 4))
        draw(on: cv, line(from: CGPoint(x: 200, y: 1), to: CGPoint(x: 200, y: 30), steps: 4))
        draw(on: cv, line(from: CGPoint(x: 399, y: 120), to: CGPoint(x: 380, y: 120), steps: 4))
        draw(on: cv, line(from: CGPoint(x: 200, y: 249), to: CGPoint(x: 200, y: 230), steps: 4))
        draw(on: cv, line(from: CGPoint(x: 379, y: 31), to: CGPoint(x: 360, y: 40), steps: 4))
        draw(on: cv, line(from: CGPoint(x: 41, y: 229), to: CGPoint(x: 50, y: 220), steps: 4))
        try XCTUnwrap(button("Done", in: bar)).performClick(nil)
        XCTAssertEqual(c.editorDoc.crop, CGRect(x: 50, y: 40, width: 310, height: 180))

        c.select(tool: .crop)
        draw(on: cv, line(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 30, y: 60), steps: 4), .shift)
        try XCTUnwrap(button("Reset", in: bar)).performClick(nil)
        try XCTUnwrap(button("Done", in: bar)).performClick(nil)
        XCTAssertEqual(c.editorDoc.crop.size, CGSize(width: 400, height: 250), "Reset goes back to the whole snip")

        c.select(tool: .crop)
        draw(on: cv, line(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 30, y: 60), steps: 4), .shift)
        try XCTUnwrap(button("Cancel", in: bar)).performClick(nil)
        XCTAssertEqual(c.editorDoc.crop.size, CGSize(width: 400, height: 250))
        XCTAssertEqual(c.currentTool, .none)
    }

    @MainActor func testClickingCropAgainAppliesIt() throws {
        let c = try openEditor()
        let crop = try XCTUnwrap(toolButton(.crop, of: c))
        crop.performClick(nil)
        draw(on: canvas(of: c), line(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 50, y: 40), steps: 4))
        crop.performClick(nil)
        XCTAssertEqual(c.currentTool, .none)
        XCTAssertEqual(c.editorDoc.crop.origin, CGPoint(x: 50, y: 40))
        c.select(tool: .crop)
        c.select(tool: .crop)
        XCTAssertEqual(c.currentTool, .none)
    }
}

final class EditorTextActionTests: SnipToolsMacTestCase {
    @MainActor func testTextActionsCopyAllTextAndQuickRedact() throws {
        try XCTSkipUnless(ImageAnalyzer.isSupported, "Live Text isn't available on this Mac")
        Prefs.shared.copyClosesEditor = false
        let c = try openEditor(width: 1400, height: 900, showText: true)
        XCTAssertEqual(c.currentTool, .textActions)
        let cv = canvas(of: c)
        let overlay = try XCTUnwrap(views(ImageAnalysisOverlayView.self, in: cv).first)
        XCTAssertTrue(waitUntil(20) { overlay.analysis != nil })
        XCTAssertEqual(LiveTextDelegate.shared.contentsRect(for: overlay), CGRect(x: 0, y: 0, width: 1, height: 1))

        let bar = commandBar(of: c)
        try XCTUnwrap(button("Copy all text", in: bar)).performClick(nil)
        XCTAssertTrue(TestEnv.pasteboard.string(forType: .string)?.contains("Invoice") == true)
        XCTAssertTrue(labels(in: c.window?.contentView).contains("Text copied"))

        c.copy(nil)
        XCTAssertNotNil(clipboardImageSize(), "without a text selection, Copy copies the picture")

        try XCTUnwrap(button("Quick redact", in: bar)).performClick(nil)
        XCTAssertTrue(waitUntil(20) { !c.editorDoc.annotations.isEmpty })
        for mark in c.editorDoc.annotations {
            guard case .redaction = mark.kind else { return XCTFail("expected only redactions") }
        }
        XCTAssertTrue(labels(in: c.window?.contentView).contains { $0.hasPrefix("Redacted ") })

        cv.keyDown(with: key(kVK_Escape, "\u{1b}"))
        XCTAssertEqual(c.currentTool, .none, "Esc leaves text actions first")
        XCTAssertTrue(c.window?.isVisible == true)
    }

    @MainActor func testOnASnipWithoutTextTheyFindNothing() throws {
        EditorController.shared.open(image: image(width: 600, height: 400), scale: 2)
        let c = try XCTUnwrap(waitForWindow(EditorWindowController.self)?.windowController as? EditorWindowController)
        c.copyAllText()
        XCTAssertTrue(waitUntil(20) { labels(in: c.window?.contentView).contains("No text found") })
        c.quickRedact()
        XCTAssertTrue(waitUntil(20) { labels(in: c.window?.contentView).contains("No emails or phone numbers found") })
        XCTAssertTrue(c.editorDoc.annotations.isEmpty)
    }

    @MainActor func testCopyAllTextWorksWithoutLiveTextToo() throws {
        let c = try openEditor(width: 1400, height: 900)
        c.copyAllText()
        XCTAssertTrue(waitUntil(20) { TestEnv.pasteboard.string(forType: .string)?.contains("Invoice") == true })
    }
}

final class EditorCommandTests: SnipToolsMacTestCase {
    @MainActor func testUndoAndRedoButtons() throws {
        let c = try openEditor()
        let bar = commandBar(of: c)
        let undo = try XCTUnwrap(button("Undo", in: bar)), redo = try XCTUnwrap(button("Redo", in: bar))
        XCTAssertFalse(undo.isEnabled)
        c.select(tool: .pen)
        draw(on: canvas(of: c), line(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 200, y: 90)))
        XCTAssertTrue(undo.isEnabled)
        undo.performClick(nil)
        XCTAssertTrue(c.editorDoc.annotations.isEmpty)
        XCTAssertTrue(redo.isEnabled)
        redo.performClick(nil)
        XCTAssertEqual(c.editorDoc.annotations.count, 1)
    }

    @MainActor func testCopyClosesTheEditorAndLeavesTheSnipOnTheClipboard() throws {
        let c = try openEditor()
        c.select(tool: .pen)
        draw(on: canvas(of: c), line(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 200, y: 90)))
        TestEnv.pasteboard.clearContents()
        try XCTUnwrap(button("Copy", in: commandBar(of: c))).performClick(nil)
        XCTAssertTrue(waitUntil { visibleWindow(EditorWindowController.self) == nil })
        XCTAssertEqual(clipboardImageSize(), CGSize(width: 800, height: 500))
        XCTAssertTrue(waitUntil { NSApp.activationPolicy() == .accessory }, "back to a menu-bar-only app")
    }

    @MainActor func testWithClipboardHistoryOnClosingKeepsTheEditedSnip() throws {
        Prefs.shared.snipsInClipboardHistory = true
        let c = try openEditor()
        c.select(tool: .pen)
        let before = TestEnv.pasteboard.changeCount
        draw(on: canvas(of: c), line(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 200, y: 90)))
        XCTAssertTrue(waitUntil { TestEnv.pasteboard.changeCount == before + 1 }, "the edit is copied")
        spin(0.3)
        XCTAssertEqual(TestEnv.pasteboard.changeCount, before + 1, "as a promise, which the history skips")
        c.closeEditor()
        XCTAssertTrue(waitUntil { TestEnv.pasteboard.changeCount == before + 2 }, "closing swaps in the finished PNG")
        XCTAssertEqual(clipboardImageSize(), CGSize(width: 800, height: 500))
    }

    @MainActor func testWithCopyAndCloseOffCopyJustConfirms() throws {
        Prefs.shared.copyClosesEditor = false
        Prefs.shared.autoCopyEdits = false
        let c = try openEditor()
        c.copy(nil)
        XCTAssertTrue(c.window?.isVisible == true)
        let hud = try XCTUnwrap(views(FlashHUD.self, in: c.window?.contentView).first)
        XCTAssertFalse(hud.isHidden)
        XCTAssertTrue(labels(in: hud).contains("Copied"))
        XCTAssertNil(hud.hitTest(.zero), "the confirmation never blocks clicks")
        XCTAssertTrue(waitUntil(3) { hud.alphaValue == 0 })

        c.select(tool: .pen)
        TestEnv.pasteboard.clearContents()
        draw(on: canvas(of: c), line(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 200, y: 90)))
        spin(0.5)
        XCTAssertNil(clipboardImageSize(), "automatic copying is off")
    }

    @MainActor func testEscapeClosesTheEditor() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        c.select(tool: .pen)
        cv.keyDown(with: key(kVK_Delete, "\u{7f}"))
        XCTAssertTrue(c.window?.isVisible == true, "Delete does nothing")
        cv.keyDown(with: key(kVK_Escape, "\u{1b}"))
        XCTAssertTrue(waitUntil { visibleWindow(EditorWindowController.self) == nil }, "even with a tool picked")
    }

    @MainActor func testSaveAsJPEGOrPNG() throws {
        let c = try openEditor()
        let w = try XCTUnwrap(c.window)
        let folder = TestEnv.scratch.appendingPathComponent("chosen folder", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        try XCTUnwrap(button("Save", in: commandBar(of: c))).performClick(nil)
        let panel = try XCTUnwrap(Calls.savePanels.last)
        XCTAssertTrue(panel.nameFieldStringValue.hasPrefix("Screenshot "))
        XCTAssertEqual(realPath(panel.directoryURL), realPath(Prefs.shared.lastSaveFolder), "opens where the last save went")
        XCTAssertEqual(panel.allowedContentTypes, [.png], "PNG unless JPEG is picked")
        let popup = try XCTUnwrap(views(NSPopUpButton.self, in: panel.accessoryView).first)
        popup.selectItem(at: 1)
        popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(panel.allowedContentTypes, [.jpeg])
        let jpeg = folder.appendingPathComponent("SnipToolsMac.jpg")
        answerSave(jpeg)
        XCTAssertEqual(try Data(contentsOf: jpeg).prefix(2), Data([0xFF, 0xD8]))
        XCTAssertTrue(waitUntil { labels(in: w.contentView).contains("Saved") })

        c.saveImage(nil)
        let second = try XCTUnwrap(Calls.savePanels.last)
        XCTAssertEqual(second.allowedContentTypes, [.png])
        XCTAssertEqual(realPath(second.directoryURL), realPath(folder), "the next save starts in the same folder")
        let png = folder.appendingPathComponent("SnipToolsMac.png")
        answerSave(png)
        XCTAssertEqual(NSBitmapImageRep(data: try Data(contentsOf: png))?.pixelsWide, 800)

        c.saveImage(nil)
        answerSave(nil)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["SnipToolsMac.jpg", "SnipToolsMac.png"],
                       "Cancel saves nothing")

        c.saveImage(nil)
        answerSave(folder.appendingPathComponent("gone/SnipToolsMac.png"))
        XCTAssertNotNil(endSheet(on: w, .OK), "a save that fails says why")
    }

    @MainActor func testShareOpenInPreviewAndPrint() throws {
        let c = try openEditor()
        try XCTUnwrap(button("Share", in: commandBar(of: c))).performClick(nil)
        let shared = try XCTUnwrap(Calls.shared.first?.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.path))

        c.openInPreview(nil)
        XCTAssertEqual(Calls.openedWith, [URL(fileURLWithPath: "/System/Applications/Preview.app")])
        XCTAssertEqual(Calls.openedFiles.first?.first?.pathExtension, "png")

        c.printImage(nil)
        let page = try XCTUnwrap(Calls.printed.first?.view as? NSImageView)
        XCTAssertEqual(page.frame.size, CGSize(width: 400, height: 250))
    }

    @MainActor func testZoomButtonsMenusAndPinch() throws {
        let c = try openEditor()
        let bar = commandBar(of: c)
        let zoom = try XCTUnwrap(views(NSButton.self, in: bar).first { $0.title.hasSuffix("%") })
        XCTAssertEqual(zoom.title, "100%")
        c.zoomIn(nil)
        XCTAssertEqual(zoom.title, "125%")
        c.zoomOut(nil)
        XCTAssertEqual(zoom.title, "100%")
        c.setZoom(50)
        XCTAssertEqual(zoom.title, "800%", "zoom stops at 800%")
        c.zoomActual(nil)
        XCTAssertEqual(zoom.title, "100%")
        c.zoomFit(nil)
        XCTAssertEqual(zoom.title, "100%", "a small snip isn't blown up")

        TestEnv.menuChoice = "Zoom In"
        zoom.performClick(nil)
        XCTAssertTrue(waitUntil { zoom.title == "125%" })

        let scroll = try XCTUnwrap(canvas(of: c).enclosingScrollView)
        scroll.magnification = 2
        NotificationCenter.default.post(name: NSScrollView.didEndLiveMagnifyNotification, object: scroll)
        XCTAssertTrue(waitUntil { zoom.title == "200%" })
    }

    @MainActor func testTheMoreMenu() throws {
        let c = try openEditor()
        let more = try XCTUnwrap(button("More", in: commandBar(of: c)))
        c.select(tool: .pen)
        draw(on: canvas(of: c), line(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 200, y: 90)))

        TestEnv.menuChoice = "Open in Preview"
        more.performClick(nil)
        XCTAssertTrue(waitUntil { Calls.openedFiles.count == 1 })
        TestEnv.menuChoice = "Print…"
        more.performClick(nil)
        XCTAssertTrue(waitUntil { Calls.printed.count == 1 })
        TestEnv.menuChoice = "Clear all marks"
        more.performClick(nil)
        XCTAssertTrue(waitUntil { c.editorDoc.annotations.isEmpty })
        TestEnv.menuChoice = "Settings…"
        more.performClick(nil)
        XCTAssertTrue(waitUntil { window(titled: "SnipToolsMac Settings") != nil })
    }

    @MainActor func testDraggingTheSnipOutDragsAFileIntoOtherApps() throws {
        let c = try openEditor()
        let cv = canvas(of: c)
        draw(on: cv, line(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 140, y: 130), steps: 4))
        XCTAssertEqual(Calls.dragged.count, 1)
        let url = try XCTUnwrap(Calls.dragged.first?.item as? URL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(cv.draggingSession(fakeDraggingSession(), sourceOperationMaskFor: .outsideApplication), .copy)
        XCTAssertTrue(c.editorDoc.annotations.isEmpty, "dragging out draws nothing")
    }

    @MainActor func testNewSnipFromTheEditor() throws {
        let c = try openEditor()
        try XCTUnwrap(button("New snip", in: commandBar(of: c))).performClick(nil)
        XCTAssertTrue(waitUntil { SnipController.shared.session != nil })
    }

    @MainActor func testToolOptionsFromClickingAToolAgain() throws {
        let c = try openEditor()
        let pen = try XCTUnwrap(toolButton(.pen, of: c))
        pen.performClick(nil)
        pen.performClick(nil)
        XCTAssertTrue(waitUntil { popoverWindow() != nil })
        let pop = try XCTUnwrap(popoverWindow())
        let slider = try XCTUnwrap(views(NSSlider.self, in: pop.contentView).first)
        slider.doubleValue = 9.4
        slider.sendAction(slider.action, to: slider.target)
        XCTAssertEqual(Prefs.shared.double("penWidth"), 9)
        let blue = try XCTUnwrap(views(NSButton.self, in: pop.contentView).first { $0.tag == 4 && $0.title.isEmpty })
        blue.performClick(nil)
        XCTAssertEqual(Prefs.shared.int("penColor"), 4)

        c.select(tool: .pen)
        draw(on: canvas(of: c), line(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 200, y: 90)))
        XCTAssertEqual(c.editorDoc.annotations.last?.width, 9)
        XCTAssertEqual(c.editorDoc.annotations.last?.color, Palette.color(4))

        let eraser = try XCTUnwrap(toolButton(.eraser, of: c))
        eraser.performClick(nil)
        eraser.performClick(nil)
        XCTAssertTrue(waitUntil { popoverWindow().flatMap { button("Clear all marks", in: $0.contentView) } != nil })
        try XCTUnwrap(popoverWindow().flatMap { button("Clear all marks", in: $0.contentView) }).performClick(nil)
        XCTAssertTrue(c.editorDoc.annotations.isEmpty)
        XCTAssertTrue(waitUntil { popoverWindow() == nil })

        let text = try XCTUnwrap(toolButton(.textActions, of: c))
        text.performClick(nil)
        XCTAssertEqual(c.currentTool, .textActions)
        text.performClick(nil)
        XCTAssertEqual(c.currentTool, .none)
    }

    @MainActor func testShapeAndTextOptions() throws {
        var changes = 0, cleared = 0
        let shapes = ToolOptionsViewController(tool: .shapes, onChange: { changes += 1 }, onClearAll: { cleared += 1 })
        let seg = try XCTUnwrap(views(NSSegmentedControl.self, in: shapes.view).first)
        seg.selectedSegment = 3
        seg.sendAction(seg.action, to: seg.target)
        XCTAssertEqual(Prefs.shared.string("shapeKind"), "arrow")
        try XCTUnwrap(button("Fill (rectangle & ellipse)", in: shapes.view)).performClick(nil)
        XCTAssertTrue(Prefs.shared.bool("shapeFill"))
        XCTAssertEqual(views(NSSlider.self, in: shapes.view).first?.maxValue, 16)
        XCTAssertEqual(changes, 2)

        let text = ToolOptionsViewController(tool: .text, onChange: {}, onClearAll: {})
        XCTAssertTrue(labels(in: text.view).contains("Text size"))
        XCTAssertEqual(views(NSSlider.self, in: text.view).first?.maxValue, 72)
        let marker = ToolOptionsViewController(tool: .highlighter, onChange: {}, onClearAll: {})
        XCTAssertEqual(views(NSSlider.self, in: marker.view).first?.minValue, 6)
        let eraser = ToolOptionsViewController(tool: .eraser, onChange: {}, onClearAll: { cleared += 1 })
        try XCTUnwrap(button("Clear all marks", in: eraser.view)).performClick(nil)
        XCTAssertEqual(cleared, 1)
    }
}

final class EditorWindowTests: SnipToolsMacTestCase {
    @MainActor func testTheCanvasKeepsOneWayOfFollowingThePointer() throws {
        let c = try openEditor()
        let view = canvas(of: c)
        view.updateTrackingAreas()
        view.updateTrackingAreas()
        let mine = view.trackingAreas.filter { $0.owner === view }
        XCTAssertEqual(mine.count, 1, "refreshing replaces the tracking area")
        XCTAssertTrue(mine[0].options.isSuperset(of: [.mouseMoved, .mouseEnteredAndExited, .inVisibleRect]))
    }

    @MainActor func testTheBackdropFollowsLightAndDarkMode() throws {
        let c = try openEditor()
        let clip = try XCTUnwrap(canvas(of: c).enclosingScrollView?.contentView)
        XCTAssertTrue(clip.drawsBackground, "the backdrop is drawn around the picture")
        func brightness(_ color: NSColor, in name: NSAppearance.Name) -> CGFloat {
            var white: CGFloat = -1
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                white = color.usingColorSpace(.genericGamma22Gray)?.whiteComponent ?? -1
            }
            return white
        }
        let dark = brightness(NSColor(white: 0.13, alpha: 1), in: .darkAqua)
        let light = brightness(NSColor(white: 0.91, alpha: 1), in: .aqua)
        XCTAssertEqual(brightness(clip.backgroundColor, in: .darkAqua), dark, accuracy: 0.005, "dark grey in Dark Mode")
        XCTAssertEqual(brightness(clip.backgroundColor, in: .aqua), light, accuracy: 0.005, "light grey in Light Mode")
    }

    @MainActor func testOneEditorWindowIsReusedForTheNextSnip() throws {
        let c = try openEditor(width: 800, height: 500)
        c.select(tool: .pen)
        draw(on: canvas(of: c), line(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 200, y: 90)))
        EditorController.shared.open(image: DebugCommands.sampleImage(width: 600, height: 300)!, scale: 2)
        XCTAssertEqual(NSApp.windows.filter { $0.isVisible && $0.windowController is EditorWindowController }.count, 1)
        XCTAssertEqual(canvas(of: c).frame.size, CGSize(width: 300, height: 150))
        XCTAssertTrue(c.editorDoc.annotations.isEmpty)
        XCTAssertFalse(c.canUndo)

        c.closeEditor()
        XCTAssertTrue(waitUntil { visibleWindow(EditorWindowController.self) == nil })
        EditorController.shared.reopenLast()
        let again = try XCTUnwrap(waitForWindow(EditorWindowController.self)?.windowController as? EditorWindowController)
        XCTAssertEqual(again.editorDoc.image.width, 600)
    }

    @MainActor func testOpeningImageFilesKeepsRetinaScreenshotsSharp() throws {
        let retina = TestEnv.scratch.appendingPathComponent("retina.png")
        writePNG(image(width: 400, height: 200), to: retina, dpi: 144)
        EditorController.shared.openFile(retina)
        var c = try XCTUnwrap(waitForWindow(EditorWindowController.self)?.windowController as? EditorWindowController)
        XCTAssertEqual(c.editorDoc.scale, 2)

        let plain = TestEnv.scratch.appendingPathComponent("plain.png")
        writePNG(image(width: 400, height: 200), to: plain, dpi: 72)
        TestEnv.chosenImage = plain
        EditorController.shared.openFromPanel()
        XCTAssertEqual(Calls.chooserShown, 1)
        c = try XCTUnwrap(waitForWindow(EditorWindowController.self)?.windowController as? EditorWindowController)
        XCTAssertEqual(c.editorDoc.scale, 1)
        XCTAssertEqual(canvas(of: c).frame.size, CGSize(width: 400, height: 200))

        c.closeEditor()
        XCTAssertTrue(waitUntil { visibleWindow(EditorWindowController.self) == nil })
        let notAnImage = TestEnv.scratch.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: notAnImage)
        EditorController.shared.openFile(notAnImage)
        TestEnv.chosenImage = nil
        EditorController.shared.openFromPanel()
        spin(0.3)
        XCTAssertNil(visibleWindow(EditorWindowController.self))
    }

    @MainActor func testASmallSnipIsCentredInTheWindow() throws {
        let c = try openEditor(width: 200, height: 100)
        let clip = try XCTUnwrap(canvas(of: c).enclosingScrollView?.contentView)
        XCTAssertLessThan(clip.bounds.minX, 0)
        XCTAssertLessThan(clip.bounds.minY, 0)
    }

    @MainActor func testConfirmationsFlashOverTheCanvas() throws {
        let c = try openEditor()
        c.flash("Hello")
        let hud = try XCTUnwrap(views(FlashHUD.self, in: c.window?.contentView).first)
        XCTAssertTrue(labels(in: hud).contains("Hello"))
    }
}
