import AppKit

/// Opens snips in the editor. Like Windows' default, one editor window is reused: a new snip
/// replaces the one on screen (its edits were already copied to the clipboard).
@MainActor
final class EditorController {
    static let shared = EditorController()
    private init() {}

    private var controller: EditorWindowController?
    private var lastImage: (CGImage, CGFloat)?

    var hasLastImage: Bool { lastImage != nil }

    func open(image: CGImage, scale: CGFloat, showText: Bool = false) {
        lastImage = (image, scale)
        if let c = controller, c.window?.isVisible == true {
            c.load(image: image, scale: scale)
            c.showWindow()
        } else {
            let c = EditorWindowController(image: image, scale: scale)
            c.onClose = { [weak self, weak c] in
                if self?.controller === c { self?.controller = nil }
            }
            controller = c
            c.showWindow()
        }
        if showText { controller?.showTextActions() }
    }

    /// Closes the editor, if it's open. A new snip replaces the old one, like on Windows.
    func close() {
        controller?.closeEditor()
    }

    func reopenLast() {
        guard let (img, scale) = lastImage else { return }
        open(image: img, scale: scale)
    }

    func openFromPanel() {
        if let url = Outside.chooseImage() { openFile(url) }
    }

    func openFile(_ url: URL) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            NSSound.beep()
            return
        }
        // Screenshots carry 144 DPI (2×); ordinary images are 72 DPI (1×).
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = (props?[kCGImagePropertyDPIWidth] as? Double) ?? 72
        let scale = min(3, max(1, (dpi / 72).rounded()))
        open(image: img, scale: CGFloat(scale))
    }
}
