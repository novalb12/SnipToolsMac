import AppKit
import UniformTypeIdentifiers

/// The snip editor window: command bar on top (in the title bar), zoomable canvas below.
@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    private(set) var editorDoc: EditorDocument
    private let scrollView = NSScrollView()
    private let canvas: CanvasView
    private let commandBar: EditorCommandBar
    private let flashHUD = FlashHUD()
    private var autoCopyWork: DispatchWorkItem?

    init(image: CGImage, scale: CGFloat) {
        editorDoc = EditorDocument(image: image, scale: scale)
        canvas = CanvasView(document: editorDoc)
        commandBar = EditorCommandBar()

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 600, height: 360)
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.delegate = self
        buildContent()
        attachDocument()
        window.minSize = NSSize(width: max(600, commandBar.minimumWidth()), height: 360)
        sizeWindowToImage()
    }

    required init?(coder: NSCoder) { nil }

    // MARK: Layout

    private func buildContent() {
        guard let window else { return }
        let root = NSView()
        root.wantsLayer = true

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.1
        scrollView.maxMagnification = 8
        scrollView.contentView = CenteringClipView()
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.91, alpha: 1)
        }
        scrollView.documentView = canvas

        commandBar.translatesAutoresizingMaskIntoConstraints = false
        commandBar.controller = self

        flashHUD.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)
        root.addSubview(commandBar)
        root.addSubview(flashHUD)
        NSLayoutConstraint.activate([
            flashHUD.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            flashHUD.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            commandBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            commandBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            commandBar.topAnchor.constraint(equalTo: root.topAnchor),
            commandBar.heightAnchor.constraint(equalToConstant: EditorCommandBar.height),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: commandBar.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        window.contentView = root

        NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification,
                                               object: scrollView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.commandBar.updateZoom(self?.scrollView.magnification ?? 1) }
        }
    }

    private func attachDocument() {
        canvas.document = editorDoc
        canvas.onChange = { [weak self] in self?.documentChanged() }
        canvas.onRequestClose = { [weak self] in self?.closeEditor() }
        canvas.onFlash = { [weak self] text in self?.flash(text) }
        editorDoc.undoManager = window?.undoManager
        canvas.frame = NSRect(origin: .zero, size: editorDoc.canvasSize)
        commandBar.sync()
    }

    /// Replaces the snip shown in this window.
    func load(image: CGImage, scale: CGFloat) {
        canvas.endInteractions()
        window?.undoManager?.removeAllActions()
        editorDoc = EditorDocument(image: image, scale: scale)
        attachDocument()
        sizeWindowToImage()
    }

    private func sizeWindowToImage() {
        guard let window else { return }
        let screen = NSScreen.underMouse
        let visible = screen.visibleFrame
        let img = editorDoc.canvasSize
        let maxW = visible.width * 0.85, maxH = visible.height * 0.85 - EditorCommandBar.height
        let fit = min(1, min(maxW / max(img.width, 1), maxH / max(img.height, 1)))
        let contentW = max(window.minSize.width, img.width * fit + 40)
        let contentH = max(window.minSize.height - EditorCommandBar.height, img.height * fit + 40)
        let size = NSSize(width: min(contentW, visible.width), height: min(contentH + EditorCommandBar.height, visible.height))
        let frame = NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                           width: size.width, height: size.height)
        window.setFrame(frame, display: true)
        scrollView.magnification = fit
        commandBar.updateZoom(fit)
        DispatchQueue.main.async { [weak self] in self?.zoomFitIfNeeded(initial: fit) }
    }

    private func zoomFitIfNeeded(initial: CGFloat) {
        scrollView.magnification = initial
        commandBar.updateZoom(initial)
    }

    func showWindow() {
        guard let window else { return }
        AppActivation.bringToFront(window)
        window.makeFirstResponder(canvas)
    }

    /// Brief confirmation pill at the bottom of the canvas ("Copied", "Saved"…).
    func flash(_ text: String) { flashHUD.show(text) }

    func showTextActions() {
        canvas.setTool(.textActions)
        commandBar.sync()
    }

    // MARK: Document changes

    private func documentChanged() {
        commandBar.sync()
        guard Prefs.shared.autoCopyEdits else { return }
        autoCopyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.copyPendingEdit() }
        }
        autoCopyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    /// Copies the latest edit, unless it was copied already.
    private func copyPendingEdit() {
        guard let work = autoCopyWork else { return }
        work.cancel()
        autoCopyWork = nil
        if let img = editorDoc.render() { Clipboard.shared.copy(image: img) }
    }

    // MARK: Commands

    @objc func copy(_ sender: Any?) {
        if canvas.copySelectedTextIfAny() { return }
        canvas.endInteractions()
        guard let img = editorDoc.render() else { return }
        autoCopyWork?.cancel()   // this copy is the latest edit
        autoCopyWork = nil
        Clipboard.shared.copy(image: img)
        Clipboard.shared.keepInHistory()
        if Prefs.shared.copyClosesEditor {
            closeEditor()
        } else {
            flash("Copied")
        }
    }

    @objc func saveImage(_ sender: Any?) {
        canvas.endInteractions()
        guard let window, let img = editorDoc.render() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = FileNames.screenshot(editorDoc.createdAt)
        panel.directoryURL = Prefs.shared.lastSaveFolder
        panel.canCreateDirectories = true
        let format = SaveFormatAccessory()
        panel.accessoryView = format.view
        panel.allowedContentTypes = [.png]
        format.onChange = { [weak panel] type in panel?.allowedContentTypes = [type] }
        Outside.askWhereToSave(panel, window) { url in
            guard let url else { return }
            let data = format.selected == .jpeg ? ImageOps.jpegData(img) : ImageOps.pngData(img)
            do {
                try data?.write(to: url, options: .atomic)
                Prefs.shared.lastSaveFolder = url.deletingLastPathComponent()
                self.flash("Saved")
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    @objc func shareImage(_ sender: Any?) {
        canvas.endInteractions()
        guard let img = editorDoc.render(),
              let url = TempFiles.writePNG(img, name: FileNames.screenshot(editorDoc.createdAt)) else { return }
        Outside.share([url], commandBar.shareButtonFrame(in: commandBar), commandBar)
    }

    @objc func openInPreview(_ sender: Any?) {
        canvas.endInteractions()
        guard let img = editorDoc.render(),
              let url = TempFiles.writePNG(img, name: FileNames.screenshot(editorDoc.createdAt)) else { return }
        let preview = URL(fileURLWithPath: "/System/Applications/Preview.app")
        Outside.openFiles([url], preview)
    }

    @objc func printImage(_ sender: Any?) {
        canvas.endInteractions()
        guard let img = editorDoc.render() else { return }
        let iv = NSImageView(image: ImageOps.nsImage(img, scale: editorDoc.scale))
        iv.frame = NSRect(origin: .zero, size: editorDoc.canvasSize)
        iv.imageScaling = .scaleProportionallyDown
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        if let window { Outside.print(NSPrintOperation(view: iv, printInfo: info), window) }
    }

    @objc func zoomIn(_ sender: Any?) { setZoom(scrollView.magnification * 1.25) }
    @objc func zoomOut(_ sender: Any?) { setZoom(scrollView.magnification / 1.25) }
    @objc func zoomActual(_ sender: Any?) { setZoom(1) }
    @objc func zoomFit(_ sender: Any?) {
        let avail = scrollView.contentView.bounds.size
        let visible = NSSize(width: avail.width * scrollView.magnification, height: avail.height * scrollView.magnification)
        let img = editorDoc.canvasSize
        let fit = min(1, min((visible.width - 40) / max(img.width, 1), (visible.height - 40) / max(img.height, 1)))
        setZoom(fit)
    }

    func setZoom(_ z: CGFloat) {
        let clamped = min(max(z, scrollView.minMagnification), scrollView.maxMagnification)
        let center = NSPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)
        scrollView.setMagnification(clamped, centeredAt: center)
        commandBar.updateZoom(clamped)
    }

    func undo() { window?.undoManager?.undo() }
    func redo() { window?.undoManager?.redo() }
    var canUndo: Bool { window?.undoManager?.canUndo ?? false }
    var canRedo: Bool { window?.undoManager?.canRedo ?? false }

    var currentTool: EditorTool { canvas.tool }
    func select(tool: EditorTool) {
        canvas.setTool(tool)
        commandBar.sync()
        window?.makeFirstResponder(canvas)
    }
    func toolSettingsChanged() { canvas.toolSettingsChanged() }
    func clearAnnotations() { canvas.clearAll() }
    func copyAllText() { canvas.copyAllText() }
    func quickRedact() { canvas.quickRedact() }
    func cropDone() { canvas.cropDone(); commandBar.sync() }
    func cropCancel() { canvas.cropCancel(); commandBar.sync() }
    func cropReset() { canvas.cropReset() }

    func closeEditor() {
        window?.performClose(nil)
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        canvas.endInteractions()
        copyPendingEdit()
        Clipboard.shared.keepInHistory()
        onClose?()
        AppActivation.windowClosed(notification.object as? NSWindow)
    }
}

/// Keeps the image centred when it's smaller than the window.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return r }
        if r.width > doc.frame.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if r.height > doc.frame.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}

/// PNG / JPEG picker for the save panel.
@MainActor
final class SaveFormatAccessory: NSObject {
    let view: NSView
    private let popup = NSPopUpButton()
    var onChange: ((UTType) -> Void)?
    var selected: UTType { popup.indexOfSelectedItem == 1 ? .jpeg : .png }

    override init() {
        let label = NSTextField(labelWithString: "Format:")
        popup.addItems(withTitles: ["PNG", "JPEG"])
        let stack = NSStackView(views: [label, popup])
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        view = stack
        super.init()
        popup.target = self
        popup.action = #selector(changed)
    }

    @objc private func changed() { onChange?(selected) }
}

/// A small dark pill that fades in and out over the canvas. Never takes clicks.
@MainActor
final class FlashHUD: NSVisualEffectView {
    private let label = NSTextField(labelWithString: "")
    private var hideWork: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .vibrantDark)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])
        alphaValue = 0
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ text: String) {
        label.stringValue = text
        hideWork?.cancel()
        isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            self.animator().alphaValue = 1
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    self.animator().alphaValue = 0
                }
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: work)
    }
}
