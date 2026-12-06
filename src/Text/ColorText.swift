import AppKit

enum ColorText {
    /// sRGB components 0…255.
    static func components(_ color: NSColor) -> (r: Int, g: Int, b: Int) {
        let c = color.usingColorSpace(.sRGB) ?? color
        func v(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return (v(c.redComponent), v(c.greenComponent), v(c.blueComponent))
    }

    static func format(_ color: NSColor, as format: ColorFormat) -> String {
        let (r, g, b) = components(color)
        switch format {
        case .hex:
            return String(format: "#%02X%02X%02X", r, g, b)
        case .rgb:
            return "rgb(\(r), \(g), \(b))"
        case .hsl:
            let (h, s, l) = hsl(r: r, g: g, b: b)
            return "hsl(\(h), \(s)%, \(l)%)"
        }
    }

    /// Hue in degrees, saturation and lightness in percent (rounded).
    static func hsl(r: Int, g: Int, b: Int) -> (Int, Int, Int) {
        let rf = Double(r) / 255, gf = Double(g) / 255, bf = Double(b) / 255
        let mx = max(rf, gf, bf), mn = min(rf, gf, bf)
        let l = (mx + mn) / 2
        var h = 0.0, s = 0.0
        let d = mx - mn
        if d > 0.000_001 {
            s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
            switch mx {
            case rf: h = (gf - bf) / d + (gf < bf ? 6 : 0)
            case gf: h = (bf - rf) / d + 2
            default: h = (rf - gf) / d + 4
            }
            h *= 60
        }
        return (Int(h.rounded()) % 360, Int((s * 100).rounded()), Int((l * 100).rounded()))
    }
}
