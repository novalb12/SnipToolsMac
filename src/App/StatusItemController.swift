import AppKit

/// SnipToolsMac's icon in the menu bar.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    static let shared = StatusItemController()

    private(set) var item: NSStatusItem?
    private let menu = NSMenu()
    private let icon = MenuBarIcon.make()

    func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = icon
        item.button?.toolTip = "SnipToolsMac"
        menu.delegate = self
        item.menu = menu
        self.item = item
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let shortcut = Prefs.shared.hotkey
        @discardableResult func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            i.target = self
            return i
        }

        if RecordingController.shared.isActive {
            menu.addItem(withTitle: "Stop recording", action: #selector(stopRecording), keyEquivalent: "")
                .target = self
            menu.addItem(.separator())
        }

        let snip = menu.addItem(withTitle: "New snip", action: #selector(newSnip), keyEquivalent: shortcut.menuKeyEquivalent)
        snip.keyEquivalentModifierMask = shortcut.menuModifierMask
        snip.target = self

        menu.addItem(.separator())
        for tool in CaptureTool.allCases {
            add(tool.title, #selector(startTool(_:))).representedObject = tool
        }
        add("Record screen", #selector(record))
        menu.addItem(.separator())
        add("Open image…", #selector(openImage))
        if EditorController.shared.hasLastImage {
            add("Reopen last snip", #selector(reopenLast))
        }
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Quit SnipToolsMac", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
    }

    @objc private func newSnip() { after { SnipController.shared.start() } }
    @objc private func startTool(_ sender: NSMenuItem) {
        guard let tool = sender.representedObject as? CaptureTool else { return }
        after { SnipController.shared.start(kind: .image, tool: tool) }
    }
    @objc private func record() { after { SnipController.shared.start(kind: .video) } }
    @objc private func stopRecording() { RecordingController.shared.stopFromShortcut() }
    @objc private func openImage() { EditorController.shared.openFromPanel() }
    @objc private func reopenLast() { EditorController.shared.reopenLast() }
    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func quit() { Outside.terminate() }

    /// Lets the menu close before the screen is frozen (so it isn't in the snip).
    private func after(_ block: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { MainActor.assumeIsolated { block() } }
    }

    // MARK: Recording indicator

    func setRecording(_ recording: Bool, elapsed: String? = nil) {
        guard let button = item?.button else { return }
        if recording {
            item?.length = NSStatusItem.variableLength
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording")
            button.image?.isTemplate = false
            button.contentTintColor = .systemRed
            button.title = elapsed.map { " \($0)" } ?? ""
            button.imagePosition = .imageLeading
        } else {
            item?.length = NSStatusItem.squareLength
            button.image = icon
            button.contentTintColor = nil
            button.title = ""
        }
    }
}

/// SnipToolsMac's mark in one colour: the app icon's dashed outline with the piece lifted out of it.
/// A template image, so the menu bar tints it to match.
enum MenuBarIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { bounds in
            /// The lifted piece, turned a little; grown by `g` points for the gap around it.
            func piece(grownBy g: CGFloat) -> NSBezierPath {
                let p = NSBezierPath(roundedRect: NSRect(x: -4.6 - g, y: -3.3 - g, width: 9.2 + 2 * g, height: 6.6 + 2 * g),
                                     xRadius: 1.5 + g, yRadius: 1.5 + g)
                var place = AffineTransform(translationByX: 12.3, byY: 6.1)
                place.rotate(byDegrees: -9)
                p.transform(using: place)
                return p
            }
            NSColor.black.set()
            NSGraphicsContext.saveGraphicsState()
            let aroundPiece = NSBezierPath(rect: bounds)
            aroundPiece.append(piece(grownBy: 1.2))
            aroundPiece.windingRule = .evenOdd
            aroundPiece.addClip()
            let outline = NSBezierPath(roundedRect: NSRect(x: 0.8, y: 8.1, width: 10.2, height: 7.2), xRadius: 1.6, yRadius: 1.6)
            outline.lineWidth = 1.3
            outline.lineCapStyle = .round
            outline.setLineDash([1.7, 2.307], count: 2, phase: 0)   // 8 dashes that close evenly
            outline.stroke()
            NSGraphicsContext.restoreGraphicsState()
            piece(grownBy: 0).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "SnipToolsMac"
        return image
    }
}
