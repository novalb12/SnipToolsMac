import AppKit
import Carbon.HIToolbox
import VisionKit

/// The editor canvas: shows the snip (or, while cropping, the whole image) and handles drawing.
/// Coordinates: flipped (top-left origin); "document" coordinates are relative to the full,
/// uncropped image, view coordinates are offset by the crop origin.
@MainActor
final class CanvasView: NSView, NSTextViewDelegate, NSDraggingSource {
    var document: EditorDocument {
        didSet { documentReplaced() }
    }
    var onChange: (() -> Void)?
    var onRequestClose: (() -> Void)?
    /// Short confirmation shown over the canvas ("Text copied", "Redacted 2 items"…).
    var onFlash: ((String) -> Void)?

    private(set) var tool: EditorTool = .none

    private let imageView = PassthroughView()
    private let inkView = InkView()

    // In-progress state
    private var draft: Annotation?
    private var erasedIndices = IndexSet()
    private var pendingCrop: CGRect?
    private var cropDrag: CropDrag?
    private var textEditor: InlineTextEditor?
    private var textOrigin: CGPoint = .zero
    private var dragOutStart: NSPoint?
    private var eraserPoint: CGPoint?
    private var holdTimer: Timer?
    private var snappedToShape = false

    // Live Text
    private let analyzer = ImageAnalyzer()
    private var overlay: ImageAnalysisOverlayView?
    private var analysisTask: Task<Void, Never>?

    init(document: EditorDocument) {
        self.document = document
        super.init(frame: NSRect(origin: .zero, size: document.canvasSize))
        wantsLayer = true
        // Layer-hosting view: we own its layer, so AppKit never redraws over the image contents.
        let imageLayer = CALayer()
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .linear
        imageView.layer = imageLayer
        imageView.wantsLayer = true
        inkView.canvas = self
        addSubview(imageView)
        addSubview(inkView)
        documentReplaced()
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var zoom: CGFloat { enclosingScrollView?.magnification ?? 1 }

    /// Offset between document and view coordinates.
    var origin: CGPoint { tool == .crop ? .zero : document.crop.origin }

    private func documentReplaced() {
        document.onChange = { [weak self] in
            self?.layoutForCrop()
            self?.inkView.needsDisplay = true
            self?.onChange?()
        }
        imageView.layer?.contents = document.image
        imageView.layer?.contentsScale = document.scale
        draft = nil
        pendingCrop = nil
        removeLiveText()
        if tool == .crop || tool == .textActions { tool = .none }
        layoutForCrop()
        inkView.needsDisplay = true
    }

    /// Sizes the canvas to the crop (or the full image while cropping).
    func layoutForCrop() {
        let full = document.fullSize
        let size = tool == .crop ? full : document.canvasSize
        setFrameSize(size)
        let o = origin
        imageView.frame = CGRect(x: -o.x, y: -o.y, width: full.width, height: full.height)
        inkView.frame = bounds
        overlay?.frame = bounds
        window?.invalidateCursorRects(for: self)
    }

    func toDocument(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x + origin.x, y: p.y + origin.y)
    }

    // MARK: Tools

    func setTool(_ newTool: EditorTool) {
        guard newTool != tool else {
            if newTool == .crop { applyCrop() }
            return
        }
        endInteractions()
        let wasCrop = tool == .crop
        if tool == .textActions { removeLiveText() }
        tool = newTool
        if wasCrop || newTool == .crop {
            if newTool == .crop { pendingCrop = document.crop }
            layoutForCrop()
            if newTool == .crop {
                // Keep the current crop where it was on screen.
                scroll(CGPoint(x: document.crop.minX, y: document.crop.minY))
            }
        }
        if newTool == .textActions { startLiveText() }
        window?.invalidateCursorRects(for: self)
        inkView.needsDisplay = true
    }

    func toolSettingsChanged() {
        window?.invalidateCursorRects(for: self)
    }

    /// Finishes anything half-done (text being typed, a crop being adjusted).
    func endInteractions() {
        holdTimer?.invalidate()
        holdTimer = nil
        commitText()
        if tool == .crop { applyCrop() }
        draft = nil
        cropDrag = nil
        inkView.needsDisplay = true
    }

    func clearAll() {
        endInteractions()
        document.removeAll()
    }

    // MARK: Cursor

    override func resetCursorRects() {
        let cursor: NSCursor
        switch tool {
        case .none: cursor = .arrow
        case .pen: cursor = DotCursor.make(diameter: CGFloat(Prefs.shared.double(tool.sizeKey)) * zoom,
                                           color: Palette.color(Prefs.shared.int(tool.colorKey)))
        case .highlighter: cursor = DotCursor.make(diameter: CGFloat(Prefs.shared.double(tool.sizeKey)) * zoom,
                                                   color: Palette.color(Prefs.shared.int(tool.colorKey)).withAlphaComponent(0.5),
                                                   square: true)
        case .eraser: cursor = DotCursor.ring(diameter: 18)
        case .shapes, .crop: cursor = .crosshair
        case .text: cursor = .iBeam
        case .textActions: cursor = .iBeam
        }
        addCursorRect(visibleRect, cursor: cursor)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = toDocument(event)
        if textEditor != nil {
            commitText()
            if tool == .text { return }
        }
        switch tool {
        case .none:
            dragOutStart = event.locationInWindow
        case .pen, .highlighter:
            var a = Annotation(kind: tool == .pen ? .pen : .highlighter)
            a.points = [p]
            a.color = Palette.color(Prefs.shared.int(tool.colorKey))
            a.width = CGFloat(Prefs.shared.double(tool.sizeKey))
            draft = a
            snappedToShape = false
        case .eraser:
            erasedIndices = []
            erase(at: p)
        case .shapes:
            let kind = ShapeKind(rawValue: Prefs.shared.string("shapeKind")) ?? .rectangle
            var a = Annotation(kind: .shape(kind))
            a.points = [p, p]
            a.color = Palette.color(Prefs.shared.int(tool.colorKey))
            a.width = CGFloat(Prefs.shared.double(tool.sizeKey))
            a.filled = Prefs.shared.bool("shapeFill") && (kind == .rectangle || kind == .ellipse)
            draft = a
        case .text:
            beginText(at: p)
        case .crop:
            beginCropDrag(at: p)
        case .textActions:
            break
        }
        inkView.needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = toDocument(event)
        switch tool {
        case .none:
            if let start = dragOutStart {
                let q = event.locationInWindow
                if hypot(q.x - start.x, q.y - start.y) > 5 {
                    dragOutStart = nil
                    beginDragOut(event)
                }
            }
        case .pen, .highlighter:
            guard !snappedToShape, var a = draft, let last = a.points.last else { return }
            let minStep = 0.6 / max(zoom, 0.1)
            if hypot(p.x - last.x, p.y - last.y) >= minStep {
                if tool == .highlighter, event.modifierFlags.contains(.shift), let first = a.points.first {
                    // Shift: straight highlighter line.
                    a.points = [first, CGPoint(x: p.x, y: first.y)]
                } else {
                    a.points.append(p)
                }
                draft = a
                inkView.setNeedsDisplay(a.bounds.offsetBy(dx: -origin.x, dy: -origin.y))
                if tool == .pen { restartHoldTimer() }
            }
        case .eraser:
            eraser(moveTo: p)
            erase(at: p)
        case .shapes:
            guard var a = draft, let start = a.points.first else { return }
            var end = p
            if event.modifierFlags.contains(.shift) {
                if case .shape(let k) = a.kind, k == .line || k == .arrow {
                    end = CanvasView.snapAngle(from: start, to: p)
                } else {
                    end = Geometry.squareRect(start, p).corner(oppositeTo: start)
                }
            }
            a.points = [start, end]
            draft = a
            inkView.needsDisplay = true
        case .crop:
            updateCropDrag(to: p, square: event.modifierFlags.contains(.shift))
        default:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragOutStart = nil
        holdTimer?.invalidate()
        holdTimer = nil
        switch tool {
        case .pen, .highlighter:
            if let a = draft {
                document.add(a, actionName: snappedToShape ? "Shape" : (tool == .pen ? "Pen" : "Highlighter"))
            }
            draft = nil
            snappedToShape = false
        case .eraser:
            if !erasedIndices.isEmpty {
                document.remove(indices: erasedIndices, actionName: "Erase")
            }
            erasedIndices = []
        case .shapes:
            if let a = draft, a.points.count == 2,
               hypot(a.points[1].x - a.points[0].x, a.points[1].y - a.points[0].y) > 2 {
                document.add(a, actionName: "Shape")
            }
            draft = nil
        case .crop:
            cropDrag = nil
        default:
            break
        }
        inkView.needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        if tool == .eraser { eraser(moveTo: toDocument(event)) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    override func mouseExited(with event: NSEvent) {
        eraserPoint = nil
        inkView.needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Escape: // leave crop / text actions first, otherwise close (Shottr-style)
            if tool == .crop {
                cropCancel()
            } else if tool == .textActions {
                setTool(.none)
                onChange?()
            } else if Prefs.shared.escClosesEditor {
                onRequestClose?()
            } else if tool != .none {
                setTool(.none)
                onChange?()
            }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if tool == .crop {
                applyCrop()
                setTool(.none)
                onChange?()
            }
        case kVK_Delete, kVK_ForwardDelete: // does nothing, but doesn't beep either
            break
        default:
            super.keyDown(with: event)
        }
    }

    // MARK: Draw and hold → shape

    private func restartHoldTimer() {
        holdTimer?.invalidate()
        let t = Timer(timeInterval: 0.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.snapDraftToShape() }
        }
        RunLoop.current.add(t, forMode: .common)
        holdTimer = t
    }

    private func snapDraftToShape() {
        holdTimer = nil
        guard tool == .pen, !snappedToShape, let a = draft, case .pen = a.kind,
              let r = ShapeRecognizer.recognize(a.points) else { return }
        var shape = Annotation(kind: .shape(r.kind))
        shape.points = [r.start, r.end]
        shape.color = a.color
        shape.width = a.width
        draft = shape
        snappedToShape = true
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        inkView.needsDisplay = true
    }

    // MARK: Eraser

    private func eraser(moveTo p: CGPoint) {
        eraserPoint = p
        inkView.needsDisplay = true
    }

    private func erase(at p: CGPoint) {
        let tol = 7 / max(zoom, 0.1)
        for (i, a) in document.annotations.enumerated() where !erasedIndices.contains(i) {
            if a.hit(p, tolerance: tol) { erasedIndices.insert(i) }
        }
        inkView.needsDisplay = true
    }

    var hiddenIndices: IndexSet { erasedIndices }
    var draftAnnotation: Annotation? { draft }
    var eraserCursorPoint: CGPoint? { tool == .eraser ? eraserPoint : nil }
    var cropRectForDrawing: CGRect? { tool == .crop ? pendingCrop : nil }
    var currentZoom: CGFloat { zoom }

    // MARK: Text

    private func beginText(at p: CGPoint) {
        let size = CGFloat(Prefs.shared.double(EditorTool.text.sizeKey))
        let color = Palette.color(Prefs.shared.int(EditorTool.text.colorKey))
        let editor = InlineTextEditor(frame: NSRect(x: p.x - origin.x, y: p.y - origin.y - size * 0.6,
                                                    width: 40, height: size * 1.5))
        editor.configure(color: color, size: size)
        editor.delegate = self
        editor.onCommit = { [weak self] in self?.commitText() }
        addSubview(editor)
        window?.makeFirstResponder(editor)
        textEditor = editor
        textOrigin = CGPoint(x: p.x, y: p.y - size * 0.6)
    }

    func commitText() {
        guard let editor = textEditor else { return }
        textEditor = nil
        let text = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let size = editor.fontSize
        let color = editor.textColor ?? .systemRed
        editor.removeFromSuperview()
        window?.makeFirstResponder(self)
        guard !text.isEmpty else { return }
        var a = Annotation(kind: .text)
        a.text = text
        a.fontSize = size
        a.color = color
        let attrs = Annotation.textAttributes(color: color, size: size)
        let bounds = (text as NSString).boundingRect(with: NSSize(width: 4000, height: 4000),
                                                     options: [.usesLineFragmentOrigin], attributes: attrs)
        a.rect = CGRect(x: textOrigin.x + editor.textContainerInset.width + (editor.textContainer?.lineFragmentPadding ?? 0),
                        y: textOrigin.y + editor.textContainerInset.height,
                        width: ceil(bounds.width) + 4, height: ceil(bounds.height) + 2)
        document.add(a, actionName: "Text")
    }

    func textDidChange(_ notification: Notification) {
        textEditor?.fitToText()
    }

    // MARK: Crop

    private enum CropHandle { case move, n, s, e, w, ne, nw, se, sw, new }
    private struct CropDrag {
        let handle: CropHandle
        let start: CGPoint
        let original: CGRect
    }

    private func beginCropDrag(at p: CGPoint) {
        guard let r = pendingCrop else { return }
        let t = 10 / max(zoom, 0.1)
        let nearL = abs(p.x - r.minX) < t, nearR = abs(p.x - r.maxX) < t
        let nearT = abs(p.y - r.minY) < t, nearB = abs(p.y - r.maxY) < t
        let inX = p.x > r.minX - t && p.x < r.maxX + t, inY = p.y > r.minY - t && p.y < r.maxY + t
        let handle: CropHandle
        switch (nearL, nearR, nearT, nearB) {
        case (true, _, true, _): handle = .nw
        case (_, true, true, _): handle = .ne
        case (true, _, _, true): handle = .sw
        case (_, true, _, true): handle = .se
        case (true, _, _, _) where inY: handle = .w
        case (_, true, _, _) where inY: handle = .e
        case (_, _, true, _) where inX: handle = .n
        case (_, _, _, true) where inX: handle = .s
        default: handle = r.contains(p) ? .move : .new
        }
        cropDrag = CropDrag(handle: handle, start: p, original: r)
    }

    private func updateCropDrag(to raw: CGPoint, square: Bool) {
        guard let d = cropDrag else { return }
        let full = CGRect(origin: .zero, size: document.fullSize)
        let p = Geometry.clamp(raw, to: full)
        var r = d.original
        let minSide: CGFloat = 8
        switch d.handle {
        case .move:
            var o = CGPoint(x: r.minX + p.x - d.start.x, y: r.minY + p.y - d.start.y)
            o.x = min(max(o.x, 0), full.width - r.width)
            o.y = min(max(o.y, 0), full.height - r.height)
            r.origin = o
        case .new:
            r = square ? Geometry.squareRect(d.start, p) : Geometry.rect(d.start, p)
        case .n: r = CGRect(x: r.minX, y: min(p.y, r.maxY - minSide), width: r.width, height: r.maxY - min(p.y, r.maxY - minSide))
        case .s: r = CGRect(x: r.minX, y: r.minY, width: r.width, height: max(p.y - r.minY, minSide))
        case .w: r = CGRect(x: min(p.x, r.maxX - minSide), y: r.minY, width: r.maxX - min(p.x, r.maxX - minSide), height: r.height)
        case .e: r = CGRect(x: r.minX, y: r.minY, width: max(p.x - r.minX, minSide), height: r.height)
        case .nw: r = Geometry.rect(CGPoint(x: min(p.x, r.maxX - minSide), y: min(p.y, r.maxY - minSide)), CGPoint(x: r.maxX, y: r.maxY))
        case .ne: r = Geometry.rect(CGPoint(x: max(p.x, r.minX + minSide), y: min(p.y, r.maxY - minSide)), CGPoint(x: r.minX, y: r.maxY))
        case .sw: r = Geometry.rect(CGPoint(x: min(p.x, r.maxX - minSide), y: max(p.y, r.minY + minSide)), CGPoint(x: r.maxX, y: r.minY))
        case .se: r = Geometry.rect(CGPoint(x: max(p.x, r.minX + minSide), y: max(p.y, r.minY + minSide)), CGPoint(x: r.minX, y: r.minY))
        }
        pendingCrop = r.intersection(full)
        inkView.needsDisplay = true
    }

    private func applyCrop() {
        guard tool == .crop, let r = pendingCrop else { return }
        pendingCrop = nil
        tool = .none
        if r.width >= 4, r.height >= 4 {
            document.setCrop(r)   // triggers layout via onChange
        }
        layoutForCrop()
        inkView.needsDisplay = true
    }

    func cropDone() {
        applyCrop()
        setTool(.none)
        onChange?()
    }

    func cropCancel() {
        pendingCrop = nil
        tool = .none
        layoutForCrop()
        inkView.needsDisplay = true
        onChange?()
    }

    func cropReset() {
        pendingCrop = CGRect(origin: .zero, size: document.fullSize)
        inkView.needsDisplay = true
    }

    // MARK: Live Text (Text actions)

    private func startLiveText() {
        let ov = ImageAnalysisOverlayView()
        ov.frame = bounds
        ov.autoresizingMask = [.width, .height]
        ov.preferredInteractionTypes = .textSelection
        ov.isSupplementaryInterfaceHidden = true   // our command bar has the text actions
        ov.delegate = LiveTextDelegate.shared
        addSubview(ov, positioned: .above, relativeTo: inkView)
        overlay = ov
        let image = baseCroppedImage()
        analysisTask?.cancel()
        analysisTask = Task { @MainActor [weak self] in
            guard let self, let image else { return }
            do {
                let config = ImageAnalyzer.Configuration([.text])
                let analysis = try await self.analyzer.analyze(image, orientation: .up, configuration: config)
                guard !Task.isCancelled, let ov = self.overlay else { return }
                ov.analysis = analysis
                ov.selectableItemsHighlighted = true
            } catch {
                Log.error("Live Text analysis failed: \(error)")
            }
        }
    }

    private func removeLiveText() {
        analysisTask?.cancel()
        analysisTask = nil
        overlay?.removeFromSuperview()
        overlay = nil
    }

    /// The visible part of the base image (no marks) — what Live Text and OCR read.
    func baseCroppedImage() -> CGImage? {
        let c = document.crop
        let px = CGRect(x: c.minX * document.scale, y: c.minY * document.scale,
                        width: c.width * document.scale, height: c.height * document.scale)
        return ImageOps.crop(document.image, to: px)
    }

    func copySelectedTextIfAny() -> Bool {
        guard let ov = overlay, ov.hasActiveTextSelection else { return false }
        let text = ov.selectedText
        guard !text.isEmpty else { return false }
        Clipboard.shared.copy(text: text)
        return true
    }

    func copyAllText() {
        if let ov = overlay, let analysis = ov.analysis, !analysis.transcript.isEmpty {
            Clipboard.shared.copy(text: TextRecognizer.applyLineBreakSetting(analysis.transcript))
            onFlash?("Text copied")
            return
        }
        guard let image = baseCroppedImage() else { return }
        Task { @MainActor in
            let text = await TextRecognizer.recognize(image)
            if text.isEmpty {
                NSSound.beep()
                self.onFlash?("No text found")
            } else {
                Clipboard.shared.copy(text: TextRecognizer.applyLineBreakSetting(text))
                self.onFlash?("Text copied")
            }
        }
    }

    /// Blacks out email addresses and phone numbers.
    func quickRedact() {
        guard let image = baseCroppedImage() else { return }
        let crop = document.crop
        Task { @MainActor in
            let lines = await TextRecognizer.lines(in: image)
            let boxes = QuickRedact.sensitiveBoxes(in: lines)
            guard !boxes.isEmpty else {
                NSSound.beep()
                self.onFlash?("No emails or phone numbers found")
                return
            }
            let marks: [Annotation] = boxes.map { b in
                var a = Annotation(kind: .redaction)
                // Vision box: normalised, bottom-left origin → document points.
                a.rect = CGRect(x: crop.minX + b.minX * crop.width,
                                y: crop.minY + (1 - b.maxY) * crop.height,
                                width: b.width * crop.width,
                                height: b.height * crop.height).insetBy(dx: -2, dy: -2)
                return a
            }
            self.document.add(marks, actionName: "Quick Redact")
            self.onFlash?(marks.count == 1 ? "Redacted 1 item" : "Redacted \(marks.count) items")
        }
    }

    // MARK: Drag the snip out (no tool selected)

    private func beginDragOut(_ event: NSEvent) {
        guard let img = document.render(),
              let url = TempFiles.writePNG(img, name: FileNames.screenshot(document.createdAt)) else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let thumbSize = Geometry.fit(document.canvasSize, in: CGSize(width: 220, height: 160))
        let p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - thumbSize.width / 2, y: p.y - thumbSize.height / 2,
                                     width: thumbSize.width, height: thumbSize.height),
                              contents: ImageOps.nsImage(img, scale: document.scale))
        Outside.drag(self, item, event)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    // MARK: Helpers

    static func snapAngle(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        let angle = atan2(dy, dx)
        let step = CGFloat.pi / 4
        let snapped = (angle / step).rounded() * step
        return CGPoint(x: a.x + cos(snapped) * len, y: a.y + sin(snapped) * len)
    }
}

/// Transparent layer that draws marks, the draft mark, the eraser ring and the crop UI.
final class InkView: NSView {
    weak var canvas: CanvasView?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let doc = canvas.document
        let o = canvas.origin
        ctx.saveGState()
        ctx.translateBy(x: -o.x, y: -o.y)
        let hidden = canvas.hiddenIndices
        for (i, a) in doc.annotations.enumerated() where !hidden.contains(i) {
            a.draw(in: ctx)
        }
        canvas.draftAnnotation?.draw(in: ctx)

        let z = max(canvas.currentZoom, 0.05)
        if let p = canvas.eraserCursorPoint {
            let r = 9 / z
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2.5 / z)
            ctx.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(1 / z)
            ctx.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }

        if let crop = canvas.cropRectForDrawing {
            let full = CGRect(origin: .zero, size: doc.fullSize)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
            let path = CGMutablePath()
            path.addRect(full)
            path.addRect(crop)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.5 / z)
            ctx.stroke(crop)
            // Rule-of-thirds guides
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(1 / z)
            for i in 1...2 {
                let x = crop.minX + crop.width * CGFloat(i) / 3
                let y = crop.minY + crop.height * CGFloat(i) / 3
                ctx.move(to: CGPoint(x: x, y: crop.minY)); ctx.addLine(to: CGPoint(x: x, y: crop.maxY))
                ctx.move(to: CGPoint(x: crop.minX, y: y)); ctx.addLine(to: CGPoint(x: crop.maxX, y: y))
            }
            ctx.strokePath()
            // Corner (L-shaped) and edge handles, centred on the crop outline.
            let hs = 16 / z, ht = 4 / z
            ctx.setFillColor(NSColor.white.cgColor)
            let corners: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (crop.minX, crop.minY, 1, 1), (crop.maxX, crop.minY, -1, 1),
                (crop.minX, crop.maxY, 1, -1), (crop.maxX, crop.maxY, -1, -1),
            ]
            for (x, y, dx, dy) in corners {
                ctx.fill(Geometry.rect(CGPoint(x: x - dx * ht / 2, y: y - ht / 2), CGPoint(x: x + dx * hs, y: y + ht / 2)))
                ctx.fill(Geometry.rect(CGPoint(x: x - ht / 2, y: y - dy * ht / 2), CGPoint(x: x + ht / 2, y: y + dy * hs)))
            }
            for y in [crop.minY, crop.maxY] {
                ctx.fill(CGRect(x: crop.midX - hs / 2, y: y - ht / 2, width: hs, height: ht))
            }
            for x in [crop.minX, crop.maxX] {
                ctx.fill(CGRect(x: x - ht / 2, y: crop.midY - hs / 2, width: ht, height: hs))
            }
        }
        ctx.restoreGState()
    }
}

/// Text box used while typing a text mark.
final class InlineTextEditor: NSTextView {
    var onCommit: (() -> Void)?
    private(set) var fontSize: CGFloat = 18

    func configure(color: NSColor, size: CGFloat) {
        fontSize = size
        drawsBackground = false
        isRichText = false
        allowsUndo = true
        isVerticallyResizable = false
        isHorizontallyResizable = false
        textContainerInset = NSSize(width: 2, height: 2)
        textContainer?.lineFragmentPadding = 2
        textContainer?.widthTracksTextView = false
        textContainer?.containerSize = NSSize(width: 4000, height: 4000)
        font = .systemFont(ofSize: size, weight: .semibold)
        textColor = color
        insertionPointColor = color
        typingAttributes = Annotation.textAttributes(color: color, size: size)
        focusRingType = .none
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor
        layer?.cornerRadius = 3
    }

    func fitToText() {
        guard let lm = layoutManager, let tc = textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let w = max(40, ceil(used.width) + textContainerInset.width * 2 + 8)
        let h = max(fontSize * 1.5, ceil(used.height) + textContainerInset.height * 2)
        setFrameSize(NSSize(width: w, height: h))
    }

    override func cancelOperation(_ sender: Any?) { onCommit?() }

    override func keyDown(with event: NSEvent) {
        // ⌘↩ commits; plain ↩ makes a new line.
        if Int(event.keyCode) == kVK_Return && event.modifierFlags.contains(.command) {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }
}

/// Cursors for the pen, highlighter and eraser.
enum DotCursor {
    static func make(diameter: CGFloat, color: NSColor, square: Bool = false) -> NSCursor {
        let d = min(max(diameter, 4), 64)
        let size = NSSize(width: d + 4, height: d + 4)
        let img = NSImage(size: size, flipped: false) { rect in
            let r = rect.insetBy(dx: 2, dy: 2)
            let path = square ? NSBezierPath(rect: NSRect(x: r.minX, y: r.midY - r.height / 4, width: r.width, height: r.height / 2))
                              : NSBezierPath(ovalIn: r)
            color.setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.9).setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }

    static func ring(diameter: CGFloat) -> NSCursor {
        let size = NSSize(width: diameter + 4, height: diameter + 4)
        let img = NSImage(size: size, flipped: false) { rect in
            let r = rect.insetBy(dx: 2, dy: 2)
            let path = NSBezierPath(ovalIn: r)
            NSColor.white.setStroke()
            path.lineWidth = 2.5
            path.stroke()
            NSColor.black.setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }
}

/// VisionKit needs a delegate to know where the image sits inside the overlay; our overlay
/// always covers exactly the visible image, so it's the unit rect.
final class LiveTextDelegate: NSObject, ImageAnalysisOverlayViewDelegate {
    static let shared = LiveTextDelegate()
    func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect {
        CGRect(x: 0, y: 0, width: 1, height: 1)
    }
}

extension CGRect {
    /// The corner of this rect diagonally opposite `p` (used for shift-constrained shapes).
    func corner(oppositeTo p: CGPoint) -> CGPoint {
        CGPoint(x: abs(minX - p.x) < abs(maxX - p.x) ? maxX : minX,
                y: abs(minY - p.y) < abs(maxY - p.y) ? maxY : minY)
    }
}
