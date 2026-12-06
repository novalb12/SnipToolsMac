import AppKit

/// The pop-up that appears bottom-right after a snip (Windows' "Snip copied to clipboard"
/// notification). It never takes focus, so ⌘V into the app you were using works right away.
@MainActor
final class ToastController {
    static let shared = ToastController()
    private init() {}

    private var panel: ToastPanel?
    private var hideTimer: Timer?
    private var remaining: TimeInterval = 0
    private var timerStarted = Date()

    var windowNumbers: Set<CGWindowID> {
        guard let p = panel, p.isVisible else { return [] }
        return [CGWindowID(p.windowNumber)]
    }

    struct Content {
        var title: String
        var subtitle: String
        var image: CGImage?
        var imageScale: CGFloat = 2
        var text: String?
        var swatch: NSColor?
        var onClick: (() -> Void)?
    }

    func show(_ content: Content, on screen: NSScreen) {
        dismiss(animated: false)
        let view = ToastView(content: content)
        view.onClick = { [weak self] in
            self?.dismiss(animated: true)
            content.onClick?()
        }
        view.onClose = { [weak self] in self?.dismiss(animated: true) }
        view.onHover = { [weak self] hovering in
            if hovering { self?.pauseTimer() } else { self?.resumeTimer() }
        }
        let size = view.fittingSize
        let visible = screen.visibleFrame
        let margin: CGFloat = 16
        let frame = NSRect(x: visible.maxX - size.width - margin, y: visible.minY + margin,
                           width: size.width, height: size.height)
        let p = ToastPanel(contentRect: frame)
        p.contentView = view
        panel = p

        p.alphaValue = 0
        p.setFrame(frame.offsetBy(dx: 24, dy: 0), display: false)
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().alphaValue = 1
            p.animator().setFrame(frame, display: true)
        }
        remaining = Prefs.shared.toastSeconds
        resumeTimer()
    }

    func dismiss(animated: Bool) {
        hideTimer?.invalidate()
        hideTimer = nil
        guard let p = panel else { return }
        panel = nil
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.15
                p.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated { p.orderOut(nil) }
            })
        } else {
            p.orderOut(nil)
        }
    }

    private func pauseTimer() {
        guard let t = hideTimer else { return }
        t.invalidate()
        hideTimer = nil
        remaining = max(1.5, remaining - Date().timeIntervalSince(timerStarted))
    }

    private func resumeTimer() {
        guard panel != nil, hideTimer == nil else { return }
        timerStarted = Date()
        hideTimer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss(animated: true) }
        }
    }
}

final class ToastPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class ToastView: NSView, NSDraggingSource {
    var onClick: (() -> Void)?
    var onClose: (() -> Void)?
    var onHover: ((Bool) -> Void)?

    private let content: ToastController.Content
    private let effect = NSVisualEffectView()
    private let closeButton = NSButton()
    private var mouseDownPoint: NSPoint?
    private var dragStarted = false

    private static let width: CGFloat = 340
    private static let pad: CGFloat = 12

    init(content: ToastController.Content) {
        self.content = content
        super.init(frame: .zero)
        build()
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func label(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, lines: Int = 1) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = .systemFont(ofSize: size, weight: weight)
        t.textColor = color
        t.maximumNumberOfLines = lines
        t.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        t.preferredMaxLayoutWidth = ToastView.width - ToastView.pad * 2
        t.translatesAutoresizingMaskIntoConstraints = false
        return t
    }

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.separatorColor.cgColor
        effect.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effect)

        let appIcon = NSImageView(image: NSApp.applicationIconImage)
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        appIcon.translatesAutoresizingMaskIntoConstraints = false
        let appName = label("SnipToolsMac", size: 11, weight: .medium, color: .secondaryLabelColor)

        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")
        closeButton.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.alphaValue = 0
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        let title = label(content.title, size: 13, weight: .semibold, color: .labelColor)
        let subtitle = label(content.subtitle, size: 12, weight: .regular, color: .secondaryLabelColor, lines: 2)

        for v in [appIcon, appName, closeButton, title, subtitle] { effect.addSubview(v) }

        var constraints: [NSLayoutConstraint] = [
            widthAnchor.constraint(equalToConstant: ToastView.width),
            effect.leadingAnchor.constraint(equalTo: leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: trailingAnchor),
            effect.topAnchor.constraint(equalTo: topAnchor),
            effect.bottomAnchor.constraint(equalTo: bottomAnchor),

            appIcon.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: ToastView.pad),
            appIcon.topAnchor.constraint(equalTo: effect.topAnchor, constant: 10),
            appIcon.widthAnchor.constraint(equalToConstant: 16),
            appIcon.heightAnchor.constraint(equalToConstant: 16),
            appName.leadingAnchor.constraint(equalTo: appIcon.trailingAnchor, constant: 5),
            appName.centerYAnchor.constraint(equalTo: appIcon.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: appIcon.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 20),
            closeButton.heightAnchor.constraint(equalToConstant: 20),

            title.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: ToastView.pad),
            title.trailingAnchor.constraint(lessThanOrEqualTo: effect.trailingAnchor, constant: -ToastView.pad),
            title.topAnchor.constraint(equalTo: appIcon.bottomAnchor, constant: 8),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: effect.trailingAnchor, constant: -ToastView.pad),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
        ]

        var last: NSView = subtitle
        if let swatch = content.swatch {
            let s = NSView()
            s.wantsLayer = true
            s.layer?.backgroundColor = swatch.cgColor
            s.layer?.cornerRadius = 6
            s.layer?.borderWidth = 1
            s.layer?.borderColor = NSColor.separatorColor.cgColor
            s.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(s)
            constraints += [
                s.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: ToastView.pad),
                s.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -ToastView.pad),
                s.topAnchor.constraint(equalTo: last.bottomAnchor, constant: 10),
                s.heightAnchor.constraint(equalToConstant: 36),
            ]
            last = s
        } else if let text = content.text {
            let box = NSView()
            box.wantsLayer = true
            box.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.12).cgColor
            box.layer?.cornerRadius = 6
            box.translatesAutoresizingMaskIntoConstraints = false
            let t = label(text, size: 12, weight: .regular, color: .labelColor, lines: 5)
            t.preferredMaxLayoutWidth = ToastView.width - ToastView.pad * 2 - 16
            box.addSubview(t)
            effect.addSubview(box)
            constraints += [
                box.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: ToastView.pad),
                box.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -ToastView.pad),
                box.topAnchor.constraint(equalTo: last.bottomAnchor, constant: 10),
                t.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
                t.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
                t.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
                t.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
            ]
            last = box
        } else if let cg = content.image {
            let maxW = ToastView.width - ToastView.pad * 2
            let pointSize = CGSize(width: CGFloat(cg.width) / content.imageScale,
                                   height: CGFloat(cg.height) / content.imageScale)
            let fitted = Geometry.fit(pointSize, in: CGSize(width: maxW, height: 190))
            let shown = CGSize(width: max(fitted.width, 1), height: max(fitted.height, 1))
            let iv = NSImageView()
            iv.image = NSImage(cgImage: cg, size: pointSize)
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.wantsLayer = true
            iv.layer?.cornerRadius = 6
            iv.layer?.masksToBounds = true
            iv.layer?.borderWidth = 0.5
            iv.layer?.borderColor = NSColor.separatorColor.cgColor
            iv.translatesAutoresizingMaskIntoConstraints = false
            let holder = NSView()
            holder.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(iv)
            effect.addSubview(holder)
            constraints += [
                holder.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: ToastView.pad),
                holder.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -ToastView.pad),
                holder.topAnchor.constraint(equalTo: last.bottomAnchor, constant: 10),
                holder.heightAnchor.constraint(equalToConstant: shown.height),
                iv.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
                iv.topAnchor.constraint(equalTo: holder.topAnchor),
                iv.widthAnchor.constraint(equalToConstant: shown.width),
                iv.heightAnchor.constraint(equalToConstant: shown.height),
            ]
            last = holder
        }
        constraints.append(last.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -ToastView.pad))
        NSLayoutConstraint.activate(constraints)

        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
    }

    @objc private func closeTapped() { onClose?() }

    override func mouseEntered(with event: NSEvent) {
        closeButton.animator().alphaValue = 1
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        closeButton.animator().alphaValue = 0
        onHover?(false)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
        dragStarted = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, !dragStarted, content.image != nil else { return }
        let p = event.locationInWindow
        guard hypot(p.x - start.x, p.y - start.y) > 4 else { return }
        dragStarted = true
        beginFileDrag(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownPoint = nil }
        guard mouseDownPoint != nil, !dragStarted else { return }
        let p = convert(event.locationInWindow, from: nil)
        if bounds.contains(p) { onClick?() }
    }

    private func beginFileDrag(with event: NSEvent) {
        guard let cg = content.image, let url = TempFiles.writePNG(cg, name: FileNames.screenshot()) else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let thumb = NSImage(cgImage: cg, size: Geometry.fit(CGSize(width: cg.width, height: cg.height),
                                                             in: CGSize(width: 160, height: 120)))
        let p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - thumb.size.width / 2, y: p.y - thumb.size.height / 2,
                                     width: thumb.size.width, height: thumb.size.height), contents: thumb)
        Outside.drag(self, item, event)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] { onClose?() }
    }
}
