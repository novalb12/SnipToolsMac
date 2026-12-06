import AVFoundation
import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

/// Screen recording flow (Windows' video snip): armed → 3-2-1 → recording ⇄ paused → saved.
@MainActor
final class RecordingController {
    static let shared = RecordingController()
    private init() {}

    private enum State { case idle, armed, countdown, recording, paused, finishing }
    private var state: State = .idle

    private var target: CaptureSession.VideoTarget?
    private var frame: RegionFrameWindow?
    private var bar: RecordingBarPanel?
    private var recorder: (any Recorder)?
    /// Tests set this to record without ScreenCaptureKit.
    var recorderFactory: ((CaptureSession.VideoTarget) async throws -> any Recorder)?
    private var countdownTimer: Timer?
    private var clockTimer: Timer?
    private var startedAt = Date()
    private var pausedTotal: TimeInterval = 0
    private var pausedAt: Date?
    private var micOn = false
    private var systemAudioOn = true
    private var keyMonitor: Any?
    /// The app the user was working in; it gets focus back once recording starts.
    private var workApp: NSRunningApplication?

    var isActive: Bool { state != .idle }

    var chromeWindowNumbers: Set<CGWindowID> {
        var ids = Set<CGWindowID>()
        if let f = frame { ids.insert(CGWindowID(f.windowNumber)) }
        if let b = bar { ids.insert(CGWindowID(b.windowNumber)) }
        return ids
    }

    // MARK: Armed

    func prepare(target: CaptureSession.VideoTarget) {
        guard state == .idle else { return }
        self.target = target
        let front = NSWorkspace.shared.frontmostApplication
        workApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        micOn = Prefs.shared.recordMic
        systemAudioOn = Prefs.shared.recordSystemAudio
        state = .armed

        if target.windowID == nil {
            let f = RegionFrameWindow(screen: target.screen, region: target.rect)
            f.mode = .armed
            f.orderFrontRegardless()
            frame = f
        }
        let b = RecordingBarPanel()
        b.onRecord = { [weak self] in self?.startCountdown() }
        b.onCancel = { [weak self] in self?.cancelArmed() }
        b.onToggleMic = { [weak self] on in self?.setMic(on) }
        b.onToggleSystemAudio = { [weak self] on in
            self?.systemAudioOn = on
            Prefs.shared.recordSystemAudio = on
        }
        b.onPause = { [weak self] in self?.togglePause() }
        b.onStop = { [weak self] in self?.stop() }
        b.onDiscard = { [weak self] in self?.discard() }
        b.showArmed(mic: micOn, systemAudio: systemAudioOn)
        position(bar: b)
        b.orderFrontRegardless()
        b.makeKey()
        bar = b

        // Esc cancels, Return starts (while armed).
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.state == .armed || self.state == .countdown else { return e }
            let key = Int(e.keyCode)
            if key == kVK_Escape { self.cancelArmed(); return nil }
            if (key == kVK_Return || key == kVK_ANSI_KeypadEnter) && self.state == .armed { self.startCountdown(); return nil }
            return e
        }
        NSApp.activate()
    }

    private func position(bar b: RecordingBarPanel) {
        guard let t = target else { return }
        let size = b.frame.size
        let visible = t.screen.visibleFrame
        var origin = CGPoint(x: t.rect.midX - size.width / 2, y: t.rect.maxY + 12)
        if origin.y + size.height > visible.maxY - 4 {
            // No room above: inside the top of the region (full screen) or below it.
            origin.y = t.rect.minY - size.height - 12
            if origin.y < visible.minY + 4 { origin.y = min(t.rect.maxY, visible.maxY) - size.height - 16 }
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        b.setFrameOrigin(origin)
    }

    private func setMic(_ on: Bool) {
        guard on else {
            micOn = false
            Prefs.shared.recordMic = false
            return
        }
        Permissions.requestMicrophone { [weak self] granted in
            guard let self else { return }
            self.micOn = granted
            Prefs.shared.recordMic = granted
            self.bar?.setMic(granted)
            if !granted {
                let alert = NSAlert()
                alert.messageText = "Microphone access is off"
                alert.informativeText = "Allow SnipToolsMac in System Settings › Privacy & Security › Microphone to record your voice."
                alert.addButton(withTitle: "Open Settings")
                alert.addButton(withTitle: "Not Now")
                if alert.runModal() == .alertFirstButtonReturn { Permissions.openMicrophoneSettings() }
            }
        }
    }

    private func cancelArmed() {
        guard state == .armed || state == .countdown else { return }
        countdownTimer?.invalidate()
        teardown()
    }

    // MARK: Countdown

    private func startCountdown() {
        guard state == .armed else { return }
        state = .countdown
        bar?.showCountdown()
        guard Prefs.shared.recordCountdown else {
            beginRecording()
            return
        }
        var n = 3
        frame?.countdown = n
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                n -= 1
                if n <= 0 {
                    t.invalidate()
                    self.frame?.countdown = nil
                    self.beginRecording()
                } else {
                    self.frame?.countdown = n
                }
            }
        }
    }

    // MARK: Recording

    private func beginRecording() {
        guard let t = target else { return }
        frame?.mode = .recording
        Task { @MainActor in
            do {
                let recorder: any Recorder
                if let factory = self.recorderFactory {
                    recorder = try await factory(t)
                } else {
                    recorder = try await self.makeRecorder(for: t)
                }
                guard self.state == .countdown else { return }      // cancelled meanwhile
                recorder.onUnexpectedStop = { _ in
                    MainActor.assumeIsolated { RecordingController.shared.stop() }
                }
                self.recorder = recorder
                try await recorder.start()
                guard self.state == .countdown else {               // cancelled while starting
                    await recorder.discard()
                    return
                }
                self.state = .recording
                self.startedAt = Date()
                self.pausedTotal = 0
                self.bar?.showRecording()
                self.startClock()
                AppActivation.activate(self.workApp)
            } catch {
                Log.error("recording failed to start: \(error)")
                self.teardown()
                ToastController.shared.show(.init(title: "Couldn't start recording",
                                                  subtitle: error.localizedDescription), on: t.screen)
            }
        }
    }

    private func makeRecorder(for t: CaptureSession.VideoTarget) async throws -> ScreenRecorder {
        let content = try await ScreenGrabber.shared.content()
        let folder = Prefs.shared.recordingsFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = FileNames.unique(folder.appendingPathComponent(FileNames.recording()).appendingPathExtension("mp4"))
        let scale = t.screen.pixelScale

        if let wid = t.windowID, let w = content.windows.first(where: { $0.windowID == wid }) {
            let filter = SCContentFilter(desktopIndependentWindow: w)
            let s = CGFloat(filter.pointPixelScale)
            let size = ScreenRecorder.evenSize(CGSize(width: filter.contentRect.width * s, height: filter.contentRect.height * s))
            return ScreenRecorder(options: .init(filter: filter, sourceRect: nil, pixelSize: size,
                                                 systemAudio: systemAudioOn, microphone: micOn, outputURL: url))
        }
        guard let display = content.displays.first(where: { $0.displayID == t.screen.displayID }) else {
            throw CaptureError.displayNotFound
        }
        let excluded = content.windows.filter { chromeWindowNumbers.contains($0.windowID)
            || ToastController.shared.windowNumbers.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let sf = t.screen.frame
        // sourceRect is display-local, top-left origin, in points.
        let local = CGRect(x: t.rect.minX - sf.minX, y: sf.maxY - t.rect.maxY, width: t.rect.width, height: t.rect.height)
        let isFull = abs(t.rect.width - sf.width) < 1 && abs(t.rect.height - sf.height) < 1
        let size = ScreenRecorder.evenSize(CGSize(width: t.rect.width * scale, height: t.rect.height * scale))
        return ScreenRecorder(options: .init(filter: filter, sourceRect: isFull ? nil : local, pixelSize: size,
                                             systemAudio: systemAudioOn, microphone: micOn, outputURL: url))
    }

    private func startClock() {
        clockTimer?.invalidate()
        updateClock()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateClock() }
        }
    }

    private var elapsed: TimeInterval {
        let pausedNow = pausedAt.map { Date().timeIntervalSince($0) } ?? 0
        return max(0, Date().timeIntervalSince(startedAt) - pausedTotal - pausedNow)
    }

    private func updateClock() {
        let s = Int(elapsed)
        let text = String(format: "%d:%02d", s / 60, s % 60)
        bar?.setTime(text)
        StatusItemController.shared.setRecording(true, elapsed: text)
    }

    private func togglePause() {
        guard let r = recorder else { return }
        if state == .recording {
            r.pause()
            pausedAt = Date()
            state = .paused
            frame?.mode = .paused
        } else if state == .paused {
            r.resume()
            if let p = pausedAt { pausedTotal += Date().timeIntervalSince(p) }
            pausedAt = nil
            state = .recording
            frame?.mode = .recording
        }
        bar?.setPaused(state == .paused)
        updateClock()
    }

    func stopFromShortcut() {
        switch state {
        case .recording, .paused: stop()
        case .armed, .countdown: cancelArmed()
        default: break
        }
    }

    func stop() {
        guard state == .recording || state == .paused, let r = recorder, let t = target else { return }
        state = .finishing
        clockTimer?.invalidate()
        bar?.showFinishing()
        Task { @MainActor in
            do {
                var url = try await r.stop()
                if self.micOn && self.systemAudioOn {
                    url = await AudioMixdown.mixIfNeeded(url)
                }
                self.teardown()
                self.finished(url: url, screen: t.screen)
            } catch {
                Log.error("recording failed: \(error)")
                self.teardown()
                ToastController.shared.show(.init(title: "Recording not saved",
                                                  subtitle: error.localizedDescription), on: t.screen)
            }
        }
    }

    private func discard() {
        guard state == .recording || state == .paused, let r = recorder else { return }
        state = .finishing
        clockTimer?.invalidate()
        Task { @MainActor in
            await r.discard()
            self.teardown()
        }
    }

    /// Debug harness: record `target` for `seconds` (no countdown), optionally pausing for a
    /// second at `pauseAt`, then stop. The result is logged and the file deleted.
    func debugRecord(target: CaptureSession.VideoTarget, seconds: Double, pauseAt: Double?) {
        guard state == .idle else { return }
        debugMode = true
        prepare(target: target)
        let countdown = Prefs.shared.recordCountdown
        Prefs.shared.recordCountdown = false
        startCountdown()
        Prefs.shared.recordCountdown = countdown
        Task { @MainActor in
            if let p = pauseAt {
                try? await Task.sleep(nanoseconds: UInt64(p * 1e9))
                self.togglePause()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self.togglePause()
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds - p) * 1e9))
            } else {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            }
            self.stop()
        }
    }

    private var debugMode = false

    func abortForQuit() {
        guard let r = recorder, state == .recording || state == .paused else { return }
        // Best effort: finish the file synchronously-ish before quitting.
        let sem = DispatchSemaphore(value: 0)
        Task.detached { _ = try? await r.stop(); sem.signal() }
        _ = sem.wait(timeout: .now() + 3)
    }

    private func finished(url: URL, screen: NSScreen) {
        if debugMode {
            debugMode = false
            Task { @MainActor in
                let asset = AVURLAsset(url: url)
                let duration = (try? await asset.load(.duration).seconds) ?? -1
                let tracks = (try? await asset.load(.tracks)) ?? []
                var desc: [String] = []
                for t in tracks {
                    let size = (try? await t.load(.naturalSize)) ?? .zero
                    let fps = (try? await t.load(.nominalFrameRate)) ?? 0
                    desc.append("\(t.mediaType.rawValue) \(Int(size.width))×\(Int(size.height)) fps=\(fps)")
                }
                let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
                Log.info("debug record: \(url.lastPathComponent) duration=\(String(format: "%.2f", duration))s bytes=\(bytes) tracks=\(desc)")
                try? FileManager.default.removeItem(at: url)
            }
            return
        }
        Clipboard.shared.copy(fileURL: url)
        Task { @MainActor in
            let thumb = await VideoThumbnail.make(url: url)
            ToastController.shared.show(.init(
                title: "Screen recording saved",
                subtitle: "Click to preview · in Movies › SnipToolsMac, file copied to clipboard",
                image: thumb, imageScale: 2,
                onClick: { PlayerWindowController.open(url: url) }), on: screen)
        }
    }

    private func teardown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        clockTimer?.invalidate()
        clockTimer = nil
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        frame?.orderOut(nil)
        frame = nil
        bar?.orderOut(nil)
        bar = nil
        recorder = nil
        target = nil
        workApp = nil
        pausedAt = nil
        state = .idle
        StatusItemController.shared.setRecording(false)
    }
}

// MARK: - Thumbnail

enum VideoThumbnail {
    static func make(url: URL) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 800, height: 800)
        return try? await gen.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image
    }
}
