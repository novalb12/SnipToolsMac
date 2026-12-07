import AppKit
import AVFoundation
import Carbon.HIToolbox
import CoreMedia
import ScreenCaptureKit
import ServiceManagement
import XCTest
@testable import SnipToolsMac

/// Every feature test starts from the same place: a synthetic picture instead of the real screen,
/// a private clipboard, private settings, and stand-ins for everything that would reach outside
/// the app (System Settings, Finder, Preview, the Trash, Save sheets, printing, permission prompts,
/// quitting…). Nothing on the Mac is changed: when the run ends, the scratch files and settings are
/// removed and the test runner's own preferences are put back as they were.
class SnipToolsMacTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated { TestEnv.prepare() }
    }

    override func tearDown() {
        MainActor.assumeIsolated { TestEnv.cleanUp() }
        super.tearDown()
    }

    /// Each group of tests starts with no files and default settings.
    override class func tearDown() {
        MainActor.assumeIsolated { TestEnv.removeScratch() }
        super.tearDown()
    }
}

/// Once every test has run: nothing is left behind on the Mac.
final class TestRunCleanup: NSObject, XCTestObservation {
    func testBundleDidFinish(_ testBundle: Bundle) {
        MainActor.assumeIsolated { TestEnv.removeEverything() }
    }
}

/// What the app tried to do outside itself.
@MainActor
enum Calls {
    static var opened: [URL] = []
    static var openedFiles: [[URL]] = []
    static var openedWith: [URL] = []
    static var revealed: [[URL]] = []
    static var trashed: [URL] = []
    static var links: [String] = []
    static var printed: [NSPrintOperation] = []
    static var shared: [[URL]] = []
    static var dragged: [NSDraggingItem] = []
    static var activated: [NSRunningApplication] = []
    static var mouseMoves: [CGPoint] = []
    static var terminated = 0
    static var screenRequests = 0
    static var micRequests = 0
    static var permissionResets = 0
    static var chooserShown = 0
    static var savePanels: [NSSavePanel] = []

    static func reset() {
        opened = []; openedFiles = []; openedWith = []; revealed = []; trashed = []; links = []; printed = []
        shared = []; dragged = []; activated = []; mouseMoves = []; savePanels = []
        terminated = 0; screenRequests = 0; micRequests = 0; chooserShown = 0; permissionResets = 0
    }
}

/// SnipToolsMac's login item, without touching the real login items.
final class FakeLoginItem: LoginItem {
    var status: SMAppService.Status = .notRegistered
    var failure: Error?
    var registrations = 0

    func register() throws {
        if let failure { throw failure }
        status = .enabled
        registrations += 1
    }

    func unregister() throws {
        if let failure { throw failure }
        status = .notRegistered
    }
}

@MainActor
enum TestEnv {
    static var hasPermission = true
    static var screenAnswer = false
    static var micStatus: AVAuthorizationStatus = .authorized
    static var micAnswer = true
    static var chosenImage: URL?
    /// The windows on screen, as macOS lists them. Empty unless a test adds some: the tests never
    /// read the Mac's real windows.
    static var windows: [[String: Any]] = []
    /// What is at each path, for code that looks before it puts a link somewhere. Empty unless a test adds
    /// something: the tests never look at the Mac's real folders.
    static var files: [String: PathEntry] = [:]
    /// What putting a link somewhere fails with, when a test wants it to fail.
    static var linkFailure: Error?
    /// The Save sheet that's waiting for an answer (see `answerSave`).
    static var saveReply: ((URL?) -> Void)?
    /// The title to pick the next time a pop-up menu opens (otherwise menus just close).
    static var menuChoice: String?
    static var pendingTimers: [Timer] = []
    private static var pick: (menu: NSMenu, index: Int)?
    static var appDelegate: AppDelegate?
    static let loginItem = FakeLoginItem()
    /// SnipToolsMac's settings and the stand-in for macOS's shortcut settings, kept as files in the scratch folder.
    static let suiteName = scratch.appendingPathComponent("settings").path
    static let defaults = UserDefaults(suiteName: suiteName)!
    static let shortcutsDomain = scratch.appendingPathComponent("symbolichotkeys").path
    static let pasteboard = NSPasteboard(name: NSPasteboard.Name("app.sniptoolsmac.tests"))
    static let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("SnipToolsMacTests", isDirectory: true)
    /// A shortcut nobody uses, so the tests never clash with a running SnipToolsMac's shortcut.
    static let testCombo = KeyCombo(keyCode: UInt32(kVK_F19), modifiers: UInt32(cmdKey | optionKey | controlKey | shiftKey))
    /// Stands in for the app the user came from (focus goes back to it).
    static let previousApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
    private static var started = false
    /// The test runner's own preferences and caches, where AppKit, AVKit and Vision keep small notes
    /// (a player's time display, a compiled text-recognition model). Put back as they were at the end.
    private static let runnerID = Bundle.main.bundleIdentifier ?? "com.apple.dt.xctest.tool"
    private static var runnerPrefsBefore: [String: Any]?   // nil: the runner had no preferences file
    private static var runnerHadCaches = true

    static func prepare() {
        _ = NSApplication.shared
        if !started {
            started = true
            XCTestObservationCenter.shared.addTestObserver(TestRunCleanup())
            if FileManager.default.fileExists(atPath: prefsFile(runnerID).path) {
                runnerPrefsBefore = UserDefaults.standard.persistentDomain(forName: runnerID) ?? [:]
            }
            runnerHadCaches = FileManager.default.fileExists(atPath: runnerCaches.path)
            NSApp.setActivationPolicy(.accessory)
            forget(suiteName)
            forget(shortcutsDomain)
            try? FileManager.default.removeItem(at: scratch)
            // Pop-up menus wait for a click: pick `menuChoice` (if any) and close them right away.
            NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil,
                                                   queue: nil) { note in
                guard let menu = note.object as? NSMenu else { return }
                MainActor.assumeIsolated { TestEnv.answer(menu) }
            }
        }
        NSApp.unhide(nil)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        Calls.reset()
        hasPermission = true
        screenAnswer = false
        micStatus = .authorized
        micAnswer = true
        chosenImage = nil
        windows = []
        files = [:]
        linkFailure = nil
        saveReply = nil
        menuChoice = nil
        loginItem.status = .notRegistered
        loginItem.failure = nil
        loginItem.registrations = 0

        Outside.shareableContent = { throw TestError.noScreenAccess }
        Outside.windowList = { TestEnv.windows }
        Outside.startCapture = { _ in }
        Outside.stopCapture = { _ in }
        Outside.hasScreenRecording = { TestEnv.hasPermission }
        Outside.requestScreenRecording = { Calls.screenRequests += 1; return TestEnv.screenAnswer }
        Outside.resetPermissions = { Calls.permissionResets += 1 }
        Outside.microphoneStatus = { TestEnv.micStatus }
        Outside.requestMicrophone = { done in
            Calls.micRequests += 1
            done(TestEnv.micAnswer)
        }
        Outside.open = { Calls.opened.append($0); return true }
        Outside.openFiles = { files, app in Calls.openedFiles.append(files); Calls.openedWith.append(app) }
        Outside.reveal = { Calls.revealed.append($0) }
        Outside.moveToTrash = { Calls.trashed.append($0) }
        Outside.entry = { TestEnv.files[$0] ?? .nothing }
        Outside.makeLink = { path, destination in
            if let failure = TestEnv.linkFailure { throw failure }
            Calls.links.append(path)
            TestEnv.files[path] = .link(to: destination)
        }
        Outside.chooseImage = { Calls.chooserShown += 1; return TestEnv.chosenImage }
        Outside.askWhereToSave = { panel, _, done in
            Calls.savePanels.append(panel)
            TestEnv.saveReply = done
        }
        Outside.print = { op, _ in Calls.printed.append(op) }
        Outside.share = { urls, _, _ in Calls.shared.append(urls) }
        Outside.drag = { _, item, _ in Calls.dragged.append(item) }
        Outside.loginItem = loginItem
        Outside.shortcutsDomain = shortcutsDomain as CFString
        Outside.pasteboard = pasteboard
        Outside.defaults = defaults
        Outside.activate = { Calls.activated.append($0) }
        Outside.moveMouse = { Calls.mouseMoves.append($0) }
        Outside.terminate = { Calls.terminated += 1 }

        pasteboard.clearContents()
        Log.fileURL = scratch.appendingPathComponent("test.log")
        TempFiles.directory = scratch.appendingPathComponent("temp", isDirectory: true)
        ScreenGrabber.fakeScreens = true
        AppActivation.previousApp = previousApp
        defaults.set(true, forKey: "debugCommands")
        let saveFolder = scratch.appendingPathComponent("saved", isDirectory: true)
        try? FileManager.default.createDirectory(at: saveFolder, withIntermediateDirectories: true)

        let p = Prefs.shared
        p.hotkey = testCombo
        p.afterCapture = .toast
        p.toastSeconds = 6
        p.snipsInClipboardHistory = false
        p.autoCopyEdits = true
        p.copyClosesEditor = true
        p.showSelectionSize = true
        p.textRemoveLineBreaks = false
        p.colorFormat = .hex
        p.recordMic = false
        p.recordSystemAudio = true
        p.recordCountdown = false
        p.lastKind = .image
        p.lastImageTool = .rectangle
        p.lastVideoTool = .rectangle
        p.lastSaveFolder = saveFolder
        for (key, value) in [("penColor", 0), ("highlighterColor", 0), ("shapeColor", 1), ("textColor", 1)] {
            p.set(value, key)
        }
        for (key, value) in [("penWidth", 3.0), ("highlighterWidth", 16.0), ("shapeWidth", 3.0), ("textSize", 18.0)] {
            p.set(value, key)
        }
        p.set("rectangle", "shapeKind")
        p.set(false, "shapeFill")
        RecordingController.shared.recorderFactory = nil
    }

    private static func answer(_ menu: NSMenu) {
        if let title = menuChoice, menu.indexOfItem(withTitle: title) >= 0 {
            menuChoice = nil
            pick = (menu, menu.indexOfItem(withTitle: title))
            // Chosen once the menu has closed (timers in the default mode wait for that).
            RunLoop.main.add(Timer(timeInterval: 0, repeats: false) { _ in
                MainActor.assumeIsolated {
                    if let p = TestEnv.pick { p.menu.performActionForItem(at: p.index) }
                    TestEnv.pick = nil
                }
            }, forMode: .default)
        }
        menu.perform(#selector(NSMenu.cancelTracking), with: nil, afterDelay: 0.05, inModes: [.eventTracking, .default])
    }

    static func cleanUp() {
        for t in pendingTimers { t.invalidate() }
        pendingTimers = []
        menuChoice = nil
        SnipController.shared.session?.cancel()
        RecordingController.shared.stopFromShortcut()
        waitUntil(5) { !RecordingController.shared.isActive }
        RecordingController.shared.recorderFactory = nil
        ToastController.shared.dismiss(animated: false)
        HotKeyCenter.shared.resume()
        for w in NSApp.windows where w.isVisible && !w.className.contains("NSStatusBar") {
            if let sheet = w.attachedSheet { w.endSheet(sheet, returnCode: .cancel) }
            w.close()
        }
        spin(0.15)
        ToastController.shared.dismiss(animated: false)
    }

    /// After each group of tests: the scratch files and the private settings go.
    static func removeScratch() {
        cleanUp()
        forget(suiteName)
        forget(shortcutsDomain)
        try? FileManager.default.removeItem(at: scratch)
    }

    /// After the last test: the test runner's own preferences and caches are also put back as they were.
    static func removeEverything() {
        removeScratch()
        if let before = runnerPrefsBefore {
            UserDefaults.standard.setPersistentDomain(before, forName: runnerID)
            CFPreferencesAppSynchronize(runnerID as CFString)
        } else {
            forget(runnerID)
        }
        if !runnerHadCaches { try? FileManager.default.removeItem(at: runnerCaches) }
        pasteboard.releaseGlobally()
    }

    /// Empties a preferences domain and deletes its file.
    private static func forget(_ domain: String) {
        UserDefaults.standard.removePersistentDomain(forName: domain)
        CFPreferencesAppSynchronize(domain as CFString)
        try? FileManager.default.removeItem(at: prefsFile(domain))
    }

    /// A domain is either a name (a file in ~/Library/Preferences) or a full path to its file.
    private static func prefsFile(_ domain: String) -> URL {
        domain.hasPrefix("/") ? URL(fileURLWithPath: domain + ".plist")
            : FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Preferences/\(domain).plist")
    }

    private static var runnerCaches: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(runnerID, isDirectory: true)
    }
}

enum TestError: Error { case timedOut, noScreenAccess, broken }

// MARK: - Waiting

/// Lets the app run (events, timers, async work) for a while.
@MainActor
func spin(_ seconds: TimeInterval) {
    let end = Date().addingTimeInterval(seconds)
    repeat {
        if let e = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.01), inMode: .default, dequeue: true) {
            NSApp.sendEvent(e)
        }
    } while Date() < end
}

/// Lets the app run until `condition` holds (or the time is up), and returns the final answer.
@MainActor
@discardableResult
func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if condition() { return true }
        spin(0.02)
    }
    return condition()
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    var value: T? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// Runs async work to completion while the app keeps running.
@MainActor
func runAsync<T>(_ timeout: TimeInterval = 10, _ work: @escaping @MainActor () async throws -> T) throws -> T {
    let box = Box<Result<T, Error>>()
    Task { @MainActor in
        do { box.value = .success(try await work()) } catch { box.value = .failure(error) }
    }
    waitUntil(timeout) { box.value != nil }
    guard let result = box.value else { throw TestError.timedOut }
    return try result.get()
}

/// Answers the next modal alert (`NSAlert.runModal`) with `response`.
@MainActor
func answerNextModal(_ response: NSApplication.ModalResponse) {
    let t = Timer(timeInterval: 0.3, repeats: false) { _ in
        MainActor.assumeIsolated {
            NSApp.stopModal(withCode: response)
            // A modal loop stopped from a timer only notices at its next event.
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
        }
    }
    RunLoop.main.add(t, forMode: .modalPanel)
    TestEnv.pendingTimers.append(t)
}

/// Waits for a sheet on `window` and ends it with `response`.
@MainActor
func endSheet(on window: NSWindow, _ response: NSApplication.ModalResponse) -> NSWindow? {
    guard waitUntil(5, { window.attachedSheet != nil }), let sheet = window.attachedSheet else { return nil }
    window.endSheet(sheet, returnCode: response)
    spin(0.1)
    return sheet
}

/// Answers the Save sheet that's waiting: where to save, or nil for Cancel.
@MainActor
func answerSave(_ url: URL?) {
    let reply = TestEnv.saveReply
    TestEnv.saveReply = nil
    reply?(url)
}

// MARK: - Finding things on screen

/// A path with symlinks resolved (/var and /private/var are the same folder).
func realPath(_ url: URL?) -> String? { url?.resolvingSymlinksInPath().path }

@MainActor
func views<T: NSView>(_ type: T.Type, in root: NSView?) -> [T] {
    guard let root else { return [] }
    var out: [T] = []
    if let v = root as? T { out.append(v) }
    for s in root.subviews { out += views(type, in: s) }
    return out
}

@MainActor
func visibleWindow<C>(_ controller: C.Type) -> NSWindow? {
    NSApp.windows.first { $0.isVisible && $0.windowController is C }
}

@MainActor
func waitForWindow<C>(_ controller: C.Type) -> NSWindow? {
    waitUntil { visibleWindow(controller) != nil }
    return visibleWindow(controller)
}

@MainActor
func window(titled title: String) -> NSWindow? {
    NSApp.windows.first { $0.isVisible && $0.title == title }
}

@MainActor
func overlayPanels() -> [OverlayPanel] {
    NSApp.windows.compactMap { $0 as? OverlayPanel }.filter(\.isVisible)
}

@MainActor
var toastPanel: ToastPanel? { NSApp.windows.compactMap { $0 as? ToastPanel }.first { $0.isVisible } }

@MainActor
var toastView: ToastView? { toastPanel?.contentView as? ToastView }

@MainActor
func toastTexts() -> [String] { labels(in: toastPanel?.contentView) }

@MainActor
func recordingBar() -> RecordingBarPanel? {
    NSApp.windows.compactMap { $0 as? RecordingBarPanel }.first { $0.isVisible }
}

@MainActor
func regionFrame() -> RegionFrameWindow? {
    NSApp.windows.compactMap { $0 as? RegionFrameWindow }.first { $0.isVisible }
}

@MainActor
func popoverWindow() -> NSWindow? {
    NSApp.windows.first { $0.isVisible && $0.className.contains("Popover") }
}

@MainActor
func labels(in view: NSView?) -> [String] { views(NSTextField.self, in: view).map(\.stringValue) }

/// A button by its title or tooltip.
@MainActor
func button(_ name: String, in view: NSView?) -> NSButton? {
    views(NSButton.self, in: view).first {
        $0.title.trimmingCharacters(in: .whitespaces) == name || $0.toolTip == name || $0.toolTip?.hasPrefix(name + " (") == true
    }
}

/// Text currently shown by the overlay's layers (size label, busy label, loupe).
@MainActor
func overlayTexts(_ panel: NSWindow) -> [String] {
    var out: [String] = []
    func walk(_ l: CALayer, hidden: Bool) {
        let h = hidden || l.isHidden
        if !h, let t = l as? CATextLayer, let s = t.string as? String { out.append(s) }
        for sub in l.sublayers ?? [] { walk(sub, hidden: h) }
    }
    for v in views(OverlayView.self, in: panel.contentView) {
        for sub in v.subviews { if let l = sub.layer { walk(l, hidden: false) } }
    }
    return out
}

// MARK: - Input

/// AppKit global point measured from the top-left corner of the main display.
@MainActor
func screenPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    let f = NSScreen.screens[0].frame
    return CGPoint(x: f.minX + x, y: f.maxY - y)
}

@MainActor
func mouse(_ type: NSEvent.EventType, _ global: CGPoint, in window: NSWindow, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: global), modifierFlags: flags,
                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                       context: nil, eventNumber: 0, clickCount: type == .mouseMoved ? 0 : 1,
                       pressure: type == .leftMouseUp ? 0 : 1)!
}

@MainActor
func key(_ code: Int, _ chars: String = "", _ flags: NSEvent.ModifierFlags = [],
         type: NSEvent.EventType = .keyDown, window: NSWindow? = nil) -> NSEvent {
    NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0,
                     context: nil, characters: chars, charactersIgnoringModifiers: chars,
                     isARepeat: false, keyCode: UInt16(code))!
}

@MainActor
func enterExit(_ type: NSEvent.EventType) -> NSEvent {
    NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                           context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
}

/// Presses the left button at `a`, moves to `b` in steps and lets go.
@MainActor
func drag(_ window: NSWindow, from a: CGPoint, to b: CGPoint, steps: Int = 8, _ flags: NSEvent.ModifierFlags = []) {
    window.sendEvent(mouse(.leftMouseDown, a, in: window, flags))
    for i in 1...steps {
        let t = CGFloat(i) / CGFloat(steps)
        window.sendEvent(mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), in: window, flags))
    }
    window.sendEvent(mouse(.leftMouseUp, b, in: window, flags))
}

@MainActor
func click(_ window: NSWindow, at p: CGPoint) {
    window.sendEvent(mouse(.leftMouseDown, p, in: window))
    window.sendEvent(mouse(.leftMouseUp, p, in: window))
}

/// Presses SnipToolsMac's global shortcut (the Carbon hot-key event macOS sends).
@MainActor
func pressHotKey() {
    var event: EventRef?
    CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone), &event)
    guard let event else { return }
    var id = EventHotKeyID(signature: 0x534E_4950, id: 1)
    SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      MemoryLayout<EventHotKeyID>.size, &id)
    SendEventToEventTarget(event, GetApplicationEventTarget())
    ReleaseEvent(event)
    spin(0.1)
}

/// Clicks the pop-up (inside it, away from its buttons).
@MainActor
func clickToast() {
    guard let p = toastPanel, let v = toastView else { return }
    let inside = p.convertPoint(toScreen: NSPoint(x: v.bounds.maxX - 6, y: v.bounds.minY + 6))
    v.mouseDown(with: mouse(.leftMouseDown, inside, in: p))
    v.mouseUp(with: mouse(.leftMouseUp, inside, in: p))
}

/// A stand-in for the drag session AppKit passes to drag sources (they don't look at it).
func fakeDraggingSession() -> NSDraggingSession {
    Unmanaged<NSDraggingSession>.fromOpaque(Unmanaged.passRetained(NSObject()).toOpaque()).takeRetainedValue()
}

// MARK: - App setup

/// Runs the app's launch once per test run (menu bar icon, menus, shortcut, login item).
@MainActor
@discardableResult
func launchAppOnce() -> AppDelegate {
    if let d = TestEnv.appDelegate { return d }
    let d = AppDelegate()
    TestEnv.appDelegate = d
    NSApp.delegate = d
    d.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
    d.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    return d
}

// MARK: - Snipping

/// Opens the overlay (synthetic screens) and waits for it.
@MainActor
@discardableResult
func openOverlay(_ kind: CaptureKind = .image, _ tool: CaptureTool = .rectangle) -> CaptureSession? {
    SnipController.shared.start(kind: kind, tool: tool)
    waitUntil { !overlayPanels().isEmpty && SnipController.shared.session != nil }
    for p in overlayPanels() {
        if let v = views(OverlayView.self, in: p.contentView).first { p.makeFirstResponder(v) }
    }
    return SnipController.shared.session
}

/// The overlay panel on the main display.
@MainActor
func mainPanel() -> OverlayPanel? {
    let p = screenPoint(10, 10)
    return overlayPanels().first { NSMouseInRect(p, $0.frame, false) } ?? overlayPanels().first
}

@MainActor
func toolbar() -> CaptureToolbar? {
    overlayPanels().lazy.compactMap { views(CaptureToolbar.self, in: $0.contentView).first }.first
}

@MainActor
func clipboardImageSize() -> CGSize? {
    guard let d = TestEnv.pasteboard.data(forType: .png), let rep = NSBitmapImageRep(data: d) else { return nil }
    return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
}

@MainActor
func clipboardURL() -> URL? {
    (TestEnv.pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first
}

/// The pixel size SnipToolsMac cuts for a rectangle on the main display (top-left based points).
@MainActor
func expectedPixels(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGSize {
    let s = NSScreen.screens[0].pixelScale
    return CGSize(width: (x1 * s).rounded() - (x0 * s).rounded(), height: (y1 * s).rounded() - (y0 * s).rounded())
}

// MARK: - Images

func image(width: Int, height: Int, color: CGColor = CGColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 1)) -> CGImage {
    let ctx = ImageOps.context(width: width, height: height)!
    ctx.setFillColor(color)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

/// Black text on white, one line per entry (two columns when `columns` is set).
func textImage(_ lines: [String], width: Int = 1400, height: Int = 600, columns: Bool = false) -> CGImage {
    let ctx = ImageOps.context(width: width, height: height)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 40, weight: .medium),
                                                .foregroundColor: NSColor.black]
    for (i, line) in lines.enumerated() {
        let x: CGFloat = columns && i % 2 == 1 ? CGFloat(width) / 2 + 40 : 60
        let row = columns ? i / 2 : i
        (line as NSString).draw(at: NSPoint(x: x, y: CGFloat(height) - 100 - CGFloat(row) * 90), withAttributes: attrs)
    }
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

/// Writes a PNG with the given DPI (144 = a Retina screenshot).
func writePNG(_ img: CGImage, to url: URL, dpi: Double = 72) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
    CGImageDestinationFinalize(dest)
}

// MARK: - Recording

/// Stands in for ScreenRecorder, which needs a screen-recording permission the tests don't have.
final class FakeRecorder: Recorder, @unchecked Sendable {
    var onUnexpectedStop: ((Error?) -> Void)?
    var calls: [String] = []
    var stopError: Error?
    /// While true, stop() keeps "saving", so a test can look at the bar in the meantime.
    var holdStop = false
    let url: URL

    init(url: URL) { self.url = url }

    func start() async throws { calls.append("start") }
    func pause() { calls.append("pause") }
    func resume() { calls.append("resume") }
    func stop() async throws -> URL {
        calls.append("stop")
        while holdStop { try? await Task.sleep(nanoseconds: 10_000_000) }
        if let stopError { throw stopError }
        return url
    }
    func discard() async { calls.append("discard") }
}

/// Makes RecordingController record into a fake that "saves" a short test movie.
@MainActor
func useFakeRecorder(audioTracks: Int = 1) throws -> FakeRecorder {
    let url = TestEnv.scratch.appendingPathComponent("Screen Recording \(UUID().uuidString.prefix(6)).mp4")
    try makeMovie(at: url, audioTracks: audioTracks)
    let fake = FakeRecorder(url: url)
    RecordingController.shared.recorderFactory = { _ in fake }
    return fake
}

/// Shows the recording bar for a region of the main display.
@MainActor
func armRecording(_ rect: CGRect? = nil, windowID: CGWindowID? = nil) {
    let screen = NSScreen.screens[0]
    let f = screen.frame
    let r = rect ?? CGRect(x: f.midX - 300, y: f.midY - 200, width: 600, height: 400)
    RecordingController.shared.prepare(target: .init(rect: r, screen: screen, windowID: windowID))
}

@MainActor
func barButton(_ name: String) -> NSButton? { button(name, in: recordingBar()?.contentView) }

/// Clicks Record and waits until the recording has really started (the bar shows Stop).
@MainActor
func startRecording(_ fake: FakeRecorder) -> Bool {
    barButton("Record")?.performClick(nil)
    return waitUntil { fake.calls == ["start"] && barButton("Stop") != nil }
}

func hostNow() -> CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

/// A short test movie: video frames plus silent audio tracks.
func makeMovie(at url: URL, seconds: Double = 1, fps: Int = 10, width: Int = 160, height: Int = 120,
               audioTracks: Int = 1) throws {
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
    writer.add(video)
    var audios: [AVAssetWriterInput] = []
    for _ in 0..<audioTracks {
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
        ])
        writer.add(a)
        audios.append(a)
    }
    guard writer.startWriting() else { throw writer.error ?? TestError.broken }
    writer.startSession(atSourceTime: .zero)
    func wait(_ input: AVAssetWriterInput) {
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
    }
    let frames = max(1, Int(seconds * Double(fps)))
    let chunk = 1024
    let chunks = Int(seconds * 48_000) / chunk
    var nextChunk = 0
    for i in 0..<frames {
        wait(video)
        adaptor.append(pixelBuffer(width: width, height: height, shade: Double(i) / Double(frames)),
                       withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
        let until = Double(i + 1) / Double(fps)
        while nextChunk < chunks && Double(nextChunk * chunk) / 48_000 < until {
            for a in audios {
                wait(a)
                a.append(silence(frames: chunk, at: CMTime(value: CMTimeValue(nextChunk * chunk), timescale: 48_000)))
            }
            nextChunk += 1
        }
    }
    video.markAsFinished()
    for a in audios { a.markAsFinished() }
    writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    if writer.status != .completed { throw writer.error ?? TestError.broken }
}

func pixelBuffer(width: Int, height: Int, shade: Double) -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &pb)
    let buffer = pb!
    CVPixelBufferLockBaseAddress(buffer, [])
    memset(CVPixelBufferGetBaseAddress(buffer)!, Int32(40 + shade * 200), CVPixelBufferGetBytesPerRow(buffer) * height)
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return buffer
}

/// A screen frame the way ScreenCaptureKit delivers it (marked "complete").
func screenFrame(width: Int = 320, height: Int = 240, at time: CMTime) -> CMSampleBuffer {
    let buffer = pixelBuffer(width: width, height: height, shade: 0.5)
    var format: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
    var sb: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format!,
                                             sampleTiming: &timing, sampleBufferOut: &sb)
    let attachments = CMSampleBufferGetSampleAttachmentsArray(sb!, createIfNecessary: true)! as NSArray
    (attachments[0] as! NSMutableDictionary)[SCStreamFrameInfo.status.rawValue] = SCFrameStatus.complete.rawValue
    return sb!
}

/// Silent 48 kHz 16-bit audio.
func silence(frames: Int, at time: CMTime, channels: Int = 2) -> CMSampleBuffer {
    let bytesPerFrame = UInt32(2 * channels)
    var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                           mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                           mBytesPerPacket: bytesPerFrame, mFramesPerPacket: 1, mBytesPerFrame: bytesPerFrame,
                                           mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                   magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    let bytes = frames * Int(bytesPerFrame)
    var block: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                       customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0,
                                       blockBufferOut: &block)
    CMBlockBufferFillDataBytes(with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes)
    var sb: CMSampleBuffer?
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!,
                                                         sampleCount: frames, presentationTimeStamp: time,
                                                         packetDescriptions: nil, sampleBufferOut: &sb)
    return sb!
}

/// How long a movie is and how many video and audio tracks it has.
func movieInfo(_ url: URL) -> (seconds: Double, videoTracks: Int, audioTracks: Int) {
    let box = Box<(Double, Int, Int)>()
    let sem = DispatchSemaphore(value: 0)
    Task.detached {
        let asset = AVURLAsset(url: url)
        let d = (try? await asset.load(.duration).seconds) ?? 0
        let v = (try? await asset.loadTracks(withMediaType: .video).count) ?? 0
        let a = (try? await asset.loadTracks(withMediaType: .audio).count) ?? 0
        box.value = (d, v, a)
        sem.signal()
    }
    sem.wait()
    let info = box.value ?? (0, 0, 0)
    return (info.0, info.1, info.2)
}

// MARK: - Editor

@MainActor
func openEditor(width: Int = 800, height: Int = 500, scale: CGFloat = 2, showText: Bool = false) throws -> EditorWindowController {
    EditorController.shared.open(image: DebugCommands.sampleImage(width: width, height: height)!, scale: scale, showText: showText)
    let w = try XCTUnwrap(waitForWindow(EditorWindowController.self))
    spin(0.1)
    return try XCTUnwrap(w.windowController as? EditorWindowController)
}

@MainActor
func canvas(of c: EditorWindowController) -> CanvasView { views(CanvasView.self, in: c.window?.contentView)[0] }

@MainActor
func commandBar(of c: EditorWindowController) -> EditorCommandBar { views(EditorCommandBar.self, in: c.window?.contentView)[0] }

@MainActor
func toolButton(_ tool: EditorTool, of c: EditorWindowController) -> ToolButton? {
    views(ToolButton.self, in: commandBar(of: c)).first { $0.identifier?.rawValue == tool.rawValue }
}

/// Screen point for a document point on the canvas.
@MainActor
func screenPoint(on canvas: CanvasView, _ doc: CGPoint) -> CGPoint {
    let local = CGPoint(x: doc.x - canvas.origin.x, y: doc.y - canvas.origin.y)
    return canvas.window!.convertPoint(toScreen: canvas.convert(local, to: nil))
}

@MainActor
func canvasEvent(_ type: NSEvent.EventType, _ canvas: CanvasView, _ doc: CGPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
    mouse(type, screenPoint(on: canvas, doc), in: canvas.window!, flags)
}

/// Drags through `points` on the canvas, the way a mouse would.
@MainActor
func draw(on canvas: CanvasView, _ points: [CGPoint], _ flags: NSEvent.ModifierFlags = [], release: Bool = true) {
    let w = canvas.window!
    w.sendEvent(canvasEvent(.leftMouseDown, canvas, points[0], flags))
    for p in points.dropFirst() { w.sendEvent(canvasEvent(.leftMouseDragged, canvas, p, flags)) }
    if release { w.sendEvent(canvasEvent(.leftMouseUp, canvas, points[points.count - 1], flags)) }
}

func line(from a: CGPoint, to b: CGPoint, steps: Int = 10) -> [CGPoint] {
    (0...steps).map { i in
        let t = CGFloat(i) / CGFloat(steps)
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }
}

/// Reads the text written to the test log (the log is written in the background).
@MainActor
func logText() -> String { (try? String(contentsOf: Log.fileURL, encoding: .utf8)) ?? "" }

@MainActor
@discardableResult
func waitForLog(_ text: String, count: Int = 1, timeout: TimeInterval = 8) -> Bool {
    waitUntil(timeout) { logText().components(separatedBy: text).count - 1 >= count }
}
