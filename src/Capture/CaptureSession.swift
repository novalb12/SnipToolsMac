import AppKit
import Carbon.HIToolbox

/// One run of the snipping overlay: freeze → select → result. Owns the overlay panels.
@MainActor
final class CaptureSession {
    enum Outcome {
        case image(CGImage, scale: CGFloat, screen: NSScreen)
        case text(String, image: CGImage, scale: CGFloat, screen: NSScreen)
        case color(NSColor, screen: NSScreen)
        case video(VideoTarget)
        case cancelled
        case failed(Error)
    }

    /// What to record, decided in the overlay.
    struct VideoTarget {
        /// AppKit global rect (points) to record.
        let rect: CGRect
        let screen: NSScreen
        let windowID: CGWindowID?
    }

    @MainActor
    private final class Surface {
        let index: Int
        let screen: NSScreen
        let frame: CGRect
        var frozen: FrozenDisplay?
        let panel: OverlayPanel
        let view: OverlayView

        init(index: Int, screen: NSScreen, frozen: FrozenDisplay?) {
            self.index = index
            self.screen = screen
            self.frame = screen.frame
            self.frozen = frozen
            panel = OverlayPanel(screen: screen)
            view = OverlayView(frame: NSRect(origin: .zero, size: screen.frame.size),
                               displayFrame: screen.frame, surfaceIndex: index, scale: screen.pixelScale)
            panel.contentView = view
        }
    }

    private(set) var kind: CaptureKind
    private(set) var tool: CaptureTool
    private var surfaces: [Surface] = []
    private var windows: [WindowInfo] = []
    private var previousApp: NSRunningApplication?
    private let onFinish: (Outcome) -> Void
    private(set) var isFinished = false
    private var observers: [NSObjectProtocol] = []
    private let toolbar = CaptureToolbar(frame: .zero)
    private var startedAt = Date()

    // Interaction state (all points are AppKit global coordinates)
    private(set) var mouse: CGPoint = NSEvent.mouseLocation
    private(set) var dragStart: CGPoint?
    private(set) var dragCurrent: CGPoint?
    private(set) var dragSurface: Int?
    private(set) var lasso: [CGPoint] = []
    private(set) var hoveredWindow: WindowInfo?
    private(set) var hoveredSurface: Int?
    private(set) var busyMessage: String?
    private(set) var busyAnchor: CGRect?
    private var spaceDown = false
    private var shiftDown = false
    private var lastDragPoint: CGPoint?

    var panelWindowNumbers: Set<CGWindowID> {
        Set(surfaces.map { CGWindowID($0.panel.windowNumber) })
    }

    init(kind: CaptureKind, tool: CaptureTool, onFinish: @escaping (Outcome) -> Void) {
        self.kind = kind
        self.tool = kind == .video && !tool.supportsVideo ? .rectangle : tool
        self.onFinish = onFinish
    }

    // MARK: Lifecycle

    func begin() async {
        startedAt = Date()
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        windows = WindowList.snapshot()

        var frozen: [FrozenDisplay] = []
        if kind == .image {
            do {
                let t0 = Date()
                frozen = try await ScreenGrabber.shared.freezeAllDisplays()
                Log.info("froze \(frozen.count) display(s) in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            } catch {
                finish(.failed(error), restoreFocus: false)
                return
            }
        }
        guard !isFinished else { return }

        let screens = NSScreen.screens
        for (i, screen) in screens.enumerated() {
            let f = frozen.first { $0.displayID == screen.displayID }
            let s = Surface(index: i, screen: screen, frozen: f)
            s.view.session = self
            s.view.setFrozenImage(f?.image)
            surfaces.append(s)
        }

        // Toolbar on the display under the mouse, centred, below the notch / menu bar area.
        let mouseScreenIndex = surfaces.firstIndex { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? 0
        installToolbar(on: surfaces[mouseScreenIndex])

        for s in surfaces { s.panel.orderFrontRegardless() }
        NSApp.activate()
        surfaces[mouseScreenIndex].panel.makeKey()
        surfaces[mouseScreenIndex].panel.makeFirstResponder(surfaces[mouseScreenIndex].view)
        NSCursor.crosshair.set()

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, Date().timeIntervalSince(self.startedAt) > 0.5, self.busyMessage == nil else { return }
                    self.cancel()
                }
            })

        mouseMoved(to: NSEvent.mouseLocation)
        Log.info("overlay open: \(kind.rawValue)/\(tool.rawValue) on \(surfaces.count) display(s)")
    }

    private func installToolbar(on surface: Surface) {
        toolbar.onSelectTool = { [weak self] t in self?.select(tool: t) }
        toolbar.onSelectKind = { [weak self] k in self?.select(kind: k) }
        toolbar.onClose = { [weak self] in self?.cancel() }
        toolbar.update(kind: kind, tool: tool)
        let size = toolbar.fittingSize
        let top = surface.screen.safeAreaInsets.top
        let y = surface.frame.height - max(top, 0) - 12 - size.height
        toolbar.frame = NSRect(x: ((surface.frame.width - size.width) / 2).rounded(), y: y.rounded(),
                               width: size.width, height: size.height)
        toolbar.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin]
        surface.view.addSubview(toolbar)
    }

    func cancel() {
        finish(.cancelled, restoreFocus: true)
    }

    private func finish(_ outcome: Outcome, restoreFocus: Bool) {
        guard !isFinished else { return }
        isFinished = true
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
        for s in surfaces {
            s.view.session = nil
            s.panel.orderOut(nil)
            s.panel.close()
            s.frozen = nil
        }
        surfaces.removeAll()
        NSCursor.arrow.set()
        if restoreFocus { AppActivation.activate(previousApp) }
        onFinish(outcome)
    }

    // MARK: Tool switching

    func select(tool newTool: CaptureTool) {
        guard busyMessage == nil else { return }
        if kind == .video && !newTool.supportsVideo { return }
        tool = newTool
        if kind == .image { Prefs.shared.lastImageTool = newTool } else { Prefs.shared.lastVideoTool = newTool }
        resetDrag()
        toolbar.update(kind: kind, tool: tool)
        mouseMoved(to: mouse)
    }

    func select(kind newKind: CaptureKind) {
        guard busyMessage == nil, newKind != kind else { return }
        kind = newKind
        Prefs.shared.lastKind = newKind
        resetDrag()
        if newKind == .video {
            tool = Prefs.shared.lastVideoTool
            for s in surfaces {
                s.frozen = nil
                s.view.setFrozenImage(nil)
            }
            toolbar.update(kind: kind, tool: tool)
            refreshAll()
        } else {
            tool = Prefs.shared.lastImageTool
            toolbar.update(kind: kind, tool: tool)
            refreeze()
        }
    }

    /// Re-captures all displays while the overlay is up (switching from video back to image).
    private func refreeze() {
        setBusy("Preparing…", anchor: nil)
        Task { @MainActor in
            // Our panels are excluded from the capture via ScreenGrabber.excludedWindowNumbers.
            let frozen = (try? await ScreenGrabber.shared.freezeAllDisplays()) ?? []
            guard !self.isFinished else { return }
            for s in self.surfaces {
                s.frozen = frozen.first { $0.displayID == s.screen.displayID }
                s.view.setFrozenImage(s.frozen?.image)
            }
            self.setBusy(nil, anchor: nil)
            self.windows = WindowList.snapshot().filter { !self.panelWindowNumbers.contains($0.id) }
            self.mouseMoved(to: self.mouse)
        }
    }

    // MARK: Derived state for drawing

    var selectionRect: CGRect? {
        guard let a = dragStart, let b = dragCurrent else { return nil }
        return shiftDown ? Geometry.squareRect(a, b) : Geometry.rect(a, b)
    }

    func pixelSize(of rect: CGRect, surface: Int) -> (width: Int, height: Int) {
        guard surface < surfaces.count else { return (0, 0) }
        let s = surfaces[surface]
        let scale = s.frozen?.scale ?? s.screen.pixelScale
        let px = Geometry.pixelRect(for: rect, displayFrame: s.frame, scale: scale,
                                    imageWidth: Int(s.frame.width * scale), imageHeight: Int(s.frame.height * scale))
        return (Int(px.width), Int(px.height))
    }

    struct LoupeSample {
        let pixels: CGImage?
        let text: String
        let color: NSColor
    }

    func loupeSample(surface: Int) -> LoupeSample? {
        guard surface < surfaces.count, let f = surfaces[surface].frozen else { return nil }
        let p = Geometry.pixelPoint(for: mouse, displayFrame: f.frame, scale: f.scale)
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
        let half = LoupeLayer.cells / 2
        let region = CGRect(x: x - half, y: y - half, width: LoupeLayer.cells, height: LoupeLayer.cells)
        let pixels = paddedCrop(f.image, region: region)
        guard let c = ImageOps.sRGBColor(of: f.image, x: min(max(x, 0), f.image.width - 1),
                                         y: min(max(y, 0), f.image.height - 1)) else { return nil }
        let color = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        return LoupeSample(pixels: pixels, text: ColorText.format(color, as: Prefs.shared.colorFormat), color: color)
    }

    /// Crop that keeps the requested size at the screen edges (outside = transparent).
    private func paddedCrop(_ image: CGImage, region: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let inside = region.intersection(bounds)
        guard !inside.isNull, let sub = image.cropping(to: inside) else { return nil }
        if inside == region { return sub }
        guard let ctx = ImageOps.context(width: Int(region.width), height: Int(region.height)) else { return sub }
        let dx = inside.minX - region.minX
        let dyTop = inside.minY - region.minY
        ctx.draw(sub, in: CGRect(x: dx, y: region.height - dyTop - inside.height,
                                 width: inside.width, height: inside.height))
        return ctx.makeImage()
    }

    // MARK: Input

    private func surfaceIndex(containing p: CGPoint) -> Int? {
        surfaces.firstIndex { NSMouseInRect(p, $0.frame, false) }
    }

    func mouseMoved(to p: CGPoint) {
        mouse = p
        guard busyMessage == nil else { return }
        switch tool {
        case .window:
            hoveredWindow = windows.first { $0.frame.contains(p) }
        case .fullscreen:
            hoveredSurface = surfaceIndex(containing: p)
        default:
            break
        }
        refreshAll()
    }

    func mouseDown(at p: CGPoint, surface: Int) {
        mouse = p
        guard busyMessage == nil else { return }
        switch tool {
        case .rectangle, .text:
            dragStart = p
            dragCurrent = p
            dragSurface = surface
            lastDragPoint = p
        case .freeform:
            lasso = [p]
            dragSurface = surface
        case .window, .fullscreen, .color:
            break
        }
        refreshAll()
    }

    func mouseDragged(to raw: CGPoint) {
        guard busyMessage == nil, let si = dragSurface, si < surfaces.count else { return }
        let p = Geometry.clamp(raw, to: surfaces[si].frame)
        mouse = p
        switch tool {
        case .rectangle, .text:
            if spaceDown, let last = lastDragPoint, let start = dragStart, let cur = dragCurrent {
                // Space held: move the whole box instead of resizing it.
                var dx = p.x - last.x, dy = p.y - last.y
                let frame = surfaces[si].frame
                let box = Geometry.rect(start, cur)
                dx = min(max(dx, frame.minX - box.minX), frame.maxX - box.maxX)
                dy = min(max(dy, frame.minY - box.minY), frame.maxY - box.maxY)
                dragStart = CGPoint(x: start.x + dx, y: start.y + dy)
                dragCurrent = CGPoint(x: cur.x + dx, y: cur.y + dy)
            } else {
                dragCurrent = p
            }
            lastDragPoint = p
        case .freeform:
            if let last = lasso.last, hypot(p.x - last.x, p.y - last.y) >= 1.5 { lasso.append(p) }
        default:
            break
        }
        refreshAll()
    }

    func mouseUp(at raw: CGPoint) {
        guard busyMessage == nil, !isFinished else { return }
        switch tool {
        case .rectangle, .text:
            guard let r = selectionRect, let si = dragSurface else { return }
            let px = pixelSize(of: r, surface: si)
            if px.width < 3 || px.height < 3 {
                resetDrag()
                refreshAll()
                return
            }
            if kind == .video {
                commitVideo(rect: r, surface: si, windowID: nil)
            } else if tool == .text {
                commitText(rect: r, surface: si)
            } else {
                commitRect(r, surface: si)
            }
        case .freeform:
            guard let si = dragSurface else { return }
            commitLasso(surface: si)
        case .window:
            guard let w = hoveredWindow else { return }
            if kind == .video {
                let si = surfaceIndex(containing: CGPoint(x: w.frame.midX, y: w.frame.midY)) ?? surfaceIndex(containing: mouse) ?? 0
                commitVideo(rect: w.frame.intersection(surfaces[si].frame), surface: si, windowID: w.id)
            } else {
                commitWindow(w)
            }
        case .fullscreen:
            guard let si = surfaceIndex(containing: raw) ?? hoveredSurface else { return }
            commitFullscreen(surface: si)
        case .color:
            commitColor()
        }
    }

    func keyDown(_ event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case kVK_Escape:
            cancel()
            return true
        case kVK_Space:
            spaceDown = true
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            // Same as a click on the hovered window or display, or on the color under the pointer.
            if tool == .window || tool == .fullscreen || tool == .color { mouseUp(at: mouse) }
            return true
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            nudgeMouse(keyCode: Int(event.keyCode), big: event.modifierFlags.contains(.shift))
            return true
        default:
            break
        }
        guard busyMessage == nil, dragStart == nil, lasso.isEmpty,
              let ch = event.charactersIgnoringModifiers?.lowercased(),
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch ch {
        case "r": select(tool: .rectangle)
        case "w": select(tool: .window)
        case "f": select(tool: .fullscreen)
        case "e": select(tool: .freeform)
        case "t": select(tool: .text)
        case "c": select(tool: .color)
        case "v": select(kind: kind == .image ? .video : .image)
        default: return false
        }
        return true
    }

    func keyUp(_ event: NSEvent) {
        if Int(event.keyCode) == kVK_Space { spaceDown = false }
    }

    func flagsChanged(_ event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        if shift != shiftDown {
            shiftDown = shift
            refreshAll()
        }
    }

    /// Arrow keys move the pointer one point (Shift: ten) — handy for the color picker.
    private func nudgeMouse(keyCode: Int, big: Bool) {
        let step: CGFloat = big ? 10 : 1
        var p = mouse
        switch keyCode {
        case kVK_LeftArrow: p.x -= step
        case kVK_RightArrow: p.x += step
        case kVK_UpArrow: p.y += step
        case kVK_DownArrow: p.y -= step
        default: return
        }
        Outside.moveMouse(CGPoint(x: p.x, y: Geometry.primaryHeight - p.y))
        mouseMoved(to: p)
    }

    private func resetDrag() {
        dragStart = nil
        dragCurrent = nil
        dragSurface = nil
        lasso = []
        lastDragPoint = nil
    }

    private func setBusy(_ message: String?, anchor: CGRect?) {
        busyMessage = message
        busyAnchor = anchor
        refreshAll()
    }

    private func refreshAll() {
        for s in surfaces { s.view.refresh() }
    }

    // MARK: Commit

    /// The part of a display's frozen picture under `r` (AppKit global points).
    private func cropFrozen(_ r: CGRect, surface si: Int) -> CGImage? {
        guard let f = surfaces[si].frozen else { return nil }
        let px = Geometry.pixelRect(for: r, displayFrame: f.frame, scale: f.scale,
                                    imageWidth: f.image.width, imageHeight: f.image.height)
        return ImageOps.crop(f.image, to: px)
    }

    private func commitRect(_ r: CGRect, surface si: Int) {
        guard let f = surfaces[si].frozen, let img = cropFrozen(r, surface: si) else { cancel(); return }
        finish(.image(img, scale: f.scale, screen: f.screen), restoreFocus: true)
    }

    private func commitLasso(surface si: Int) {
        guard let f = surfaces[si].frozen, lasso.count >= 3 else {
            resetDrag()
            refreshAll()
            return
        }
        let path = CGMutablePath()
        let pts = lasso.map { Geometry.pixelPoint(for: $0, displayFrame: f.frame, scale: f.scale) }
        path.addLines(between: pts)
        path.closeSubpath()
        let bb = path.boundingBoxOfPath
        guard bb.width >= 4, bb.height >= 4, let img = ImageOps.lassoCrop(f.image, path: path) else {
            resetDrag()
            refreshAll()
            return
        }
        finish(.image(img, scale: f.scale, screen: f.screen), restoreFocus: true)
    }

    private func commitFullscreen(surface si: Int) {
        guard si < surfaces.count else { return }
        if kind == .video {
            commitVideo(rect: surfaces[si].frame, surface: si, windowID: nil)
            return
        }
        guard let f = surfaces[si].frozen else { cancel(); return }
        finish(.image(f.image, scale: f.scale, screen: f.screen), restoreFocus: true)
    }

    private func commitWindow(_ w: WindowInfo) {
        let si = surfaceIndex(containing: CGPoint(x: w.frame.midX, y: w.frame.midY)) ?? surfaceIndex(containing: mouse) ?? 0
        let screen = surfaces[si].screen
        setBusy("Capturing window…", anchor: w.frame)
        Task { @MainActor in
            var image: CGImage?
            do {
                image = try await ScreenGrabber.shared.captureWindow(id: w.id)
            } catch {
                Log.error("window capture failed (\(error)); falling back to the frozen frame")
            }
            if image == nil, self.surfaces.indices.contains(si), let f = self.surfaces[si].frozen {
                image = self.cropFrozen(w.frame.intersection(f.frame), surface: si)
            }
            guard !self.isFinished else { return }
            if let image {
                let scale = CGFloat(image.width) / max(1, w.frame.width)
                self.finish(.image(image, scale: scale.isFinite && scale > 0 ? scale : screen.pixelScale,
                                   screen: screen), restoreFocus: true)
            } else {
                self.finish(.failed(CaptureError.windowNotFound), restoreFocus: true)
            }
        }
    }

    private func commitText(rect r: CGRect, surface si: Int) {
        guard let f = surfaces[si].frozen, let img = cropFrozen(r, surface: si) else { cancel(); return }
        setBusy("Reading text…", anchor: r)
        Task { @MainActor in
            let text = await TextRecognizer.recognize(img)
            guard !self.isFinished else { return }
            self.finish(.text(text, image: img, scale: f.scale, screen: f.screen), restoreFocus: true)
        }
    }

    private func commitColor() {
        guard let si = surfaceIndex(containing: mouse), let sample = loupeSample(surface: si) else { return }
        finish(.color(sample.color, screen: surfaces[si].screen), restoreFocus: true)
    }

    private func commitVideo(rect: CGRect, surface si: Int, windowID: CGWindowID?) {
        let target = VideoTarget(rect: rect.integral.intersection(surfaces[si].frame),
                                 screen: surfaces[si].screen, windowID: windowID)
        finish(.video(target), restoreFocus: true)
    }
}
