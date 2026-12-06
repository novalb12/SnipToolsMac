import AppKit

enum FileNames {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f
    }()

    /// "Screenshot 2026-12-05 at 22.48.13"
    static func screenshot(_ date: Date = Date()) -> String {
        "Screenshot \(formatter.string(from: date))"
    }

    /// "Screen Recording 2026-12-05 at 22.48.13"
    static func recording(_ date: Date = Date()) -> String {
        "Screen Recording \(formatter.string(from: date))"
    }

    /// Adds " 2", " 3"… before the extension until the name is free.
    static func unique(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let dir = url.deletingLastPathComponent()
        var i = 2
        while true {
            let candidate = dir.appendingPathComponent("\(base) \(i)").appendingPathExtension(ext)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            i += 1
        }
    }
}

enum TempFiles {
    static var directory = FileManager.default.temporaryDirectory.appendingPathComponent("SnipToolsMac", isDirectory: true)

    /// Writes a PNG into SnipToolsMac's temp folder (used for drag-and-drop and sharing).
    static func writePNG(_ image: CGImage, name: String) -> URL? {
        guard let data = ImageOps.pngData(image) else { return nil }
        let url = directory.appendingPathComponent(name).appendingPathExtension("png")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            Log.error("temp write failed: \(error)")
            return nil
        }
    }

    /// Removes temp files older than a day.
    static func cleanUp() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-86_400)
        for url in items {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if date < cutoff { try? fm.removeItem(at: url) }
        }
    }
}
