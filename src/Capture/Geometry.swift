import AppKit

enum Geometry {
    /// Height of the primary display — the reference for flipping between Quartz (top-left origin)
    /// and AppKit (bottom-left origin) global coordinates.
    static var primaryHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    /// Quartz global rect (CGWindowList / CGDisplayBounds) → AppKit global rect.
    static func appKitRect(fromQuartz r: CGRect, primaryHeight: CGFloat = Geometry.primaryHeight) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    /// Converts a rect in AppKit global points (inside `displayFrame`) to a pixel rect in an image
    /// of that display whose origin is top-left. Edges are rounded (not floored/ceiled) so a
    /// selection never grows by an extra pixel, then clamped to the image.
    static func pixelRect(for rect: CGRect, displayFrame: CGRect, scale: CGFloat,
                          imageWidth: Int, imageHeight: Int) -> CGRect {
        let x0 = ((rect.minX - displayFrame.minX) * scale).rounded()
        let x1 = ((rect.maxX - displayFrame.minX) * scale).rounded()
        let y0 = ((displayFrame.maxY - rect.maxY) * scale).rounded()
        let y1 = ((displayFrame.maxY - rect.minY) * scale).rounded()
        let cx0 = min(max(x0, 0), CGFloat(imageWidth))
        let cx1 = min(max(x1, 0), CGFloat(imageWidth))
        let cy0 = min(max(y0, 0), CGFloat(imageHeight))
        let cy1 = min(max(y1, 0), CGFloat(imageHeight))
        return CGRect(x: cx0, y: cy0, width: max(0, cx1 - cx0), height: max(0, cy1 - cy0))
    }

    /// Point in AppKit global coordinates → pixel in a top-left-origin display image.
    static func pixelPoint(for p: CGPoint, displayFrame: CGRect, scale: CGFloat) -> CGPoint {
        CGPoint(x: (p.x - displayFrame.minX) * scale, y: (displayFrame.maxY - p.y) * scale)
    }

    /// Normalised rect from two corners.
    static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Square-constrained rect anchored at `a` towards `b`.
    static func squareRect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        let side = min(abs(b.x - a.x), abs(b.y - a.y))
        let end = CGPoint(x: a.x + (b.x >= a.x ? side : -side), y: a.y + (b.y >= a.y ? side : -side))
        return rect(a, end)
    }

    static func clamp(_ p: CGPoint, to r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }

    /// Fits `size` inside `bounds` keeping aspect ratio (never upscales).
    static func fit(_ size: CGSize, in bounds: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let s = min(1, min(bounds.width / size.width, bounds.height / size.height))
        return CGSize(width: (size.width * s).rounded(), height: (size.height * s).rounded())
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Backing pixels per point for this display, from the actual display mode when possible.
    var pixelScale: CGFloat {
        if let mode = CGDisplayCopyDisplayMode(displayID), frame.width > 0 {
            let s = CGFloat(mode.pixelWidth) / frame.width
            if s >= 1 { return s }
        }
        return backingScaleFactor
    }

    static func screen(containing point: CGPoint) -> NSScreen? {
        screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    static var underMouse: NSScreen {
        screen(containing: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens[0]
    }
}
