import AppKit

/// The editor's top bar (it lives in the window's title bar area, like Windows' command bar).
@MainActor
final class EditorCommandBar: NSView {
    static let height: CGFloat = 52
    weak var controller: EditorWindowController?

    private let effect = NSVisualEffectView()
    private var toolButtons: [EditorTool: ToolButton] = [:]
    private let undoButton = ToolButton(symbol: "arrow.uturn.backward", tooltip: "Undo (⌘Z)", target: nil, action: #selector(EditorCommandBar.undoTapped))
    private let redoButton = ToolButton(symbol: "arrow.uturn.forward", tooltip: "Redo (⇧⌘Z)", target: nil, action: #selector(EditorCommandBar.redoTapped))
    private let zoomButton = NSButton(title: "100%", target: nil, action: nil)
    private let shareButton = ToolButton(symbol: "square.and.arrow.up", tooltip: "Share", target: nil, action: #selector(EditorCommandBar.shareTapped))
    private let contextStack = NSStackView()
    /// Zoom / save / copy / share / more. A tool with its own actions (crop, text actions)
    /// swaps these out, so the bar — and the window — never changes width.
    private var normalItems: [NSView] = []
    private var popover: NSPopover?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { nil }

    override var mouseDownCanMoveWindow: Bool { true }

    private func separator() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.separatorColor.cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([v.widthAnchor.constraint(equalToConstant: 1), v.heightAnchor.constraint(equalToConstant: 22)])
        return v
    }

    private func build() {
        effect.material = .titlebar
        effect.blendingMode = .withinWindow
        effect.state = .followsWindowActiveState
        effect.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effect)

        let border = NSView()
        border.wantsLayer = true
        border.layer?.backgroundColor = NSColor.separatorColor.cgColor
        border.translatesAutoresizingMaskIntoConstraints = false
        addSubview(border)

        let newButton = ToolButton(symbol: "plus", tooltip: "New snip (⌘N)", target: self, action: #selector(newTapped))

        let tools: [(EditorTool, String, String)] = [
            (.pen, "pencil.tip", "Pen — click again for color & size"),
            (.highlighter, "highlighter", "Highlighter — click again for color & size"),
            (.eraser, "eraser", "Eraser — click again to clear all"),
            (.shapes, "square.on.circle", "Shapes — click again for shape, color & size"),
            (.text, "textformat", "Text — click again for color & size"),
            (.crop, "crop", "Crop"),
            (.textActions, "text.viewfinder", "Text actions"),
        ]
        var toolViews: [NSView] = []
        for (tool, symbol, tip) in tools {
            let b = ToolButton(symbol: symbol, tooltip: tip, target: self, action: #selector(toolTapped(_:)))
            b.identifier = NSUserInterfaceItemIdentifier(tool.rawValue)
            toolButtons[tool] = b
            toolViews.append(b)
        }
        undoButton.target = self
        redoButton.target = self
        shareButton.target = self

        zoomButton.bezelStyle = .recessed
        zoomButton.isBordered = false
        zoomButton.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        zoomButton.target = self
        zoomButton.action = #selector(zoomTapped)
        zoomButton.toolTip = "Zoom"
        zoomButton.translatesAutoresizingMaskIntoConstraints = false
        zoomButton.widthAnchor.constraint(equalToConstant: 52).isActive = true

        let save = ToolButton(symbol: "square.and.arrow.down", tooltip: "Save (⌘S)", target: self, action: #selector(saveTapped))
        let copy = ToolButton(symbol: "doc.on.doc", tooltip: "Copy (⌘C)", target: self, action: #selector(copyTapped))
        let more = ToolButton(symbol: "ellipsis", tooltip: "More", target: self, action: #selector(moreTapped(_:)))

        contextStack.orientation = .horizontal
        contextStack.spacing = 6
        contextStack.isHidden = true
        normalItems = [zoomButton, save, copy, shareButton, more]

        let left = NSStackView(views: [newButton, separator()] + toolViews + [separator(), undoButton, redoButton])
        left.spacing = 2
        let right = NSStackView(views: [contextStack] + normalItems)
        right.spacing = 2
        for s in [left, right] {
            s.orientation = .horizontal
            s.alignment = .centerY
            s.detachesHiddenViews = true
            s.translatesAutoresizingMaskIntoConstraints = false
            addSubview(s)
        }

        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: trailingAnchor),
            effect.topAnchor.constraint(equalTo: topAnchor),
            effect.bottomAnchor.constraint(equalTo: bottomAnchor),
            border.leadingAnchor.constraint(equalTo: leadingAnchor),
            border.trailingAnchor.constraint(equalTo: trailingAnchor),
            border.bottomAnchor.constraint(equalTo: bottomAnchor),
            border.heightAnchor.constraint(equalToConstant: 1),
            left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 80),   // room for the traffic lights
            left.centerYAnchor.constraint(equalTo: centerYAnchor),
            right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            right.centerYAnchor.constraint(equalTo: centerYAnchor),
            right.leadingAnchor.constraint(greaterThanOrEqualTo: left.trailingAnchor, constant: 8),
        ])
    }

    // MARK: State

    func sync() {
        guard let c = controller else { return }
        for (tool, b) in toolButtons { b.isSelectedTool = c.currentTool == tool }
        undoButton.isEnabled = c.canUndo
        redoButton.isEnabled = c.canRedo
        rebuildContext(for: c.currentTool)
    }

    func updateZoom(_ z: CGFloat) {
        zoomButton.title = "\(Int((z * 100).rounded()))%"
    }

    /// The widest the bar needs to be in any tool state; used as the window's minimum width.
    func minimumWidth() -> CGFloat {
        var width: CGFloat = 0
        for tool in [EditorTool.none, .crop, .textActions] {
            rebuildContext(for: tool)
            layoutSubtreeIfNeeded()
            width = max(width, fittingSize.width)
        }
        rebuildContext(for: controller?.currentTool ?? .none)
        return ceil(width)
    }

    func shareButtonFrame(in view: NSView) -> NSRect {
        shareButton.convert(shareButton.bounds, to: view)
    }

    private func rebuildContext(for tool: EditorTool) {
        for v in contextStack.arrangedSubviews { contextStack.removeArrangedSubview(v); v.removeFromSuperview() }
        func button(_ title: String, _ action: Selector, primary: Bool = false) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.bezelStyle = .rounded
            b.controlSize = .regular
            if primary { b.keyEquivalent = "\r" }
            return b
        }
        switch tool {
        case .crop:
            contextStack.addArrangedSubview(button("Reset", #selector(cropReset)))
            contextStack.addArrangedSubview(button("Cancel", #selector(cropCancel)))
            contextStack.addArrangedSubview(button("Done", #selector(cropDone), primary: true))
        case .textActions:
            contextStack.addArrangedSubview(button("Copy all text", #selector(copyAllText)))
            contextStack.addArrangedSubview(button("Quick redact", #selector(quickRedact)))
        default:
            break
        }
        let hasContext = !contextStack.arrangedSubviews.isEmpty
        contextStack.isHidden = !hasContext
        for v in normalItems { v.isHidden = hasContext }
    }

    // MARK: Actions

    @objc private func newTapped() { SnipController.shared.start() }

    @objc private func toolTapped(_ sender: ToolButton) {
        guard let c = controller, let raw = sender.identifier?.rawValue, let tool = EditorTool(rawValue: raw) else { return }
        if c.currentTool == tool {
            switch tool {
            case .pen, .highlighter, .shapes, .text, .eraser:
                showOptions(for: tool, from: sender)
            case .crop:
                c.select(tool: .none)
            case .textActions:
                c.select(tool: .none)
            case .none:
                break
            }
        } else {
            c.select(tool: tool)
        }
    }

    private func showOptions(for tool: EditorTool, from button: NSView) {
        popover?.close()
        let vc = ToolOptionsViewController(tool: tool) { [weak self] in
            self?.controller?.toolSettingsChanged()
        } onClearAll: { [weak self] in
            self?.popover?.close()
            self?.controller?.clearAnnotations()
        }
        let p = NSPopover()
        p.contentViewController = vc
        p.behavior = .transient
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover = p
    }

    @objc func undoTapped() { controller?.undo(); sync() }
    @objc func redoTapped() { controller?.redo(); sync() }
    @objc private func saveTapped() { controller?.saveImage(nil) }
    @objc private func copyTapped() { controller?.copy(nil) }
    @objc func shareTapped() { controller?.shareImage(nil) }
    @objc private func cropDone() { controller?.cropDone() }
    @objc private func cropCancel() { controller?.cropCancel() }
    @objc private func cropReset() { controller?.cropReset() }
    @objc private func copyAllText() { controller?.copyAllText() }
    @objc private func quickRedact() { controller?.quickRedact() }

    @objc private func zoomTapped() {
        let m = NSMenu()
        m.addItem(withTitle: "Zoom In", action: #selector(EditorWindowController.zoomIn(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Zoom Out", action: #selector(EditorWindowController.zoomOut(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Actual Size", action: #selector(EditorWindowController.zoomActual(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Zoom to Fit", action: #selector(EditorWindowController.zoomFit(_:)), keyEquivalent: "")
        for i in m.items { i.target = controller }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: zoomButton.bounds.height + 4), in: zoomButton)
    }

    @objc private func moreTapped(_ sender: NSView) {
        let m = NSMenu()
        let items: [(String, Selector)] = [
            ("Open in Preview", #selector(EditorWindowController.openInPreview(_:))),
            ("Print…", #selector(EditorWindowController.printImage(_:))),
        ]
        for (t, s) in items {
            let i = m.addItem(withTitle: t, action: s, keyEquivalent: "")
            i.target = controller
        }
        m.addItem(.separator())
        let clear = m.addItem(withTitle: "Clear all marks", action: #selector(clearAll), keyEquivalent: "")
        clear.target = self
        m.addItem(.separator())
        let settings = m.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func clearAll() { controller?.clearAnnotations() }
    @objc private func openSettings() { SettingsWindowController.shared.show() }
}

/// Color / size / shape options for the drawing tools.
@MainActor
final class ToolOptionsViewController: NSViewController {
    private let tool: EditorTool
    private let onChange: () -> Void
    private let onClearAll: () -> Void

    private var sizeRange: ClosedRange<Double> {
        switch tool {
        case .pen: return 1...20
        case .highlighter: return 6...48
        case .shapes: return 1...16
        default: return 10...72
        }
    }

    private var swatches: [NSButton] = []

    init(tool: EditorTool, onChange: @escaping () -> Void, onClearAll: @escaping () -> Void) {
        self.tool = tool
        self.onChange = onChange
        self.onClearAll = onClearAll
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)

        if tool == .eraser {
            let b = NSButton(title: "Clear all marks", target: self, action: #selector(clearAll))
            b.bezelStyle = .rounded
            stack.addArrangedSubview(b)
            view = stack
            return
        }

        if tool == .shapes {
            let seg = NSSegmentedControl(images: ShapeKind.allCases.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.title)! },
                                         trackingMode: .selectOne, target: self, action: #selector(shapeChanged(_:)))
            let current = ShapeKind(rawValue: Prefs.shared.string("shapeKind")) ?? .rectangle
            seg.selectedSegment = ShapeKind.allCases.firstIndex(of: current) ?? 0
            for (i, k) in ShapeKind.allCases.enumerated() { seg.setToolTip(k.title, forSegment: i) }
            stack.addArrangedSubview(seg)
        }

        let row = NSStackView()
        row.spacing = 6
        let selected = Prefs.shared.int(tool.colorKey)
        for (i, color) in Palette.colors.enumerated() {
            let b = NSButton(title: "", target: self, action: #selector(colorChanged(_:)))
            b.tag = i
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.backgroundColor = color.cgColor
            b.layer?.cornerRadius = 11
            b.layer?.borderWidth = i == selected ? 3 : 1
            b.layer?.borderColor = i == selected ? NSColor.controlAccentColor.cgColor : NSColor.separatorColor.cgColor
            b.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([b.widthAnchor.constraint(equalToConstant: 22), b.heightAnchor.constraint(equalToConstant: 22)])
            swatches.append(b)
            row.addArrangedSubview(b)
        }
        stack.addArrangedSubview(row)

        let sizeLabel = NSTextField(labelWithString: tool == .text ? "Text size" : "Thickness")
        sizeLabel.font = .systemFont(ofSize: 11)
        sizeLabel.textColor = .secondaryLabelColor
        let slider = NSSlider(value: Prefs.shared.double(tool.sizeKey), minValue: sizeRange.lowerBound,
                              maxValue: sizeRange.upperBound, target: self, action: #selector(sizeChanged(_:)))
        slider.widthAnchor.constraint(equalToConstant: 236).isActive = true
        stack.addArrangedSubview(sizeLabel)
        stack.addArrangedSubview(slider)

        if tool == .shapes {
            let fill = NSButton(checkboxWithTitle: "Fill (rectangle & ellipse)", target: self, action: #selector(fillChanged(_:)))
            fill.state = Prefs.shared.bool("shapeFill") ? .on : .off
            stack.addArrangedSubview(fill)
        }
        view = stack
    }

    @objc private func colorChanged(_ sender: NSButton) {
        Prefs.shared.set(sender.tag, tool.colorKey)
        for b in swatches {
            b.layer?.borderWidth = b.tag == sender.tag ? 3 : 1
            b.layer?.borderColor = b.tag == sender.tag ? NSColor.controlAccentColor.cgColor : NSColor.separatorColor.cgColor
        }
        onChange()
    }

    @objc private func sizeChanged(_ sender: NSSlider) {
        Prefs.shared.set(sender.doubleValue.rounded(), tool.sizeKey)
        onChange()
    }

    @objc private func shapeChanged(_ sender: NSSegmentedControl) {
        let k = ShapeKind.allCases[max(0, sender.selectedSegment)]
        Prefs.shared.set(k.rawValue, "shapeKind")
        onChange()
    }

    @objc private func fillChanged(_ sender: NSButton) {
        Prefs.shared.set(sender.state == .on, "shapeFill")
        onChange()
    }

    @objc private func clearAll() { onClearAll() }
}
