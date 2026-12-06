import AppKit
import XCTest
@testable import SnipToolsMac

/// The marks drawn on a snip and the document that holds them (undo, crop, flattening).
final class MarkTests: SnipToolsMacTestCase {
    /// Draws one mark on white (canvas points, top-left origin).
    private func render(_ mark: Annotation) -> NSBitmapImageRep {
        let ctx = ImageOps.context(width: 200, height: 200)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        ctx.translateBy(x: 0, y: 200)
        ctx.scaleBy(x: 1, y: -1)
        mark.draw(in: ctx)
        return NSBitmapImageRep(cgImage: ctx.makeImage()!)
    }

    /// The color a mark leaves at `p`.
    private func paint(_ mark: Annotation, at p: CGPoint) -> NSColor? {
        render(mark).colorAt(x: Int(p.x), y: Int(p.y))
    }

    /// Whether a mark leaves any dark ink at all.
    private func hasInk(_ mark: Annotation) -> Bool {
        let rep = render(mark)
        for y in stride(from: 0, to: 200, by: 2) {
            for x in stride(from: 0, to: 200, by: 2) where (rep.colorAt(x: x, y: y)?.brightnessComponentSafe ?? 1) < 0.3 {
                return true
            }
        }
        return false
    }

    private func mark(_ kind: Annotation.Kind, _ points: [CGPoint] = [], filled: Bool = false) -> Annotation {
        var a = Annotation(kind: kind)
        a.points = points
        a.color = Palette.color(6)
        a.width = 4
        a.filled = filled
        return a
    }

    @MainActor func testEveryKindOfMarkPaintsWhereItShould() {
        let black: (NSColor?) -> Bool = { ($0?.brightnessComponentSafe ?? 1) < 0.3 }
        XCTAssertTrue(black(paint(mark(.pen, [CGPoint(x: 20, y: 20), CGPoint(x: 100, y: 20), CGPoint(x: 180, y: 25)]), at: CGPoint(x: 100, y: 21))))
        XCTAssertTrue(black(paint(mark(.pen, [CGPoint(x: 50, y: 50)]), at: CGPoint(x: 50, y: 50))), "a click leaves a dot")
        XCTAssertFalse(black(paint(mark(.highlighter, [CGPoint(x: 20, y: 60), CGPoint(x: 180, y: 60)]), at: CGPoint(x: 100, y: 60))),
                       "the highlighter is see-through")
        XCTAssertTrue(black(paint(mark(.shape(.rectangle), [CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 120)]), at: CGPoint(x: 20, y: 70))))
        XCTAssertFalse(black(paint(mark(.shape(.rectangle), [CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 120)]), at: CGPoint(x: 70, y: 70))))
        XCTAssertNotEqual(paint(mark(.shape(.rectangle), [CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 120)], filled: true),
                                at: CGPoint(x: 70, y: 70))?.brightnessComponentSafe ?? 1, 1, accuracy: 0.01)
        XCTAssertTrue(black(paint(mark(.shape(.ellipse), [CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 120)], filled: true), at: CGPoint(x: 70, y: 21))))
        XCTAssertTrue(black(paint(mark(.shape(.line), [CGPoint(x: 20, y: 100), CGPoint(x: 180, y: 100)]), at: CGPoint(x: 100, y: 100))))
        XCTAssertTrue(black(paint(mark(.shape(.arrow), [CGPoint(x: 20, y: 150), CGPoint(x: 180, y: 150)]), at: CGPoint(x: 175, y: 150))),
                      "the arrow has a head")
        XCTAssertFalse(black(paint(mark(.shape(.arrow), [CGPoint(x: 20, y: 150), CGPoint(x: 20.2, y: 150)]), at: CGPoint(x: 20, y: 150))),
                       "a zero-length arrow draws nothing")
        XCTAssertFalse(black(paint(mark(.shape(.line), [CGPoint(x: 20, y: 150)]), at: CGPoint(x: 20, y: 150))))
        var text = mark(.text)
        text.text = "Hello"
        text.fontSize = 40
        text.rect = CGRect(x: 10, y: 10, width: 180, height: 60)
        XCTAssertTrue(hasInk(text))
        text.text = ""
        XCTAssertFalse(hasInk(text))
        var redaction = mark(.redaction)
        redaction.rect = CGRect(x: 10, y: 10, width: 50, height: 20)
        XCTAssertTrue(black(paint(redaction, at: CGPoint(x: 30, y: 20))))
        XCTAssertFalse(hasInk(mark(.pen)), "an empty stroke draws nothing")
    }

    @MainActor func testTheEraserHitsMarksNearTheirStrokesOnly() {
        let pen = mark(.pen, [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)])
        XCTAssertTrue(pen.hit(CGPoint(x: 50, y: 5), tolerance: 5))
        XCTAssertFalse(pen.hit(CGPoint(x: 50, y: 20), tolerance: 5))
        XCTAssertTrue(mark(.pen, [CGPoint(x: 10, y: 10)]).hit(CGPoint(x: 12, y: 12), tolerance: 2))
        XCTAssertFalse(mark(.highlighter).hit(.zero, tolerance: 5))

        let line = mark(.shape(.line), [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)])
        XCTAssertTrue(line.hit(CGPoint(x: 50, y: 52), tolerance: 3))
        XCTAssertFalse(mark(.shape(.arrow), [CGPoint(x: 0, y: 0)]).hit(.zero, tolerance: 3))

        let box = mark(.shape(.rectangle), [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)])
        XCTAssertTrue(box.hit(CGPoint(x: 1, y: 50), tolerance: 3))
        XCTAssertFalse(box.hit(CGPoint(x: 50, y: 50), tolerance: 3), "an outline is hit on its edge")
        XCTAssertTrue(mark(.shape(.rectangle), [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)], filled: true)
            .hit(CGPoint(x: 50, y: 50), tolerance: 3), "a filled box is hit anywhere")

        let ellipse = mark(.shape(.ellipse), [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 50)])
        XCTAssertTrue(ellipse.hit(CGPoint(x: 50, y: 1), tolerance: 3))
        XCTAssertFalse(ellipse.hit(CGPoint(x: 50, y: 25), tolerance: 3))
        XCTAssertTrue(mark(.shape(.ellipse), [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 50)], filled: true)
            .hit(CGPoint(x: 50, y: 25), tolerance: 3))
        XCTAssertFalse(mark(.shape(.ellipse), [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 50)]).hit(.zero, tolerance: 3))

        var text = mark(.text)
        text.rect = CGRect(x: 10, y: 10, width: 40, height: 20)
        XCTAssertTrue(text.hit(CGPoint(x: 8, y: 15), tolerance: 3))
        XCTAssertFalse(text.hit(CGPoint(x: 80, y: 80), tolerance: 3))
    }

    @MainActor func testMarksKnowTheAreaTheyPaint() {
        let pen = mark(.pen, [CGPoint(x: 10, y: 10), CGPoint(x: 30, y: 20)])
        XCTAssertTrue(pen.bounds.contains(CGRect(x: 10, y: 10, width: 20, height: 10)))
        XCTAssertTrue(mark(.pen).bounds.isNull)
        var red = mark(.redaction)
        red.rect = CGRect(x: 10, y: 10, width: 10, height: 10)
        XCTAssertEqual(red.bounds, CGRect(x: 6, y: 6, width: 18, height: 18))
        XCTAssertEqual(Annotation.distance(CGPoint(x: 3, y: 4), .zero, .zero), 5)
        XCTAssertNil(Annotation.smoothPath([]))
        XCTAssertNotNil(Annotation.smoothPath([CGPoint(x: 1, y: 1), CGPoint(x: 5, y: 5)]))
    }

    @MainActor func testTextKeepsAReadableOutlineOnAnyColor() {
        let onDark = Annotation.textAttributes(color: .white, size: 18)[.shadow] as? NSShadow
        let onLight = Annotation.textAttributes(color: .black, size: 18)[.shadow] as? NSShadow
        XCTAssertEqual(onDark?.shadowColor?.brightnessComponentSafe ?? 1, 0, accuracy: 0.01)
        XCTAssertEqual(onLight?.shadowColor?.brightnessComponentSafe ?? 0, 1, accuracy: 0.01)
    }

    @MainActor func testToolsPaletteAndShapeNames() {
        XCTAssertEqual(EditorTool.pen.colorKey, "penColor")
        XCTAssertEqual(EditorTool.highlighter.sizeKey, "highlighterWidth")
        XCTAssertEqual(EditorTool.shapes.colorKey, "shapeColor")
        XCTAssertEqual(EditorTool.shapes.sizeKey, "shapeWidth")
        XCTAssertEqual(EditorTool.pen.sizeKey, "penWidth")
        XCTAssertEqual(EditorTool.highlighter.colorKey, "highlighterColor")
        XCTAssertEqual(EditorTool.text.colorKey, "textColor")
        XCTAssertEqual(EditorTool.text.sizeKey, "textSize")
        XCTAssertEqual(ShapeKind.allCases.map(\.symbol), ["rectangle", "circle", "line.diagonal", "arrow.up.right"])
        XCTAssertEqual(ShapeKind.arrow.title, "Arrow")
        XCTAssertEqual(Palette.color(-5), Palette.colors.first)
        XCTAssertEqual(Palette.color(99), Palette.colors.last)
    }
}

final class ShapeRecognizerTests: SnipToolsMacTestCase {
    private func around(_ f: (CGFloat) -> CGPoint, _ n: Int = 40) -> [CGPoint] {
        (0...n).map { f(CGFloat($0) / CGFloat(n)) }
    }

    @MainActor func testAStraightishStrokeBecomesALine() {
        let pts = around { t in CGPoint(x: 10 + t * 200, y: 50 + sin(t * 20) * 2) }
        XCTAssertEqual(ShapeRecognizer.recognize(pts)?.kind, .line)
    }

    @MainActor func testABoxyLoopBecomesARectangle() {
        var pts: [CGPoint] = []
        for x in stride(from: 0.0, through: 200, by: 10) { pts.append(CGPoint(x: x, y: 0)) }
        for y in stride(from: 0.0, through: 100, by: 10) { pts.append(CGPoint(x: 200, y: y)) }
        for x in stride(from: 200.0, through: 0, by: -10) { pts.append(CGPoint(x: x, y: 100)) }
        for y in stride(from: 100.0, through: 4, by: -10) { pts.append(CGPoint(x: 0, y: y)) }
        let r = ShapeRecognizer.recognize(pts)
        XCTAssertEqual(r?.kind, .rectangle)
        XCTAssertEqual(r?.start, CGPoint(x: 0, y: 0))
        XCTAssertEqual(r?.end, CGPoint(x: 200, y: 100))
    }

    @MainActor func testARoundLoopBecomesAnEllipse() {
        let pts = around { t in CGPoint(x: 100 + cos(t * 2 * .pi) * 80, y: 60 + sin(t * 2 * .pi) * 40) }
        XCTAssertEqual(ShapeRecognizer.recognize(pts)?.kind, .ellipse)
    }

    @MainActor func testScribblesAndTinyStrokesStayAsTheyAre() {
        XCTAssertNil(ShapeRecognizer.recognize([CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 50)]))
        XCTAssertNil(ShapeRecognizer.recognize(around { t in CGPoint(x: t * 5, y: t * 5) }), "too small")
        XCTAssertNil(ShapeRecognizer.recognize(around { t in CGPoint(x: t * 200, y: (t * 10).truncatingRemainder(dividingBy: 2) * 60) }),
                     "a zig-zag isn't a shape")
        XCTAssertNil(ShapeRecognizer.recognize(around { t in CGPoint(x: 100 + cos(t * 2 * .pi) * 80, y: 60 + sin(t * 4 * .pi) * 40) }),
                     "a figure eight isn't a shape")
    }

    @MainActor func testShiftSnapsLinesTo45DegreesAndBoxesToTheOppositeCorner() {
        let p = CanvasView.snapAngle(from: .zero, to: CGPoint(x: 100, y: 10))
        XCTAssertEqual(p.y, 0, accuracy: 0.001)
        XCTAssertEqual(p.x, hypot(100, 10), accuracy: 0.001)
        let box = CGRect(x: 0, y: 0, width: 10, height: 10)
        XCTAssertEqual(box.corner(oppositeTo: .zero), CGPoint(x: 10, y: 10))
        XCTAssertEqual(box.corner(oppositeTo: CGPoint(x: 10, y: 10)), .zero)
    }
}

final class EditorDocumentTests: SnipToolsMacTestCase {
    @MainActor func testChangesAreUndoableAndFlattenIntoTheImage() {
        let doc = EditorDocument(image: image(width: 200, height: 100, color: CGColor(gray: 1, alpha: 1)), scale: 2)
        let undo = UndoManager()
        undo.groupsByEvent = false
        doc.undoManager = undo
        var changes = 0
        doc.onChange = { changes += 1 }
        func step(_ body: () -> Void) {
            undo.beginUndoGrouping()
            body()
            undo.endUndoGrouping()
        }
        XCTAssertEqual(doc.fullSize, CGSize(width: 100, height: 50))
        XCTAssertTrue(doc.render() === doc.image, "nothing to flatten yet")

        var red = Annotation(kind: .redaction)
        red.rect = CGRect(x: 0, y: 0, width: 20, height: 20)
        step { doc.add(red, actionName: "Redact") }
        XCTAssertEqual(undo.undoActionName, "Redact")
        let flat = NSBitmapImageRep(cgImage: doc.render()!)
        XCTAssertEqual(flat.pixelsWide, 200)
        XCTAssertLessThan(flat.colorAt(x: 10, y: 10)?.brightnessComponentSafe ?? 1, 0.1)

        step { doc.setCrop(CGRect(x: 10, y: 5, width: 50.4, height: 30)) }
        XCTAssertEqual(doc.crop, CGRect(x: 10, y: 5, width: 51, height: 30))
        XCTAssertEqual(doc.canvasSize, CGSize(width: 51, height: 30))
        XCTAssertEqual(doc.render()?.width, 102)
        doc.setCrop(CGRect(x: 0, y: 0, width: 2, height: 2))
        XCTAssertEqual(doc.crop.width, 51, "a crop smaller than 4 points is ignored")

        undo.undo()
        XCTAssertEqual(doc.crop.size, doc.fullSize)
        undo.redo()
        XCTAssertEqual(doc.crop.width, 51)

        step { doc.add([Annotation(kind: .pen), Annotation(kind: .text)], actionName: "Marks") }
        doc.add([], actionName: "Nothing")
        XCTAssertEqual(doc.annotations.count, 3)
        step { doc.remove(indices: [1, 7], actionName: "Erase") }
        doc.remove(indices: [], actionName: "Nothing")
        XCTAssertEqual(doc.annotations.count, 2)
        step { doc.removeAll() }
        XCTAssertTrue(doc.annotations.isEmpty)
        doc.removeAll()
        XCTAssertEqual(changes, 7, "changes that change nothing aren't announced")
    }

    @MainActor func testATinyScaleIsKeptSane() {
        let doc = EditorDocument(image: image(width: 10, height: 10), scale: 0)
        XCTAssertEqual(doc.scale, 0.1)
    }
}
