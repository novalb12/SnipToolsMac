import Foundation
import os

/// Tiny logger: unified log (subsystem app.sniptoolsmac) + ~/Library/Logs/SnipToolsMac/SnipToolsMac.log.
enum Log {
    private static let logger = Logger(subsystem: "app.sniptoolsmac", category: "app")
    private static let queue = DispatchQueue(label: "app.sniptoolsmac.log")
    static var fileURL: URL = {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/SnipToolsMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("SnipToolsMac.log")
    }()
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func info(_ message: @autoclosure () -> String) {
        let m = message()
        logger.info("\(m, privacy: .public)")
        write("INFO  " + m)
    }

    static func error(_ message: @autoclosure () -> String) {
        let m = message()
        logger.error("\(m, privacy: .public)")
        write("ERROR " + m)
    }

    private static func write(_ line: String) {
        let text = "\(stamp.string(from: Date())) \(line)\n"
        queue.async {
            guard let data = text.data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: fileURL) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: data)
            } else {
                try? data.write(to: fileURL)
            }
            trimIfNeeded()
        }
    }

    private static var writes = 0
    private static func trimIfNeeded() {
        writes += 1
        guard writes % 200 == 0,
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? Int, size > 2_000_000,
              let data = try? Data(contentsOf: fileURL) else { return }
        try? data.suffix(500_000).write(to: fileURL)
    }
}
