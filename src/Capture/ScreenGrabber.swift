import AppKit
import ScreenCaptureKit

/// One display, frozen at the moment the shortcut was pressed.
struct FrozenDisplay {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    /// AppKit global frame in points.
    let frame: CGRect
    /// Image pixels per point (image.width / frame.width).
    let scale: CGFloat
    let image: CGImage
}

enum CaptureError: Error, LocalizedError {
    case noPermission
    case displayNotFound
    case windowNotFound
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noPermission: return "SnipToolsMac doesn't have Screen Recording permission."
        case .displayNotFound: return "The display couldn't be found."
        case .windowNotFound: return "The window couldn't be found."
        case .failed(let s): return s
        }
    }
}

/// ScreenCaptureKit wrapper: freezes every display, captures single windows.
@MainActor
final class ScreenGrabber {
    static let shared = ScreenGrabber()
    private init() {}

    /// Debug harness and tests: a synthetic picture stands in for every display and nothing real is
    /// captured (so no permission is needed).
    static var fakeScreens = false

    /// Our own windows that must never appear in a snip (overlays, pop-ups, recording chrome).
    /// Windows not in this set (the editor, settings) are captured like any other app's.
    var excludedWindowNumbers: (() -> Set<CGWindowID>)?

    /// The displays and windows on screen right now.
    func content() async throws -> SCShareableContent {
        do {
            return try await Outside.shareableContent()
        } catch {
            Log.error("SCShareableContent failed: \(error)")
            if !Permissions.hasScreenRecording { throw CaptureError.noPermission }
            throw error
        }
    }

    /// Pays ScreenCaptureKit's one-time setup cost early so the first real snip is instant.
    func prewarm() {
        guard Permissions.hasScreenRecording else { return }
        Task { @MainActor in
            do {
                let c = try await content()
                guard let d = c.displays.first else { return }
                let filter = SCContentFilter(display: d, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.width = 32
                config.height = 32
                config.showsCursor = false
                _ = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                Log.info("capture pipeline warmed up")
            } catch {
                Log.error("prewarm failed: \(error)")
            }
        }
    }

    /// Captures every display at full resolution, in parallel.
    func freezeAllDisplays() async throws -> [FrozenDisplay] {
        if ScreenGrabber.fakeScreens { return NSScreen.screens.compactMap(fakeDisplay) }
        guard Permissions.hasScreenRecording else { throw CaptureError.noPermission }
        let content = try await content()
        let screens = NSScreen.screens
        let excluded = excludedWindowNumbers?() ?? []
        let excludedWindows = content.windows.filter { excluded.contains($0.windowID) }

        var jobs: [(NSScreen, SCDisplay, SCContentFilter, SCStreamConfiguration)] = []
        for screen in screens {
            guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { continue }
            let config = SCStreamConfiguration()
            let scale = screen.pixelScale
            config.width = Int((screen.frame.width * scale).rounded())
            config.height = Int((screen.frame.height * scale).rounded())
            config.showsCursor = false
            config.captureResolution = .best
            jobs.append((screen, display, SCContentFilter(display: display, excludingWindows: excludedWindows), config))
        }
        if jobs.isEmpty { throw CaptureError.displayNotFound }

        let images: [Int: CGImage] = try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
            for (i, job) in jobs.enumerated() {
                let filter = job.2, config = job.3
                group.addTask {
                    let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    return (i, img)
                }
            }
            var out: [Int: CGImage] = [:]
            for try await (i, img) in group { out[i] = img }
            return out
        }

        return jobs.enumerated().compactMap { i, job in
            guard let img = images[i] else { return nil }
            let frame = job.0.frame
            return FrozenDisplay(screen: job.0, displayID: job.0.displayID, frame: frame,
                                 scale: CGFloat(img.width) / frame.width, image: img)
        }
    }

    private func fakeDisplay(_ screen: NSScreen) -> FrozenDisplay? {
        let scale = screen.pixelScale
        guard let img = DebugCommands.sampleImage(width: Int(screen.frame.width * scale),
                                                  height: Int(screen.frame.height * scale)) else { return nil }
        return FrozenDisplay(screen: screen, displayID: screen.displayID, frame: screen.frame, scale: scale, image: img)
    }

    /// Captures one window by itself (no overlapping windows, no shadow, transparent corners).
    func captureWindow(id: CGWindowID) async throws -> CGImage {
        if ScreenGrabber.fakeScreens { throw CaptureError.windowNotFound }
        let content = try await content()
        guard let window = content.windows.first(where: { $0.windowID == id }) else {
            throw CaptureError.windowNotFound
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        let rect = filter.contentRect
        config.width = max(1, Int((rect.width * scale).rounded()))
        config.height = max(1, Int((rect.height * scale).rounded()))
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        config.backgroundColor = CGColor.clear
        config.pixelFormat = kCVPixelFormatType_32BGRA
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
