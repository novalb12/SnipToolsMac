import AppKit

/// Puts images on the clipboard instantly: the pasteboard gets a promise for PNG and TIFF, and
/// the (possibly large) encoding only happens when an app actually pastes. macOS's clipboard
/// history skips promises, so `keepInHistory` can swap in the finished PNG afterwards.
@MainActor
final class Clipboard {
    static let shared = Clipboard()
    private init() {}

    private var provider: ImageProvider?
    /// The last image copied, and the clipboard's change count right after.
    private var copied: (image: CGImage, changeCount: Int)?

    func copy(image: CGImage) {
        let pb = Outside.pasteboard
        if let c = copied, c.image === image, c.changeCount == pb.changeCount { return }   // already there
        pb.clearContents()
        let item = NSPasteboardItem()
        let p = ImageProvider(image: image)
        item.setDataProvider(p, forTypes: [.png, .tiff])
        if pb.writeObjects([item]) {
            p.changeCount = pb.changeCount
            provider = p
        } else {
            // Fallback: write eagerly.
            pb.clearContents()
            if let png = ImageOps.pngData(image) { pb.setData(png, forType: .png) }
            provider = nil
        }
        copied = (image, pb.changeCount)
        Log.info("copied image \(image.width)×\(image.height)")
    }

    func copy(text: String) {
        let pb = Outside.pasteboard
        pb.clearContents()
        pb.setString(text, forType: .string)
        provider = nil
    }

    func copy(fileURL: URL) {
        let pb = Outside.pasteboard
        pb.clearContents()
        pb.writeObjects([fileURL as NSURL])
        provider = nil
    }

    /// Before quitting, resolve a pending promise so the image stays pasteable after SnipToolsMac exits.
    func flushPromises() {
        guard let p = pending, let png = ImageOps.pngData(p.image) else { return }
        replace(p, with: png)
    }

    /// With "Save snips to the clipboard history" on, swaps the pending promise for the finished PNG,
    /// made off the main thread. Does nothing if something else is copied in the meantime.
    func keepInHistory() {
        guard Prefs.shared.snipsInClipboardHistory, let p = pending, !p.replacing else { return }
        p.replacing = true
        let image = p.image
        Task {
            let png = await Task.detached { ImageOps.pngData(image) }.value
            if let png, self.pending === p { self.replace(p, with: png) }
        }
    }

    /// The promise on the clipboard, while it's still SnipToolsMac's and still wanted.
    private var pending: ImageProvider? {
        guard let p = provider, !p.finished, Outside.pasteboard.changeCount == p.changeCount else { return nil }
        return p
    }

    private func replace(_ p: ImageProvider, with png: Data) {
        let pb = Outside.pasteboard
        pb.clearContents()
        pb.setData(png, forType: .png)
        provider = nil
        copied = (p.image, pb.changeCount)
    }

    fileprivate func providerFinished(_ p: ImageProvider) {
        if provider === p { provider = nil }
    }
}

private final class ImageProvider: NSObject, NSPasteboardItemDataProvider {
    let image: CGImage
    var finished = false
    var changeCount = 0
    /// The finished PNG is being made to replace this promise (see `keepInHistory`).
    var replacing = false
    private var pngCache: Data?

    init(image: CGImage) {
        self.image = image
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        switch type {
        case .png:
            if pngCache == nil { pngCache = ImageOps.pngData(image) }
            if let d = pngCache { item.setData(d, forType: .png) }
        case .tiff:
            if let d = ImageOps.tiffData(image) { item.setData(d, forType: .tiff) }
        default:
            break
        }
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        finished = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated { Clipboard.shared.providerFinished(self) }
        }
    }
}
