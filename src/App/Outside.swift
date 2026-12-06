import AppKit
import AVFoundation
import ScreenCaptureKit
import ServiceManagement
import UniformTypeIdentifiers

/// Every way SnipToolsMac reaches outside itself: the screen (ScreenCaptureKit), permission prompts,
/// System Settings, Finder, Preview, the Trash, Open and Save sheets, printing, sharing, dragging into other apps, the
/// login item, macOS's list of its own shortcuts, the clipboard, settings storage, focus, the pointer,
/// starting another process and quitting. The tests swap these out, so they can run every
/// feature without changing anything on the Mac.
@MainActor
enum Outside {
    // Screen and permissions
    static var shareableContent: () async throws -> SCShareableContent = {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }
    nonisolated(unsafe) static var startCapture: (SCStream) async throws -> Void = { try await $0.startCapture() }
    nonisolated(unsafe) static var stopCapture: (SCStream) async throws -> Void = { try await $0.stopCapture() }
    static var hasScreenRecording: () -> Bool = { CGPreflightScreenCaptureAccess() }
    static var requestScreenRecording: () -> Bool = { CGRequestScreenCaptureAccess() }
    static var microphoneStatus: () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }
    static var requestMicrophone: (@escaping @Sendable (Bool) -> Void) -> Void = {
        AVCaptureDevice.requestAccess(for: .audio, completionHandler: $0)
    }

    // Other apps and files
    static var open: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    static var openFiles: ([URL], URL) -> Void = { files, app in
        NSWorkspace.shared.open(files, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    static var reveal: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    static var moveToTrash: (URL) -> Void = { NSWorkspace.shared.recycle([$0]) { _, _ in } }
    static var chooseImage: () -> URL? = {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }
    /// Shows the Save sheet, then calls back with where to save (nil when cancelled).
    static var askWhereToSave: (NSSavePanel, NSWindow, @escaping (URL?) -> Void) -> Void = { panel, window, done in
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { done(response == .OK ? panel.url : nil) }
        }
    }
    static var print: (NSPrintOperation, NSWindow) -> Void = {
        $0.runModal(for: $1, delegate: nil, didRun: nil, contextInfo: nil)
    }
    static var share: ([URL], NSRect, NSView) -> Void = { items, rect, view in
        NSSharingServicePicker(items: items).show(relativeTo: rect, of: view, preferredEdge: .minY)
    }
    static var drag: (any NSView & NSDraggingSource, NSDraggingItem, NSEvent) -> Void = { view, item, event in
        view.beginDraggingSession(with: [item], event: event, source: view)
    }

    // The Mac's settings, focus and processes
    static var loginItem: LoginItem = SMAppService.mainApp
    static var shortcutsDomain = "com.apple.symbolichotkeys" as CFString
    static var pasteboard: NSPasteboard = .general
    static var defaults: UserDefaults = .standard
    static var activate: (NSRunningApplication) -> Void = { app in
        NSApp.yieldActivation(to: app)
        app.activate(from: NSRunningApplication.current, options: [])
    }
    /// Moves the pointer to a Quartz (top-left origin) point.
    static var moveMouse: (CGPoint) -> Void = { p in
        CGWarpMouseCursorPosition(p)
        CGAssociateMouseAndMouseCursorPosition(1)
    }
    static var terminate: () -> Void = { NSApp.terminate(nil) }
}
