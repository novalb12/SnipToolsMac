import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

/// Development-only commands (`sniptoolsmac://debug/...`) that put the UI into a given state and save
/// pictures of SnipToolsMac's own windows to ~/Library/Logs/SnipToolsMac/debug, so the UI can be checked without
/// driving the mouse. Ignored unless `defaults write app.sniptoolsmac debugCommands -bool YES`; test jobs
/// switch that on only while they run.
@MainActor
enum DebugCommands {
    static var enabled: Bool { Outside.defaults.bool(forKey: "debugCommands") }

    static func handle(_ url: URL) {
        guard enabled else {
            Log.error("debug command ignored (debugCommands is off): \(url)")
            return
        }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ k: String) -> String? { q.first { $0.name == k }?.value }
        let out = Log.fileURL.deletingLastPathComponent().appendingPathComponent("debug", isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let name = URL(fileURLWithPath: value("name") ?? url.lastPathComponent).lastPathComponent
        let display = value("display") == "1"   // picture of the whole screen instead of just the window

        Task { @MainActor in
            switch url.path {
            case "/overlay":
                await overlay(kind: value("kind").flatMap(CaptureKind.init) ?? .image,
                              tool: value("tool").flatMap(CaptureTool.init) ?? .rectangle,
                              drag: value("drag").flatMap(rect), hover: value("hover").flatMap(point),
                              real: value("real") == "1", display: display, out: out, name: name)
            case "/flow":
                await flow(tool: value("tool").flatMap(CaptureTool.init) ?? .rectangle, out: out, name: name)
            case "/videoreturn":
                await videoReturn()
            case "/menu":
                await menuCheck()
            case "/editorcopy":
                await editorCopyAndClose()
            case "/mode":
                Log.info("debug mode: \(Prefs.shared.lastKind.rawValue) image=\(Prefs.shared.lastImageTool.rawValue) video=\(Prefs.shared.lastVideoTool.rawValue)")
            case "/toast":
                toast()
                try? await Task.sleep(nanoseconds: 600_000_000)
                await shoot(windows: NSApp.windows.filter { $0 is ToastPanel && $0.isVisible }, out: out, name: name, display: display)
            case "/editor":
                editor(marks: value("marks") == "1", tool: value("tool").flatMap(EditorTool.init),
                       width: value("w").flatMap(Int.init) ?? 1400, height: value("h").flatMap(Int.init) ?? 900,
                       flash: value("flash"))
                try? await Task.sleep(nanoseconds: 900_000_000)
                let editors = NSApp.windows.filter { $0.windowController is EditorWindowController && $0.isVisible }
                for w in editors { Log.info("debug editor window: \(Int(w.frame.width))×\(Int(w.frame.height)) min \(Int(w.minSize.width))") }
                await shoot(windows: editors, out: out, name: name, display: display)
            case "/settings":
                SettingsWindowController.shared.show()
                try? await Task.sleep(nanoseconds: 800_000_000)
                await shoot(windows: NSApp.windows.filter { $0.title == "SnipToolsMac Settings" && $0.isVisible }, out: out, name: name,
                            display: display)
            case "/recordbar":
                let screen = NSScreen.main ?? NSScreen.screens[0]
                let f = screen.frame
                let target = CaptureSession.VideoTarget(rect: CGRect(x: f.midX - 300, y: f.midY - 200, width: 600, height: 400),
                                                        screen: screen, windowID: nil)
                RecordingController.shared.prepare(target: target)
                try? await Task.sleep(nanoseconds: 700_000_000)
                await shoot(windows: NSApp.windows.filter { ($0 is RecordingBarPanel || $0 is RegionFrameWindow) && $0.isVisible },
                            out: out, name: name)
                RecordingController.shared.stopFromShortcut()
            case "/ocr":
                guard let img = sampleImage(width: 1400, height: 900) else { return }
                let t0 = Date()
                let lines = await TextRecognizer.lines(in: img)
                Log.info("debug ocr (\(Int(Date().timeIntervalSince(t0) * 1000)) ms): \(lines.map(\.text))")
                let boxes = QuickRedact.sensitiveBoxes(in: lines)
                Log.info("debug quick redact boxes: \(boxes.count)")
            case "/clipboard":
                guard let img = sampleImage(width: 800, height: 500) else { return }
                Clipboard.shared.copy(image: img)
                let png = Outside.pasteboard.data(forType: .png)
                let tiff = Outside.pasteboard.data(forType: .tiff)
                Log.info("debug clipboard: png=\(png?.count ?? -1) bytes tiff=\(tiff?.count ?? -1) bytes types=\(Outside.pasteboard.types?.map(\.rawValue) ?? [])")
            case "/windowcapture":
                let list = WindowList.snapshot()
                guard let w = list.first else { Log.error("debug windowcapture: no windows"); return }
                do {
                    let img = try await ScreenGrabber.shared.captureWindow(id: w.id)
                    Log.info("debug windowcapture: \(w.ownerName) frame=\(w.frame) image=\(img.width)×\(img.height) alpha=\(img.alphaInfo.rawValue)")
                } catch {
                    Log.error("debug windowcapture failed: \(error)")
                }
            case "/record":
                let seconds = Double(value("seconds") ?? "3") ?? 3
                let screen = NSScreen.main ?? NSScreen.screens[0]
                let f = screen.frame
                let target = CaptureSession.VideoTarget(rect: CGRect(x: f.midX - 320, y: f.midY - 200, width: 640, height: 400),
                                                        screen: screen, windowID: nil)
                RecordingController.shared.debugRecord(target: target, seconds: seconds,
                                                       pauseAt: value("pause").flatMap(Double.init))
            case "/close":
                for w in NSApp.windows where w.isVisible && w.styleMask.contains(.titled) { w.close() }
                ToastController.shared.dismiss(animated: false)
            default:
                Log.error("unknown debug command \(url.path)")
            }
        }
    }

    private static func rect(_ s: String) -> CGRect? {
        let v = s.split(separator: ",").compactMap { Double($0) }
        return v.count == 4 ? CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) : nil
    }

    private static func point(_ s: String) -> CGPoint? {
        let v = s.split(separator: ",").compactMap { Double($0) }
        return v.count == 2 ? CGPoint(x: v[0], y: v[1]) : nil
    }

    /// Opens the overlay, optionally fakes a drag/hover (top-left based points on the main screen),
    /// saves a picture of it and closes it. `real` freezes the real screen instead of a synthetic one.
    private static func overlay(kind: CaptureKind, tool: CaptureTool, drag: CGRect?, hover: CGPoint?,
                                real: Bool, display: Bool, out: URL, name: String) async {
        let mode = SavedMode()
        let fake = ScreenGrabber.fakeScreens
        let snips = SnipController.shared   // created first: it sets the grabber's own-window list
        let grabber = ScreenGrabber.shared
        let ownWindows = grabber.excludedWindowNumbers
        ScreenGrabber.fakeScreens = !real
        defer { ScreenGrabber.fakeScreens = fake; grabber.excludedWindowNumbers = ownWindows; mode.restore() }
        if real && display, let content = try? await grabber.content() {
            // Pictures for the README: freeze just the desktop, menu bar and Dock, not other apps' windows.
            let me = ProcessInfo.processInfo.processIdentifier
            let others = Set(content.windows.filter { $0.windowLayer == 0 && $0.owningApplication?.processID != me }.map(\.windowID))
            grabber.excludedWindowNumbers = { (ownWindows?() ?? []).union(others) }
        }
        snips.start(kind: kind, tool: tool)
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard let session = snips.session else { return }
        let screen = NSScreen.screens[0]
        func global(_ p: CGPoint) -> CGPoint { CGPoint(x: screen.frame.minX + p.x, y: screen.frame.maxY - p.y) }
        if let h = hover { session.mouseMoved(to: global(h)) }
        if let d = drag {
            session.mouseDown(at: global(CGPoint(x: d.minX, y: d.minY)), surface: 0)
            session.mouseDragged(to: global(CGPoint(x: d.maxX, y: d.maxY)))
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        await shoot(windows: NSApp.windows.filter { $0 is OverlayPanel && $0.isVisible }, out: out, name: name, display: display)
        session.cancel()
    }

    /// Runs a whole capture with simulated pointer input on the synthetic screen, then reports what
    /// landed on the clipboard, whether the pop-up appeared and whether focus went back.
    /// The user's clipboard and last-used mode are put back afterwards.
    private static func flow(tool: CaptureTool, out: URL, name: String) async {
        let clipboard = PasteboardSnapshot()
        let mode = SavedMode()
        let fake = ScreenGrabber.fakeScreens
        ScreenGrabber.fakeScreens = true
        defer {
            ScreenGrabber.fakeScreens = fake
            clipboard.restore()
            mode.restore()
        }
        let front = NSWorkspace.shared.frontmostApplication
        let pb = Outside.pasteboard
        let before = pb.changeCount
        SnipController.shared.start(kind: .image, tool: tool)
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard let session = SnipController.shared.session else { Log.error("flow \(tool.rawValue): no session"); return }
        let screen = NSScreen.screens[0]
        func g(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: screen.frame.minX + x, y: screen.frame.maxY - y) }
        switch tool {
        case .rectangle, .text:
            session.mouseMoved(to: g(80, 120))
            session.mouseDown(at: g(80, 120), surface: 0)
            for i in 1...12 { session.mouseDragged(to: g(80 + CGFloat(i) * 40, 120 + CGFloat(i) * 15)) }
            session.mouseUp(at: g(560, 300))
        case .freeform:
            let c = CGPoint(x: 450, y: 380), r: CGFloat = 160
            session.mouseDown(at: g(c.x + r, c.y), surface: 0)
            for i in 1...72 {
                let a = CGFloat(i) / 72 * 2 * .pi
                session.mouseDragged(to: g(c.x + r * cos(a), c.y + r * sin(a) * 0.7))
            }
            session.mouseUp(at: g(c.x + r, c.y))
        case .fullscreen, .color:
            session.mouseMoved(to: g(400, 300))
            session.mouseUp(at: g(400, 300))
        case .window:
            // Hover only: committing would capture a real window's contents.
            session.mouseMoved(to: g(screen.frame.width / 2, screen.frame.height / 2))
            try? await Task.sleep(nanoseconds: 300_000_000)
            await shoot(windows: NSApp.windows.filter { $0 is OverlayPanel && $0.isVisible }, out: out, name: name)
            session.cancel()
            try? await Task.sleep(nanoseconds: 400_000_000)
            Log.info("flow window: hover ok, session \(SnipController.shared.session == nil ? "closed" : "OPEN"), focus back \(NSWorkspace.shared.frontmostApplication == front)")
            return
        }
        for _ in 0..<50 where pb.changeCount == before { try? await Task.sleep(nanoseconds: 100_000_000) }
        try? await Task.sleep(nanoseconds: 700_000_000)
        var result = "types=\(pb.types?.map(\.rawValue).filter { !$0.hasPrefix("dyn.") } ?? [])"
        if let t = pb.string(forType: .string) { result += " text=\(t.debugDescription)" }
        if let d = pb.data(forType: .png), let rep = NSBitmapImageRep(data: d) {
            result += " png=\(rep.pixelsWide)×\(rep.pixelsHigh) alpha=\(rep.hasAlpha)"
        }
        let toast = NSApp.windows.first { $0 is ToastPanel && $0.isVisible }
        Log.info("flow \(tool.rawValue): copied=\(pb.changeCount != before) \(result) popup=\(toast != nil) session \(SnipController.shared.session == nil ? "closed" : "OPEN") focus back \(NSWorkspace.shared.frontmostApplication == front)")
        await shoot(windows: toast.map { [$0] } ?? [], out: out, name: name)
        ToastController.shared.dismiss(animated: false)
    }

    /// Video + Window, then Return: should open the recording bar (nothing is recorded), not take a picture.
    private static func videoReturn() async {
        let mode = SavedMode()
        defer { mode.restore() }
        SnipController.shared.start(kind: .video, tool: .window)
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard let session = SnipController.shared.session else { Log.error("video return: no session"); return }
        let f = NSScreen.screens[0].frame
        session.mouseMoved(to: CGPoint(x: f.midX, y: f.midY))
        let hovered = session.hoveredWindow != nil
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                   context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                   isARepeat: false, keyCode: UInt16(kVK_Return))!
        _ = session.keyDown(key)
        try? await Task.sleep(nanoseconds: 800_000_000)
        let popup = NSApp.windows.contains { $0 is ToastPanel && $0.isVisible }
        Log.info("video return: window hovered \(hovered), recording bar \(RecordingController.shared.isActive ? "shown" : "NOT shown"), picture pop-up \(popup)")
        RecordingController.shared.stopFromShortcut()   // armed → cancel; nothing was recorded
    }

    /// Builds the menu-bar menu, picks "Freeform" from it and reports which tool the overlay opened with.
    private static func menuCheck() async {
        let menu = NSMenu()
        StatusItemController.shared.menuNeedsUpdate(menu)
        Log.info("debug menu: \(menu.items.map(\.title).filter { !$0.isEmpty })")
        guard let i = menu.items.firstIndex(where: { $0.title == CaptureTool.freeform.title }) else { return }
        let mode = SavedMode()
        let fake = ScreenGrabber.fakeScreens
        ScreenGrabber.fakeScreens = true
        defer { ScreenGrabber.fakeScreens = fake; mode.restore() }
        menu.performActionForItem(at: i)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        Log.info("debug menu: Freeform opened \(SnipController.shared.session?.tool.rawValue ?? "nothing")")
        SnipController.shared.session?.cancel()
    }

    /// Opens the editor in front, presses Copy (copy-and-close is on by default) and checks that
    /// the window closed and focus went back to the app that was in front before SnipToolsMac.
    private static func editorCopyAndClose() async {
        let clipboard = PasteboardSnapshot()
        defer { clipboard.restore() }
        let target = AppActivation.previousApp
        guard let img = sampleImage(width: 1200, height: 800) else { return }
        EditorController.shared.open(image: img, scale: 2)
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard let c = NSApp.windows.compactMap({ $0.windowController as? EditorWindowController })
            .first(where: { $0.window?.isVisible == true }) else {
            Log.error("editor copy&close: no editor window")
            return
        }
        let activeBefore = NSApp.isActive
        c.copy(nil)
        try? await Task.sleep(nanoseconds: 800_000_000)
        var png = "none"
        if let d = Outside.pasteboard.data(forType: .png), let rep = NSBitmapImageRep(data: d) {
            png = "\(rep.pixelsWide)×\(rep.pixelsHigh)"
        }
        let front = NSWorkspace.shared.frontmostApplication
        let back = target != nil && front == target
        Log.info("editor copy&close: app was active \(activeBefore), window closed \(c.window?.isVisible == false), clipboard png \(png), focus back \(back)\(back ? "" : " (front: \(front?.localizedName ?? "?"))"), app active now \(NSApp.isActive), menu-bar only \(NSApp.activationPolicy() == .accessory)")
    }

    private static func toast() {
        guard let img = sampleImage(width: 900, height: 520) else { return }
        ToastController.shared.show(.init(title: "Snip copied to clipboard",
                                          subtitle: "Click here to mark up and share",
                                          image: img, imageScale: 2,
                                          onClick: { EditorController.shared.open(image: img, scale: 2) }),
                                    on: NSScreen.main ?? NSScreen.screens[0])
    }

    private static func editor(marks: Bool, tool: EditorTool?, width: Int, height: Int, flash: String?) {
        guard let img = sampleImage(width: width, height: height) else { return }
        EditorController.shared.open(image: img, scale: 2)
        guard let c = NSApp.windows.compactMap({ $0.windowController as? EditorWindowController }).first else { return }
        if marks {
            let doc = c.editorDoc
            var pen = Annotation(kind: .pen)
            pen.points = (0...30).map { CGPoint(x: 60 + Double($0) * 6, y: 80 + sin(Double($0) / 3) * 20) }
            pen.color = Palette.color(0); pen.width = 3
            var hl = Annotation(kind: .highlighter)
            hl.points = [CGPoint(x: 60, y: 160), CGPoint(x: 360, y: 160)]
            hl.color = Palette.color(2); hl.width = 18
            var rect = Annotation(kind: .shape(.rectangle))
            rect.points = [CGPoint(x: 420, y: 60), CGPoint(x: 620, y: 180)]
            rect.color = Palette.color(4); rect.width = 3
            var arrow = Annotation(kind: .shape(.arrow))
            arrow.points = [CGPoint(x: 120, y: 330), CGPoint(x: 380, y: 230)]
            arrow.color = Palette.color(0); arrow.width = 4
            var text = Annotation(kind: .text)
            text.text = "Hello from SnipToolsMac"
            text.color = Palette.color(0); text.fontSize = 22
            text.rect = CGRect(x: 400, y: 250, width: 300, height: 30)
            var red = Annotation(kind: .redaction)
            red.rect = CGRect(x: 60, y: 380, width: 160, height: 22)
            doc.add([pen, hl, rect, arrow, text, red], actionName: "Debug")
        }
        if let tool { c.select(tool: tool) }
        if let flash { c.flash(flash) }
    }

    /// A synthetic "screenshot": gradient, a fake window and some text lines.
    static func sampleImage(width: Int, height: Int) -> CGImage? {
        guard let ctx = ImageOps.context(width: width, height: height) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        let colors = [CGColor(srgbRed: 0.20, green: 0.45, blue: 0.95, alpha: 1),
                      CGColor(srgbRed: 0.55, green: 0.30, blue: 0.90, alpha: 1)] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: w, y: h), options: [])
        }
        let card = CGRect(x: w * 0.1, y: h * 0.12, width: w * 0.8, height: h * 0.76)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: 24, cornerHeight: 24, transform: nil))
        ctx.fillPath()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 34, weight: .medium),
                                                    .foregroundColor: NSColor.black]
        let lines = ["Invoice #2026-1205", "Contact: noreply@example.com", "Phone: +62 812 3456 7890", "Total: Rp 1.250.000"]
        for (i, line) in lines.enumerated() {
            (line as NSString).draw(at: NSPoint(x: card.minX + 50, y: card.maxY - 90 - CGFloat(i) * 70), withAttributes: attrs)
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    /// Saves each window (by itself) as PNG via ScreenCaptureKit, or with `display` the whole main
    /// screen: wallpaper, menu bar and Dock, with other apps' windows left out.
    static func shoot(windows: [NSWindow], out: URL, name: String, display: Bool = false) async {
        do {
            let content = try await ScreenGrabber.shared.content()
            if display {
                guard let screen = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { return }
                let others = content.windows.filter {
                    $0.windowLayer == 0 && $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier
                }
                let filter = SCContentFilter(display: screen, excludingWindows: others)
                let config = SCStreamConfiguration()
                let s = CGFloat(filter.pointPixelScale)
                config.width = Int(filter.contentRect.width * s)
                config.height = Int(filter.contentRect.height * s)
                config.showsCursor = false
                let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                try ImageOps.pngData(img)?.write(to: out.appendingPathComponent("\(name).png"))
                Log.info("debug screen shot saved \(name).png \(img.width)×\(img.height)")
                return
            }
            for (i, w) in windows.enumerated() {
                guard let sc = content.windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else {
                    Log.error("debug shot: window \(w.windowNumber) not found")
                    continue
                }
                let filter = SCContentFilter(desktopIndependentWindow: sc)
                let config = SCStreamConfiguration()
                let s = CGFloat(filter.pointPixelScale)
                config.width = Int(filter.contentRect.width * s)
                config.height = Int(filter.contentRect.height * s)
                config.showsCursor = false
                config.captureResolution = .best
                config.ignoreShadowsSingleWindow = true
                let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let file = out.appendingPathComponent(windows.count > 1 ? "\(name)-\(i).png" : "\(name).png")
                try ImageOps.pngData(img)?.write(to: file)
                Log.info("debug shot saved \(file.lastPathComponent) \(img.width)×\(img.height)")
            }
        } catch {
            Log.error("debug shot failed: \(error)")
        }
    }
}

/// The general pasteboard's contents, so debug runs can put the user's clipboard back.
@MainActor
struct PasteboardSnapshot {
    private let items: [[(NSPasteboard.PasteboardType, Data)]]

    init() {
        items = (Outside.pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
    }

    func restore() {
        let pb = Outside.pasteboard
        pb.clearContents()
        let restored: [NSPasteboardItem] = items.map { pairs in
            let item = NSPasteboardItem()
            for (t, d) in pairs { item.setData(d, forType: t) }
            return item
        }
        if !restored.isEmpty { pb.writeObjects(restored) }
    }
}

/// The last-used capture mode, so debug runs don't change what the shortcut opens next.
@MainActor
struct SavedMode {
    private let kind: CaptureKind
    private let imageTool: CaptureTool
    private let videoTool: CaptureTool

    init() {
        kind = Prefs.shared.lastKind
        imageTool = Prefs.shared.lastImageTool
        videoTool = Prefs.shared.lastVideoTool
    }

    func restore() {
        Prefs.shared.lastKind = kind
        Prefs.shared.lastImageTool = imageTool
        Prefs.shared.lastVideoTool = videoTool
    }
}
