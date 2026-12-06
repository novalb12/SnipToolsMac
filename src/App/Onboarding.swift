import AppKit

/// What happens when SnipToolsMac can't see the screen. macOS's own prompt (Open System Settings / Deny)
/// is asked for once, on the very first run. After that, Deny included, macOS isn't asked again: a small
/// window explains how to turn the permission on, with Quit and Open System Settings.
@MainActor
final class Onboarding: NSObject, NSWindowDelegate {
    static let shared = Onboarding()
    private var window: NSWindow?

    func show() {
        if !Prefs.shared.askedForScreenRecording {
            Prefs.shared.askedForScreenRecording = true
            // Shows macOS's prompt and lists SnipToolsMac in System Settings.
            Permissions.requestScreenRecording()
            return
        }
        if let w = window {
            AppActivation.bringToFront(w)
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 260),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "SnipToolsMac"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = makeContent()
        w.center()
        window = w
        AppActivation.bringToFront(w)
    }

    private func makeContent() -> NSView {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let title = NSTextField(labelWithString: "SnipToolsMac can't see your screen")
        title.font = .systemFont(ofSize: 17, weight: .semibold)

        let body = NSTextField(wrappingLabelWithString:
            "Screen Recording is off for SnipToolsMac, so it can't take snips. To turn it on, open System Settings › Privacy & Security › Screen & System Audio Recording and switch SnipToolsMac on (if it isn't in the list, click + and choose it from Applications). Then open SnipToolsMac again.")
        body.font = .systemFont(ofSize: 13)
        body.textColor = .secondaryLabelColor
        body.preferredMaxLayoutWidth = 400

        let quit = NSButton(title: "Quit", target: self, action: #selector(quit))
        quit.bezelStyle = .rounded
        let open = NSButton(title: "Open System Settings", target: self, action: #selector(openSettings))
        open.bezelStyle = .rounded
        open.keyEquivalent = "\r"
        quit.controlSize = .large
        open.controlSize = .large
        let buttons = NSStackView(views: [quit, open])
        buttons.spacing = 10
        buttons.distribution = .fillEqually   // two equal buttons across the whole window

        let stack = NSStackView(views: [icon, title, body, buttons])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 30, bottom: 24, right: 30)
        buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -60).isActive = true
        return stack
    }

    @objc private func quit() { Outside.terminate() }

    @objc private func openSettings() { Permissions.openScreenRecordingSettings() }

    func windowWillClose(_ notification: Notification) {
        window = nil
        AppActivation.windowClosed(notification.object as? NSWindow)
    }
}

/// Helpers for showing windows from a menu-bar app.
@MainActor
enum AppActivation {
    /// The app the user was in before SnipToolsMac came forward (kept up to date as they switch apps);
    /// focus goes back to it when SnipToolsMac steps aside.
    static var previousApp: NSRunningApplication?
    private static var activationObserver: NSObjectProtocol?

    /// Follows which app is active, so closing SnipToolsMac's last window can hand focus back to it.
    static func startTracking() {
        guard activationObserver == nil else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != me {
            previousApp = front
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != me else { return }
            MainActor.assumeIsolated { previousApp = app }
        }
    }

    /// Brings a window to the front and shows SnipToolsMac in the Dock / ⌘-Tab while it's open.
    static func bringToFront(_ window: NSWindow) {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Call from `windowWillClose` of SnipToolsMac's normal windows. When the last one closes, SnipToolsMac goes
    /// back to menu-bar-only and, if it was in front, hands focus straight back to the app the
    /// user came from — so ⌘V works right after "copy and close".
    static func windowClosed(_ closing: NSWindow?) {
        func appWindowsOpen(excluding w: NSWindow?) -> Bool {
            NSApp.windows.contains { $0 !== w && $0.isVisible && !($0 is NSPanel) && $0.styleMask.contains(.titled) }
        }
        guard !appWindowsOpen(excluding: closing) else { return }
        if NSApp.isActive { returnFocus() }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if !appWindowsOpen(excluding: nil) && NSApp.activationPolicy() != .accessory {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }

    /// Activates the app the user was in before SnipToolsMac (or just steps aside if it's gone).
    static func returnFocus() {
        if !activate(previousApp) { NSApp.hide(nil) }
    }

    /// Gives focus to `app`. Returns false if it's gone.
    @discardableResult
    static func activate(_ app: NSRunningApplication?) -> Bool {
        guard let app, !app.isTerminated else { return false }
        Outside.activate(app)
        return true
    }
}
