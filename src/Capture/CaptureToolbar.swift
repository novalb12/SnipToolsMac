import AppKit

/// A square icon button with a "selected" look, used on the capture toolbar.
final class ToolButton: NSButton {
    var isSelectedTool = false { didSet { refresh() } }
    private var hovering = false { didSet { refresh() } }

    init(symbol: String, tooltip: String, target: AnyObject?, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: 34, height: 34))
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        symbolConfiguration = .init(pointSize: 15, weight: .regular)
        imagePosition = .imageOnly
        isBordered = false
        toolTip = tooltip
        self.target = target
        self.action = action
        wantsLayer = true
        layer?.cornerRadius = 7
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 34),
            heightAnchor.constraint(equalToConstant: 34),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func refresh() {
        if isSelectedTool {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
            contentTintColor = .white
        } else if hovering && isEnabled {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
            contentTintColor = .labelColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = isEnabled ? .labelColor : .tertiaryLabelColor
        }
    }

    override var isEnabled: Bool { didSet { refresh() } }
}

/// The floating bar at the top of the screen while snipping:
/// [Image | Video] | [Rectangle Window Full-screen Freeform] | [Text Color] | [✕]
final class CaptureToolbar: NSView {
    var onSelectKind: ((CaptureKind) -> Void)?
    var onSelectTool: ((CaptureTool) -> Void)?
    var onClose: (() -> Void)?

    private let effect = NSVisualEffectView()
    private var kindButtons: [CaptureKind: ToolButton] = [:]
    private var toolButtons: [CaptureTool: ToolButton] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    // Clicks on the bar's background must not start a selection underneath.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}

    private func separator() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.separatorColor.cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            v.widthAnchor.constraint(equalToConstant: 1),
            v.heightAnchor.constraint(equalToConstant: 20),
        ])
        return v
    }

    private func build() {
        wantsLayer = true
        effect.material = .menu
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 11
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.separatorColor.cgColor
        effect.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effect)

        let image = ToolButton(symbol: "camera", tooltip: "Snip (image)", target: self, action: #selector(kindTapped(_:)))
        let video = ToolButton(symbol: "video", tooltip: "Record (video)", target: self, action: #selector(kindTapped(_:)))
        image.tag = 0
        video.tag = 1
        kindButtons = [.image: image, .video: video]

        let tools: [(CaptureTool, String, String)] = [
            (.rectangle, "rectangle.dashed", "Rectangle (R)"),
            (.window, "macwindow", "Window (W)"),
            (.fullscreen, "display", "Full screen (F)"),
            (.freeform, "lasso", "Freeform (E)"),
            (.text, "text.viewfinder", "Text extractor (T)"),
            (.color, "eyedropper", "Color picker (C)"),
        ]
        var toolViews: [CaptureTool: ToolButton] = [:]
        for (tool, symbol, tip) in tools {
            let b = ToolButton(symbol: symbol, tooltip: tip, target: self, action: #selector(toolTapped(_:)))
            b.identifier = NSUserInterfaceItemIdentifier(tool.rawValue)
            toolViews[tool] = b
        }
        toolButtons = toolViews

        let close = ToolButton(symbol: "xmark", tooltip: "Close (Esc)", target: self, action: #selector(closeTapped))

        let stack = NSStackView(views: [
            image, video, separator(),
            toolViews[.rectangle]!, toolViews[.window]!, toolViews[.fullscreen]!, toolViews[.freeform]!,
            separator(),
            toolViews[.text]!, toolViews[.color]!,
            separator(),
            close,
        ])
        stack.orientation = .horizontal
        stack.spacing = 3
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)

        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: trailingAnchor),
            effect.topAnchor.constraint(equalTo: topAnchor),
            effect.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
    }

    @objc private func kindTapped(_ sender: NSButton) {
        onSelectKind?(sender.tag == 1 ? .video : .image)
    }

    @objc private func toolTapped(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let tool = CaptureTool(rawValue: raw) else { return }
        onSelectTool?(tool)
    }

    @objc private func closeTapped() { onClose?() }

    func update(kind: CaptureKind, tool: CaptureTool) {
        kindButtons[.image]?.isSelectedTool = kind == .image
        kindButtons[.video]?.isSelectedTool = kind == .video
        for (t, b) in toolButtons {
            b.isSelectedTool = t == tool
            b.isEnabled = kind == .image || t.supportsVideo
        }
    }
}
