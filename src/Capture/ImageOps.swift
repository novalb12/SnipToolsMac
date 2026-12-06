import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ImageOps {
    /// sRGB, 8-bit, premultiplied BGRA — the layout everything in SnipToolsMac renders into.
    static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    static func context(width: Int, height: Int, colorSpace: CGColorSpace? = nil) -> CGContext? {
        CGContext(data: nil, width: max(1, width), height: max(1, height), bitsPerComponent: 8,
                  bytesPerRow: 0, space: colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: bitmapInfo)
    }

    /// Color space to keep when copying an image (falls back to sRGB for exotic spaces).
    static func workingSpace(of image: CGImage) -> CGColorSpace {
        if let cs = image.colorSpace, cs.model == .rgb { return cs }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    /// Crops to a pixel rect (top-left origin) and returns an independent copy, so the big
    /// frozen frame can be released.
    static func crop(_ image: CGImage, to pixelRect: CGRect) -> CGImage? {
        let r = pixelRect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard r.width >= 1, r.height >= 1, let sub = image.cropping(to: r) else { return nil }
        return materialize(sub)
    }

    /// Deep copy of an image into its own bitmap.
    static func materialize(_ image: CGImage) -> CGImage? {
        guard let ctx = context(width: image.width, height: image.height, colorSpace: workingSpace(of: image)) else {
            return nil
        }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// Crops to the bounding box of `path` (pixel coordinates, top-left origin) and makes
    /// everything outside the path transparent.
    static func lassoCrop(_ image: CGImage, path: CGPath) -> CGImage? {
        let bounds = path.boundingBoxOfPath.integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard bounds.width >= 2, bounds.height >= 2,
              let ctx = context(width: Int(bounds.width), height: Int(bounds.height),
                                colorSpace: workingSpace(of: image)) else { return nil }
        let h = CGFloat(image.height)
        // Image space is top-left origin; the context is bottom-left. A point (x, y) in image space
        // lands at (x - minX, maxY - y) in the context.
        let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -bounds.minX, ty: bounds.maxY)
        let local = CGMutablePath()
        local.addPath(path, transform: flip)
        ctx.addPath(local)
        ctx.clip()
        ctx.interpolationQuality = .none
        // Draw the whole frame so pixel (minX, minY) lands on the context's top-left corner.
        ctx.draw(image, in: CGRect(x: -bounds.minX, y: bounds.maxY - h,
                                   width: CGFloat(image.width), height: h))
        return ctx.makeImage()
    }

    static func encode(_ image: CGImage, as type: UTType, quality: Double = 0.9) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [:]
        if type == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static func pngData(_ image: CGImage) -> Data? { encode(image, as: .png) }

    /// JPEG has no alpha: flatten onto white first.
    static func jpegData(_ image: CGImage, quality: Double = 0.92) -> Data? {
        guard let ctx = context(width: image.width, height: image.height, colorSpace: workingSpace(of: image)) else {
            return nil
        }
        ctx.setFillColor(CGColor.white)
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let flat = ctx.makeImage() else { return nil }
        return encode(flat, as: .jpeg, quality: quality)
    }

    static func tiffData(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).tiffRepresentation(using: .lzw, factor: 0)
    }

    /// Reads one pixel (top-left origin) and returns it as sRGB components 0…1.
    static func sRGBColor(of image: CGImage, x: Int, y: Int) -> (r: Double, g: Double, b: Double)? {
        guard x >= 0, y >= 0, x < image.width, y < image.height,
              let px = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ok: Bool = bytes.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                      bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(px, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard ok else { return nil }
        let a = Double(bytes[3]) / 255
        guard a > 0 else { return (0, 0, 0) }
        return (Double(bytes[0]) / 255 / a, Double(bytes[1]) / 255 / a, Double(bytes[2]) / 255 / a)
    }

    static func nsImage(_ cg: CGImage, scale: CGFloat) -> NSImage {
        NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
    }
}
