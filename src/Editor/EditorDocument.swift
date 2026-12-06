import AppKit

enum EditorTool: String {
    case none, pen, highlighter, eraser, shapes, text, crop, textActions

    /// Where the pen, highlighter, shapes and text tools keep their color and size in `Prefs`.
    var colorKey: String {
        switch self {
        case .pen: return "penColor"
        case .highlighter: return "highlighterColor"
        case .shapes: return "shapeColor"
        default: return "textColor"
        }
    }
    var sizeKey: String {
        switch self {
        case .pen: return "penWidth"
        case .highlighter: return "highlighterWidth"
        case .shapes: return "shapeWidth"
        default: return "textSize"
        }
    }
}

enum ShapeKind: String, CaseIterable {
    case rectangle, ellipse, line, arrow
    var symbol: String {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        }
    }
    var title: String { rawValue.capitalized }
}

enum Palette {
    static let colors: [NSColor] = [
        NSColor(srgbRed: 0.93, green: 0.20, blue: 0.20, alpha: 1), // red
        NSColor(srgbRed: 1.00, green: 0.55, blue: 0.10, alpha: 1), // orange
        NSColor(srgbRed: 1.00, green: 0.86, blue: 0.10, alpha: 1), // yellow
        NSColor(srgbRed: 0.20, green: 0.75, blue: 0.30, alpha: 1), // green
        NSColor(srgbRed: 0.10, green: 0.50, blue: 1.00, alpha: 1), // blue
        NSColor(srgbRed: 0.60, green: 0.30, blue: 0.95, alpha: 1), // purple
        NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1), // black
        NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1), // white
    ]
    static func color(_ i: Int) -> NSColor { colors[min(max(i, 0), colors.count - 1)] }
}

/// One mark on the snip. Coordinates are canvas points with a top-left origin, relative to the
/// full (uncropped) image.
struct Annotation {
    enum Kind { case pen, highlighter, shape(ShapeKind), text, redaction }

    var kind: Kind
    var points: [CGPoint] = []          // strokes; shapes use points[0] = start, points[1] = end
    var color: NSColor = .systemRed
    var width: CGFloat = 3
    var filled = false
    var text = ""
    var fontSize: CGFloat = 18
    var rect: CGRect = .zero            // text & redaction bounds

    static let highlighterAlpha: CGFloat = 0.42

    // MARK: Drawing (into a flipped context)

    func draw(in ctx: CGContext) {
        switch kind {
        case .pen:
            guard let path = Annotation.smoothPath(points) else { return }
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(width)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.strokePath()
            if points.count == 1 {
                let p = points[0]
                ctx.setFillColor(color.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - width / 2, y: p.y - width / 2, width: width, height: width))
            }
            ctx.restoreGState()
        case .highlighter:
            guard let path = Annotation.smoothPath(points) else { return }
            ctx.saveGState()
            ctx.setStrokeColor(color.withAlphaComponent(Annotation.highlighterAlpha).cgColor)
            ctx.setLineWidth(width)
            ctx.setLineCap(.square)
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()
        case .shape(let shape):
            guard points.count >= 2 else { return }
            let a = points[0], b = points[1]
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(width)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            switch shape {
            case .rectangle:
                let r = Geometry.rect(a, b)
                if filled {
                    ctx.setFillColor(color.withAlphaComponent(0.25).cgColor)
                    ctx.fill(r)
                }
                ctx.stroke(r)
            case .ellipse:
                let r = Geometry.rect(a, b)
                if filled {
                    ctx.setFillColor(color.withAlphaComponent(0.25).cgColor)
                    ctx.fillEllipse(in: r)
                }
                ctx.strokeEllipse(in: r)
            case .line:
                ctx.move(to: a)
                ctx.addLine(to: b)
                ctx.strokePath()
            case .arrow:
                Annotation.drawArrow(ctx, from: a, to: b, width: width, color: color)
            }
            ctx.restoreGState()
        case .text:
            guard !text.isEmpty else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin],
                                    attributes: Annotation.textAttributes(color: color, size: fontSize))
            NSGraphicsContext.restoreGraphicsState()
        case .redaction:
            ctx.saveGState()
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fill(rect)
            ctx.restoreGState()
        }
    }

    static func textAttributes(color: NSColor, size: CGFloat) -> [NSAttributedString.Key: Any] {
        let shadow = NSShadow()
        shadow.shadowColor = (color.brightnessComponentSafe > 0.6 ? NSColor.black : NSColor.white).withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = .zero
        return [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: color,
            .shadow: shadow,
        ]
    }

    static func drawArrow(_ ctx: CGContext, from a: CGPoint, to b: CGPoint, width: CGFloat, color: NSColor) {
        let len = hypot(b.x - a.x, b.y - a.y)
        guard len > 0.5 else { return }
        let headLen = min(len * 0.6, max(10, width * 4.2))
        let headHalf = headLen * 0.55
        let ux = (b.x - a.x) / len, uy = (b.y - a.y) / len
        let base = CGPoint(x: b.x - ux * headLen, y: b.y - uy * headLen)
        let left = CGPoint(x: base.x - uy * headHalf, y: base.y + ux * headHalf)
        let right = CGPoint(x: base.x + uy * headHalf, y: base.y - ux * headHalf)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.move(to: a)
        ctx.addLine(to: CGPoint(x: base.x + ux * headLen * 0.15, y: base.y + uy * headLen * 0.15))
        ctx.strokePath()
        ctx.setFillColor(color.cgColor)
        ctx.move(to: b)
        ctx.addLine(to: left)
        ctx.addLine(to: right)
        ctx.closePath()
        ctx.fillPath()
    }

    /// Smooth path through the points (quadratic curves between midpoints).
    static func smoothPath(_ pts: [CGPoint]) -> CGPath? {
        guard let first = pts.first else { return nil }
        let path = CGMutablePath()
        path.move(to: first)
        if pts.count == 1 {
            path.addLine(to: first)
            return path
        }
        if pts.count == 2 {
            path.addLine(to: pts[1])
            return path
        }
        for i in 1..<pts.count - 1 {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            path.addQuadCurve(to: mid, control: pts[i])
        }
        path.addLine(to: pts[pts.count - 1])
        return path
    }

    // MARK: Hit testing (eraser)

    func hit(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        switch kind {
        case .pen, .highlighter:
            let t = width / 2 + tolerance
            if points.count == 1 { return hypot(p.x - points[0].x, p.y - points[0].y) <= t }
            for i in 1..<max(points.count, 1) where points.count > 1 {
                if Annotation.distance(p, points[i - 1], points[i]) <= t { return true }
            }
            return false
        case .shape(let shape):
            guard points.count >= 2 else { return false }
            let a = points[0], b = points[1]
            let t = width / 2 + tolerance
            switch shape {
            case .line, .arrow:
                return Annotation.distance(p, a, b) <= t
            case .rectangle:
                let r = Geometry.rect(a, b)
                if filled && r.contains(p) { return true }
                return r.insetBy(dx: -t, dy: -t).contains(p) && !r.insetBy(dx: t, dy: t).contains(p)
            case .ellipse:
                let r = Geometry.rect(a, b)
                guard r.width > 0, r.height > 0 else { return false }
                let nx = (p.x - r.midX) / (r.width / 2), ny = (p.y - r.midY) / (r.height / 2)
                let d = sqrt(nx * nx + ny * ny)
                if filled && d <= 1 { return true }
                let tol = t / max(1, min(r.width, r.height) / 2)
                return abs(d - 1) <= tol
            }
        case .text, .redaction:
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        }
    }

    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        if len2 == 0 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// Area this mark may paint (for redraw invalidation).
    var bounds: CGRect {
        switch kind {
        case .pen, .highlighter, .shape:
            guard let first = points.first else { return .null }
            var r = CGRect(origin: first, size: .zero)
            for p in points { r = r.union(CGRect(origin: p, size: .zero)) }
            let pad = width * 3 + 4
            return r.insetBy(dx: -pad, dy: -pad)
        case .text, .redaction:
            return rect.insetBy(dx: -4, dy: -4)
        }
    }
}

extension NSColor {
    var brightnessComponentSafe: CGFloat {
        (usingColorSpace(.sRGB) ?? self).brightnessComponent
    }
}

/// The snip being edited: base image, crop and marks, with undo.
@MainActor
final class EditorDocument {
    let image: CGImage
    /// Image pixels per canvas point.
    let scale: CGFloat
    let createdAt = Date()
    weak var undoManager: UndoManager?
    var onChange: (() -> Void)?

    struct State {
        var annotations: [Annotation]
        var crop: CGRect
    }

    private(set) var state: State

    var annotations: [Annotation] { state.annotations }
    var crop: CGRect { state.crop }
    var fullSize: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }
    var canvasSize: CGSize { state.crop.size }

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = max(scale, 0.1)
        let full = CGSize(width: CGFloat(image.width) / max(scale, 0.1), height: CGFloat(image.height) / max(scale, 0.1))
        state = State(annotations: [], crop: CGRect(origin: .zero, size: full))
    }

    // MARK: Changes (all undoable)

    func add(_ a: Annotation, actionName: String) {
        change(actionName) { $0.annotations.append(a) }
    }

    func add(_ list: [Annotation], actionName: String) {
        guard !list.isEmpty else { return }
        change(actionName) { $0.annotations.append(contentsOf: list) }
    }

    func remove(indices: IndexSet, actionName: String) {
        guard !indices.isEmpty else { return }
        change(actionName) { s in
            for i in indices.sorted(by: >) where i < s.annotations.count { s.annotations.remove(at: i) }
        }
    }

    func removeAll() {
        guard !state.annotations.isEmpty else { return }
        change("Clear All") { $0.annotations.removeAll() }
    }

    func setCrop(_ r: CGRect) {
        let bounded = r.integral.intersection(CGRect(origin: .zero, size: fullSize))
        guard bounded.width >= 4, bounded.height >= 4, bounded != state.crop else { return }
        change("Crop") { $0.crop = bounded }
    }

    private func change(_ name: String, _ body: (inout State) -> Void) {
        let before = state
        body(&state)
        registerUndo(restoring: before, name: name)
        onChange?()
    }

    private func registerUndo(restoring old: State, name: String) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { doc in
            MainActor.assumeIsolated {
                let current = doc.state
                doc.state = old
                doc.registerUndo(restoring: current, name: name)
                doc.onChange?()
            }
        }
        um.setActionName(name)
    }

    // MARK: Rendering

    /// Draws the base image (with crop offset applied by the caller) into a flipped context.
    func drawBase(in ctx: CGContext) {
        let size = fullSize
        ctx.saveGState()
        // CGContext draws images bottom-up; flip locally so the image is upright in a flipped context.
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(origin: .zero, size: size))
        ctx.restoreGState()
    }

    /// Flattens crop + marks into a new image at full pixel resolution.
    func render() -> CGImage? {
        let crop = state.crop
        if state.annotations.isEmpty && crop == CGRect(origin: .zero, size: fullSize) { return image }
        let w = Int((crop.width * scale).rounded()), h = Int((crop.height * scale).rounded())
        guard let ctx = ImageOps.context(width: w, height: h, colorSpace: ImageOps.workingSpace(of: image)) else {
            return nil
        }
        // Flip to a top-left origin and work in canvas points.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -crop.minX, y: -crop.minY)
        drawBase(in: ctx)
        for a in state.annotations { a.draw(in: ctx) }
        return ctx.makeImage()
    }
}
