import CoreGraphics

/// "Draw and hold": turns a rough pen stroke into a clean line, rectangle or ellipse.
enum ShapeRecognizer {
    struct Result: Equatable {
        let kind: ShapeKind
        let start: CGPoint
        let end: CGPoint
    }

    static func recognize(_ pts: [CGPoint]) -> Result? {
        guard pts.count >= 6, let first = pts.first, let last = pts.last else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        var pathLength: CGFloat = 0
        for i in 0..<pts.count {
            let p = pts[i]
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
            if i > 0 { pathLength += hypot(p.x - pts[i - 1].x, p.y - pts[i - 1].y) }
        }
        let w = maxX - minX, h = maxY - minY
        let diag = hypot(w, h)
        guard diag >= 16, pathLength > 0 else { return nil }

        // Straight line: every point stays close to the chord, and the stroke doesn't double back.
        let chord = hypot(last.x - first.x, last.y - first.y)
        if chord >= 16 && chord >= pathLength * 0.85 {
            let maxDev = pts.map { Annotation.distance($0, first, last) }.max() ?? 0
            if maxDev <= max(5, chord * 0.07) {
                return Result(kind: .line, start: first, end: last)
            }
        }

        // Closed shapes: the stroke ends near where it started.
        let closed = chord <= diag * 0.3
        guard closed, w >= 12, h >= 12 else { return nil }
        let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
        let rx = w / 2, ry = h / 2
        var ellipseErr: CGFloat = 0, rectErr: CGFloat = 0
        let half = min(w, h) / 2
        for p in pts {
            let nx = (p.x - cx) / rx, ny = (p.y - cy) / ry
            ellipseErr += abs(sqrt(nx * nx + ny * ny) - 1)
            let edge = min(abs(p.x - minX), abs(p.x - maxX), abs(p.y - minY), abs(p.y - maxY))
            rectErr += edge / half
        }
        ellipseErr /= CGFloat(pts.count)
        rectErr /= CGFloat(pts.count)
        let a = CGPoint(x: minX, y: minY), b = CGPoint(x: maxX, y: maxY)
        if rectErr < ellipseErr && rectErr < 0.12 { return Result(kind: .rectangle, start: a, end: b) }
        if ellipseErr <= rectErr && ellipseErr < 0.16 { return Result(kind: .ellipse, start: a, end: b) }
        return nil
    }
}
