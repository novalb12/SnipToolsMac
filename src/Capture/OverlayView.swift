import AppKit
import QuartzCore

/// Full-screen, borderless panel that hosts one display's overlay.
final class OverlayPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isMovable = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Draws one display's frozen image, the dimming, the selection and the color loupe, and
/// forwards mouse/keyboard input to the session in global (AppKit) coordinates.
final class OverlayView: NSView {
    weak var session: CaptureSession?
    let surfaceIndex: Int
    /// AppKit global frame of the display.
    let displayFrame: CGRect

    private let imageLayer = CALayer()
    private let dimLayer = CAShapeLayer()
    private let outlineLayer = CAShapeLayer()
    private let outlineShadowLayer = CAShapeLayer()
    private let sizeLabel = CATextLayer()
    private let sizeBackground = CALayer()
    private let busyLabel = CATextLayer()
    private let busyBackground = CALayer()
    private let loupe = LoupeLayer()
    private var trackingArea: NSTrackingArea?

    /// Layer-hosting child that holds all drawing layers. Subviews (the toolbar) sit above it.
    private let host = PassthroughView()

    init(frame: NSRect, displayFrame: CGRect, surfaceIndex: Int, scale: CGFloat) {
        self.displayFrame = displayFrame
        self.surfaceIndex = surfaceIndex
        super.init(frame: frame)
        wantsLayer = true

        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        let root = CALayer()
        root.frame = bounds
        root.masksToBounds = true
        host.layer = root
        host.wantsLayer = true
        addSubview(host)

        imageLayer.frame = bounds
        imageLayer.contentsGravity = .resize
        imageLayer.contentsScale = scale
        imageLayer.magnificationFilter = .nearest
        imageLayer.minificationFilter = .linear

        dimLayer.frame = bounds
        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = NSColor.black.withAlphaComponent(0.42).cgColor

        outlineShadowLayer.frame = bounds
        outlineShadowLayer.fillColor = nil
        outlineShadowLayer.strokeColor = NSColor.black.withAlphaComponent(0.35).cgColor
        outlineShadowLayer.lineWidth = 3

        outlineLayer.frame = bounds
        outlineLayer.fillColor = nil
        outlineLayer.strokeColor = NSColor.white.cgColor
        outlineLayer.lineWidth = 1.2

        for l in [sizeBackground, busyBackground] {
            l.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
            l.cornerRadius = 5
            l.isHidden = true
        }
        for t in [sizeLabel, busyLabel] {
            t.contentsScale = scale
            t.fontSize = 11.5
            t.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            t.foregroundColor = NSColor.white.cgColor
            t.alignmentMode = .center
            t.isHidden = true
        }
        busyLabel.fontSize = 13
        busyLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)

        loupe.contentsScale = scale
        loupe.isHidden = true

        for l in [imageLayer, dimLayer, outlineShadowLayer, outlineLayer, sizeBackground, sizeLabel,
                  busyBackground, busyLabel, loupe] as [CALayer] {
            root.addSublayer(l)
        }
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isFlipped: Bool { false }

    func setFrozenImage(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds,
                               options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    // MARK: Coordinates

    private func global(_ event: NSEvent) -> CGPoint {
        guard let window else { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }

    /// Global rect → this view's coordinates.
    private func local(_ r: CGRect) -> CGRect {
        r.offsetBy(dx: -displayFrame.minX, dy: -displayFrame.minY)
    }

    private func local(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - displayFrame.minX, y: p.y - displayFrame.minY)
    }

    // MARK: Events

    override func mouseMoved(with event: NSEvent) { session?.mouseMoved(to: global(event)) }
    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        session?.mouseDown(at: global(event), surface: surfaceIndex)
    }
    override func mouseDragged(with event: NSEvent) { session?.mouseDragged(to: global(event)) }
    override func mouseUp(with event: NSEvent) { session?.mouseUp(at: global(event)) }
    override func rightMouseDown(with event: NSEvent) { session?.cancel() }
    override func keyDown(with event: NSEvent) {
        if session?.keyDown(event) != true { super.keyDown(with: event) }
    }
    override func keyUp(with event: NSEvent) { session?.keyUp(event) }
    override func flagsChanged(with event: NSEvent) { session?.flagsChanged(event) }
    override func scrollWheel(with event: NSEvent) {}

    // MARK: Rendering

    func refresh() {
        guard let s = session else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let full = CGPath(rect: bounds, transform: nil)
        var cutout: CGPath?
        var showDim = true
        var sizeText: String?
        var sizeAnchor: CGRect = .zero

        switch s.tool {
        case .rectangle, .text:
            if s.dragSurface == surfaceIndex, let r = s.selectionRect {
                let lr = local(r)
                cutout = CGPath(rect: lr, transform: nil)
                if Prefs.shared.showSelectionSize, r.width >= 1, r.height >= 1 {
                    let px = s.pixelSize(of: r, surface: surfaceIndex)
                    sizeText = "\(px.width) × \(px.height)"
                    sizeAnchor = lr
                }
            }
        case .freeform:
            if s.dragSurface == surfaceIndex, s.lasso.count > 1 {
                let p = CGMutablePath()
                p.addLines(between: s.lasso.map { local($0) })
                p.closeSubpath()
                cutout = p
            }
        case .window:
            if let w = s.hoveredWindow, w.frame.intersects(displayFrame) {
                let r = w.frame.intersection(displayFrame)
                cutout = CGPath(rect: local(r), transform: nil)
            }
        case .fullscreen:
            if s.hoveredSurface == surfaceIndex {
                cutout = CGPath(rect: bounds.insetBy(dx: 1, dy: 1), transform: nil)
            }
        case .color:
            showDim = false
        }

        dimLayer.isHidden = !showDim
        if showDim {
            let path = CGMutablePath()
            path.addPath(full)
            if let c = cutout { path.addPath(c) }
            dimLayer.path = path
        }
        outlineLayer.path = cutout
        outlineShadowLayer.path = cutout
        outlineLayer.isHidden = cutout == nil
        outlineShadowLayer.isHidden = cutout == nil

        layoutSizeLabel(text: sizeText, anchor: sizeAnchor)
        layoutBusyLabel(s.busyMessage, anchor: s.busyAnchor.map { local($0) })
        layoutLoupe(session: s)
    }

    private func layoutSizeLabel(text: String?, anchor: CGRect) {
        guard let text else {
            sizeLabel.isHidden = true
            sizeBackground.isHidden = true
            return
        }
        sizeLabel.string = text
        let w = CGFloat(text.count) * 7.2 + 14
        let h: CGFloat = 20
        var origin = CGPoint(x: anchor.maxX - w, y: anchor.minY - h - 6)
        if origin.y < 4 { origin.y = anchor.minY + 6 }          // no room below: put it inside
        origin.x = max(4, min(origin.x, bounds.width - w - 4))
        let frame = CGRect(origin: origin, size: CGSize(width: w, height: h))
        sizeBackground.frame = frame
        sizeLabel.frame = frame.insetBy(dx: 0, dy: 3)
        sizeLabel.isHidden = false
        sizeBackground.isHidden = false
    }

    private func layoutBusyLabel(_ text: String?, anchor: CGRect?) {
        guard let text else {
            busyLabel.isHidden = true
            busyBackground.isHidden = true
            return
        }
        let center = anchor.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let w = CGFloat(text.count) * 7.8 + 28, h: CGFloat = 30
        let frame = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
        busyBackground.frame = frame
        busyLabel.string = text
        busyLabel.frame = frame.insetBy(dx: 0, dy: 7)
        busyLabel.isHidden = false
        busyBackground.isHidden = false
    }

    private func layoutLoupe(session s: CaptureSession) {
        guard s.kind == .image, s.tool == .color, displayFrame.contains(s.mouse),
              let sample = s.loupeSample(surface: surfaceIndex) else {
            loupe.isHidden = true
            return
        }
        loupe.isHidden = false
        loupe.update(pixels: sample.pixels, colorText: sample.text)
        let p = local(s.mouse)
        let size = loupe.preferredSize
        var origin = CGPoint(x: p.x + 18, y: p.y - size.height - 18)
        if origin.x + size.width > bounds.width - 4 { origin.x = p.x - size.width - 18 }
        if origin.y < 4 { origin.y = p.y + 18 }
        loupe.frame = CGRect(origin: origin, size: size)
    }
}

/// A view that never takes mouse events (they fall through to its superview).
final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Magnified pixel grid + color value, shown in Color picker mode.
final class LoupeLayer: CALayer {
    static let cells = 15
    static let cellSize: CGFloat = 9
    private let pixelLayer = CALayer()
    private let gridLayer = CAShapeLayer()
    private let centerLayer = CAShapeLayer()
    private let textLayer = CATextLayer()

    var preferredSize: CGSize {
        let side = CGFloat(LoupeLayer.cells) * LoupeLayer.cellSize
        return CGSize(width: side + 8, height: side + 8 + 24)
    }

    override init() {
        super.init()
        setup()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    private func setup() {
        backgroundColor = NSColor(white: 0.1, alpha: 0.92).cgColor
        cornerRadius = 10
        borderWidth = 1
        borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        shadowOpacity = 0.4
        shadowRadius = 6
        shadowOffset = CGSize(width: 0, height: -2)

        pixelLayer.magnificationFilter = .nearest
        pixelLayer.contentsGravity = .resize
        pixelLayer.cornerRadius = 6
        pixelLayer.masksToBounds = true

        gridLayer.strokeColor = NSColor.black.withAlphaComponent(0.12).cgColor
        gridLayer.lineWidth = 0.5
        gridLayer.fillColor = nil

        centerLayer.strokeColor = NSColor.white.cgColor
        centerLayer.lineWidth = 1.5
        centerLayer.fillColor = nil
        centerLayer.shadowColor = NSColor.black.cgColor
        centerLayer.shadowOpacity = 0.8
        centerLayer.shadowRadius = 1
        centerLayer.shadowOffset = .zero

        textLayer.fontSize = 12
        textLayer.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        textLayer.foregroundColor = NSColor.white.cgColor
        textLayer.alignmentMode = .center

        for l in [pixelLayer, gridLayer, centerLayer, textLayer] { addSublayer(l) }
    }

    override var contentsScale: CGFloat {
        didSet {
            textLayer.contentsScale = contentsScale
            pixelLayer.contentsScale = contentsScale
        }
    }

    func update(pixels: CGImage?, colorText: String) {
        let side = CGFloat(LoupeLayer.cells) * LoupeLayer.cellSize
        let gridFrame = CGRect(x: 4, y: 28, width: side, height: side)
        pixelLayer.frame = gridFrame
        pixelLayer.contents = pixels
        gridLayer.frame = gridFrame
        let grid = CGMutablePath()
        for i in 1..<LoupeLayer.cells {
            let o = CGFloat(i) * LoupeLayer.cellSize
            grid.move(to: CGPoint(x: o, y: 0)); grid.addLine(to: CGPoint(x: o, y: side))
            grid.move(to: CGPoint(x: 0, y: o)); grid.addLine(to: CGPoint(x: side, y: o))
        }
        gridLayer.path = grid
        centerLayer.frame = gridFrame
        let c = CGFloat(LoupeLayer.cells / 2) * LoupeLayer.cellSize
        centerLayer.path = CGPath(rect: CGRect(x: c, y: c, width: LoupeLayer.cellSize, height: LoupeLayer.cellSize),
                                  transform: nil)
        textLayer.string = colorText
        textLayer.frame = CGRect(x: 4, y: 6, width: side, height: 16)
    }
}
