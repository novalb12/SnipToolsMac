import Foundation
import Vision

/// Finds email addresses and phone numbers in OCR results (Windows' "Quick redact").
enum QuickRedact {
    private static let emailRegex = try! NSRegularExpression(
        pattern: #"[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}"#, options: [.caseInsensitive])
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue)

    /// Email addresses and phone numbers (7+ digits) in one line of text.
    static func sensitiveRanges(in s: String) -> [NSRange] {
        let ns = s as NSString
        let all = NSRange(location: 0, length: ns.length)
        var ranges = emailRegex.matches(in: s, range: all).map(\.range)
        if let d = detector {
            ranges += d.matches(in: s, range: all)
                .filter { digitCount(ns.substring(with: $0.range)) >= 7 }
                .map(\.range)
        }
        return ranges
    }

    /// Normalised (Vision, bottom-left origin) boxes covering sensitive text.
    static func sensitiveBoxes(in lines: [TextRecognizer.Line]) -> [CGRect] {
        var out: [CGRect] = []
        for line in lines {
            let s = line.text
            for r in sensitiveRanges(in: s) {
                guard let swiftRange = Range(r, in: s) else { continue }
                if let box = try? line.candidate.boundingBox(for: swiftRange) {
                    out.append(box.boundingBox)
                } else {
                    out.append(line.box)
                }
            }
        }
        return out
    }

    static func digitCount(_ s: String) -> Int {
        s.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count
    }
}
