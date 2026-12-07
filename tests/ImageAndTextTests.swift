import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import SnipToolsMac

/// Turning screen points into exact pixels, and the image work behind every snip.
final class GeometryTests: SnipToolsMacTestCase {
    @MainActor func testScreenPointsBecomeExactPixels() {
        let display = CGRect(x: 0, y: 0, width: 1000, height: 600)
        XCTAssertEqual(Geometry.pixelRect(for: CGRect(x: 10, y: 500, width: 100, height: 50), displayFrame: display, scale: 2,
                                          imageWidth: 2000, imageHeight: 1200),
                       CGRect(x: 20, y: 100, width: 200, height: 100), "top-left origin, rounded, never one pixel more")
        XCTAssertEqual(Geometry.pixelRect(for: CGRect(x: -50, y: -50, width: 100, height: 100), displayFrame: display, scale: 1,
                                          imageWidth: 1000, imageHeight: 600),
                       CGRect(x: 0, y: 550, width: 50, height: 50), "clamped to the picture")
        XCTAssertEqual(Geometry.pixelPoint(for: CGPoint(x: 10, y: 590), displayFrame: display, scale: 2), CGPoint(x: 20, y: 20))
        XCTAssertEqual(Geometry.appKitRect(fromQuartz: CGRect(x: 0, y: 0, width: 10, height: 10), primaryHeight: 600),
                       CGRect(x: 0, y: 590, width: 10, height: 10))
        XCTAssertEqual(Geometry.primaryHeight, NSScreen.screens[0].frame.height)
    }

    @MainActor func testRectanglesSquaresClampingAndFitting() {
        XCTAssertEqual(Geometry.rect(CGPoint(x: 5, y: 9), CGPoint(x: 1, y: 2)), CGRect(x: 1, y: 2, width: 4, height: 7))
        XCTAssertEqual(Geometry.squareRect(CGPoint(x: 10, y: 10), CGPoint(x: 0, y: 30)), CGRect(x: 0, y: 10, width: 10, height: 10))
        XCTAssertEqual(Geometry.clamp(CGPoint(x: -5, y: 50), to: CGRect(x: 0, y: 0, width: 10, height: 10)), CGPoint(x: 0, y: 10))
        XCTAssertEqual(Geometry.fit(CGSize(width: 400, height: 200), in: CGSize(width: 100, height: 100)), CGSize(width: 100, height: 50))
        XCTAssertEqual(Geometry.fit(CGSize(width: 40, height: 20), in: CGSize(width: 100, height: 100)), CGSize(width: 40, height: 20),
                       "never enlarged")
        XCTAssertEqual(Geometry.fit(.zero, in: CGSize(width: 100, height: 100)), .zero)
    }

    @MainActor func testDisplaysAreFoundByPoint() {
        let main = NSScreen.screens[0]
        XCTAssertNotEqual(main.displayID, 0)
        XCTAssertGreaterThanOrEqual(main.pixelScale, 1)
        XCTAssertEqual(NSScreen.screen(containing: CGPoint(x: main.frame.midX, y: main.frame.midY)), main)
        XCTAssertNil(NSScreen.screen(containing: CGPoint(x: -1_000_000, y: -1_000_000)))
        XCTAssertTrue(NSScreen.screens.contains(NSScreen.underMouse))
    }
}

final class ImageOpsTests: SnipToolsMacTestCase {
    @MainActor func testCropsAreIndependentCopies() throws {
        let img = image(width: 100, height: 80)
        let piece = try XCTUnwrap(ImageOps.crop(img, to: CGRect(x: 10.4, y: 10, width: 20, height: 30)))
        XCTAssertEqual(piece.width, 21)
        XCTAssertEqual(piece.height, 30)
        XCTAssertNil(ImageOps.crop(img, to: CGRect(x: 500, y: 500, width: 10, height: 10)))
        XCTAssertNotNil(ImageOps.materialize(img))
    }

    @MainActor func testFreeformCropsAreTransparentOutsideTheShape() throws {
        let img = image(width: 100, height: 100)
        let triangle = CGMutablePath()
        triangle.addLines(between: [CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 10), CGPoint(x: 10, y: 90)])
        triangle.closeSubpath()
        let cut = try XCTUnwrap(ImageOps.lassoCrop(img, path: triangle))
        XCTAssertEqual(cut.width, 80)
        let rep = NSBitmapImageRep(cgImage: cut)
        XCTAssertEqual(rep.colorAt(x: 75, y: 75)?.alphaComponent ?? 1, 0, accuracy: 0.01)
        XCTAssertEqual(rep.colorAt(x: 5, y: 5)?.alphaComponent ?? 0, 1, accuracy: 0.01)
        let dot = CGPath(rect: CGRect(x: 10, y: 10, width: 1, height: 1), transform: nil)
        XCTAssertNil(ImageOps.lassoCrop(img, path: dot))
    }

    @MainActor func testEncodingPNGJPEGAndTIFF() throws {
        let clear = image(width: 20, height: 20, color: CGColor(gray: 0, alpha: 0))
        let png = try XCTUnwrap(ImageOps.pngData(clear))
        XCTAssertEqual(png.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
        let jpeg = try XCTUnwrap(ImageOps.jpegData(clear))
        XCTAssertEqual(jpeg.prefix(2), Data([0xFF, 0xD8]))
        let flattened = try XCTUnwrap(NSBitmapImageRep(data: jpeg)?.colorAt(x: 10, y: 10))
        XCTAssertGreaterThan(flattened.brightnessComponentSafe, 0.95, "JPEG has no alpha: transparency becomes white")
        XCTAssertNotNil(ImageOps.encode(clear, as: .bmp))
        XCTAssertNotNil(NSBitmapImageRep(data: try XCTUnwrap(ImageOps.tiffData(clear))))
    }

    @MainActor func testReadingAPixelsColor() throws {
        let img = image(width: 4, height: 4, color: CGColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1))
        let c = try XCTUnwrap(ImageOps.sRGBColor(of: img, x: 1, y: 1))
        XCTAssertEqual(c.r, 1, accuracy: 0.01)
        XCTAssertEqual(c.g, 0.5, accuracy: 0.01)
        XCTAssertNil(ImageOps.sRGBColor(of: img, x: 9, y: 0))
        let clear = image(width: 4, height: 4, color: CGColor(gray: 0, alpha: 0))
        XCTAssertEqual(ImageOps.sRGBColor(of: clear, x: 0, y: 0)?.r, 0)
    }

    @MainActor func testColorSpacesAndPointSizes() throws {
        let gray = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)?.makeImage())
        XCTAssertEqual(ImageOps.workingSpace(of: gray).name, CGColorSpace.sRGB, "unusual color spaces become sRGB")
        let p3 = try XCTUnwrap(ImageOps.context(width: 4, height: 4, colorSpace: CGColorSpace(name: CGColorSpace.displayP3))?.makeImage())
        XCTAssertEqual(ImageOps.workingSpace(of: p3).name, CGColorSpace.displayP3, "wide color is kept")
        XCTAssertEqual(ImageOps.nsImage(image(width: 200, height: 100), scale: 2).size, NSSize(width: 100, height: 50))
    }
}

/// The text extractor's OCR, Quick redact and color values.
final class TextAndColorTests: SnipToolsMacTestCase {
    @MainActor func testOCRReadsLinesInReadingOrder() throws {
        let img = textImage(["Left one", "Right one", "Left two", "Right two"], columns: true)
        let lines = try runAsync(30) { await TextRecognizer.lines(in: img) }
        XCTAssertEqual(lines.map(\.text), ["Left one", "Right one", "Left two", "Right two"])
        XCTAssertEqual(try runAsync(30) { await TextRecognizer.recognize(img) }, "Left one\nRight one\nLeft two\nRight two")
    }

    @MainActor func testTheLineBreakSetting() {
        XCTAssertEqual(TextRecognizer.applyLineBreakSetting("a\nb"), "a\nb")
        Prefs.shared.textRemoveLineBreaks = true
        XCTAssertEqual(TextRecognizer.applyLineBreakSetting("a\nb"), "a b")
    }

    @MainActor func testQuickRedactFindsEmailsAndPhoneNumbersOnly() {
        let s = "Mail a.b@example.com or call +62 812 3456 7890, order 12345"
        let found = QuickRedact.sensitiveRanges(in: s).map { (s as NSString).substring(with: $0) }
        XCTAssertTrue(found.contains("a.b@example.com"))
        XCTAssertTrue(found.contains { $0.contains("812 3456 7890") })
        XCTAssertFalse(found.contains("12345"), "short numbers aren't phone numbers")
        XCTAssertEqual(QuickRedact.digitCount("+62 (812) 3456"), 9)
    }

    @MainActor func testQuickRedactBoxesSitOnTheSensitiveText() throws {
        let img = textImage(["Write to jane@example.com today"])
        let lines = try runAsync(30) { await TextRecognizer.lines(in: img) }
        let boxes = QuickRedact.sensitiveBoxes(in: lines)
        XCTAssertEqual(boxes.count, 1)
        let line = try XCTUnwrap(lines.first)
        XCTAssertLessThan(try XCTUnwrap(boxes.first).width, line.box.width, "only the address, not the whole line")
    }

    @MainActor func testColorValuesInEveryFormat() {
        let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertEqual(ColorText.format(red, as: .hex), "#FF0000")
        XCTAssertEqual(ColorText.format(red, as: .rgb), "rgb(255, 0, 0)")
        XCTAssertEqual(ColorText.format(red, as: .hsl), "hsl(0, 100%, 50%)")
        XCTAssertEqual(ColorText.hsl(r: 0, g: 255, b: 0).0, 120)
        XCTAssertEqual(ColorText.hsl(r: 0, g: 0, b: 255).0, 240)
        XCTAssertEqual(ColorText.hsl(r: 255, g: 0, b: 128).0, 330)
        XCTAssertEqual(ColorText.hsl(r: 200, g: 220, b: 240).1, 57)
        XCTAssertEqual(ColorText.hsl(r: 128, g: 128, b: 128).1, 0)
        let p3 = NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertEqual(ColorText.components(p3).r, 255, "wide colors are clamped into sRGB")
        XCTAssertEqual(ColorFormat.allCases.map(\.title), ["HEX", "RGB", "HSL"])
    }
}

/// File names, temporary files, the log and the settings store.
final class FilesAndSettingsTests: SnipToolsMacTestCase {
    @MainActor func testFileNamesLookLikeMacOSScreenshots() throws {
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 5,
                                                                            hour: 22, minute: 48, second: 13)))
        XCTAssertEqual(FileNames.screenshot(date), "Screenshot 2026-12-05 at 22.48.13")
        XCTAssertEqual(FileNames.recording(date), "Screen Recording 2026-12-05 at 22.48.13")
    }

    @MainActor func testUniqueNamesCountUp() throws {
        let a = TestEnv.scratch.appendingPathComponent("Clip.gif")
        XCTAssertEqual(FileNames.unique(a), a)
        try Data().write(to: a)
        try Data().write(to: TestEnv.scratch.appendingPathComponent("Clip 2.gif"))
        XCTAssertEqual(FileNames.unique(a).lastPathComponent, "Clip 3.gif")
    }

    @MainActor func testTemporaryFilesAreCleanedUpAfterADay() throws {
        let fresh = try XCTUnwrap(TempFiles.writePNG(image(width: 4, height: 4), name: "fresh"))
        let old = try XCTUnwrap(TempFiles.writePNG(image(width: 4, height: 4), name: "old"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-90_000)], ofItemAtPath: old.path)
        TempFiles.cleanUp()
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))

        let blocked = TestEnv.scratch.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        TempFiles.directory = blocked
        XCTAssertNil(TempFiles.writePNG(image(width: 4, height: 4), name: "x"), "a temp folder that can't be made fails gently")
        TempFiles.cleanUp()
    }

    @MainActor func testTheLogKeepsRecentLinesAndStaysSmall() throws {
        Log.info("hello from the tests")
        Log.error("something went wrong")
        XCTAssertTrue(waitForLog("INFO  hello from the tests"))
        XCTAssertTrue(waitForLog("ERROR something went wrong"))

        try Data(count: 2_100_000).write(to: Log.fileURL)
        for i in 0..<200 { Log.info("line \(i)") }
        XCTAssertTrue(waitUntil(10) {
            ((try? FileManager.default.attributesOfItem(atPath: Log.fileURL.path)[.size] as? Int) ?? .max) < 1_000_000
        })
    }

    @MainActor func testSettingsAreStoredAndHaveSensibleDefaults() {
        let p = Prefs.shared
        p.lastKind = .video
        XCTAssertEqual(p.lastKind, .video)
        p.lastVideoTool = .text
        XCTAssertEqual(p.lastVideoTool, .rectangle, "image-only tools are never remembered for video")
        p.lastVideoTool = .window
        XCTAssertEqual(p.lastVideoTool, .window)
        p.toastSeconds = 0
        XCTAssertEqual(p.toastSeconds, 2, "the pop-up stays at least two seconds")
        TestEnv.defaults.removeObject(forKey: "hotkey")
        XCTAssertEqual(p.hotkey, .defaultSnip)
        p.hotkey = TestEnv.testCombo
        XCTAssertEqual(p.hotkey, TestEnv.testCombo)
        p.lastSaveFolder = TestEnv.scratch.appendingPathComponent("gone")
        XCTAssertEqual(p.lastSaveFolder, FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0],
                       "a missing folder falls back to Pictures")
        XCTAssertEqual(p.recordingsFolder.lastPathComponent, "SnipToolsMac")
        XCTAssertEqual(p.recordingsFolder.deletingLastPathComponent().lastPathComponent, "Movies")
        let flags: [ReferenceWritableKeyPath<Prefs, Bool>] = [
            \.autoCopyEdits, \.copyClosesEditor, \.snipsInClipboardHistory, \.showSelectionSize, \.textRemoveLineBreaks,
            \.recordMic, \.recordSystemAudio, \.recordCountdown,
        ]
        for flag in flags {
            p[keyPath: flag] = false
            XCTAssertFalse(p[keyPath: flag])
            p[keyPath: flag] = true
            XCTAssertTrue(p[keyPath: flag])
        }
        p.afterCapture = .editor
        XCTAssertEqual(p.afterCapture, .editor)
        p.colorFormat = .hsl
        XCTAssertEqual(p.colorFormat, .hsl)
        XCTAssertEqual(CaptureTool.allCases.map(\.title),
                       ["Rectangle", "Window", "Full screen", "Freeform", "Text extractor", "Color picker"])
        XCTAssertEqual(CaptureTool.allCases.filter(\.supportsVideo), [.rectangle, .window, .fullscreen])
    }
}
