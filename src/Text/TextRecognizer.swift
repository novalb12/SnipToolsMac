import AppKit
import Vision

/// On-device OCR with Vision.
enum TextRecognizer {
    struct Line {
        let text: String
        /// Normalised bounding box (Vision coordinates: origin bottom-left, 0…1).
        let box: CGRect
        let observation: VNRecognizedTextObservation
        let candidate: VNRecognizedText
    }

    /// All recognised lines, in reading order.
    static func lines(in image: CGImage) async -> [Line] {
        await withCheckedContinuation { (cont: CheckedContinuation<[Line], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    Log.error("OCR failed: \(error)")
                    cont.resume(returning: [])
                    return
                }
                let obs = request.results ?? []
                var lines: [Line] = []
                for o in obs {
                    guard let c = o.topCandidates(1).first else { continue }
                    lines.append(Line(text: c.string, box: o.boundingBox, observation: o, candidate: c))
                }
                cont.resume(returning: sortReadingOrder(lines))
            }
        }
    }

    /// Plain text of everything in the image ("Copy all text").
    static func recognize(_ image: CGImage) async -> String {
        await lines(in: image).map(\.text).joined(separator: "\n")
    }

    /// The "Remove line breaks from copied text" setting, applied.
    @MainActor
    static func applyLineBreakSetting(_ text: String) -> String {
        Prefs.shared.textRemoveLineBreaks ? text.replacingOccurrences(of: "\n", with: " ") : text
    }

    /// Top-to-bottom, then left-to-right for lines that sit on the same row.
    static func sortReadingOrder(_ lines: [Line]) -> [Line] {
        let byTop = lines.sorted { $0.box.midY > $1.box.midY }
        var rows: [[Line]] = []
        for line in byTop {
            if let last = rows.last?.last,
               abs(last.box.midY - line.box.midY) < min(last.box.height, line.box.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.flatMap { $0.sorted { $0.box.minX < $1.box.minX } }
    }
}
