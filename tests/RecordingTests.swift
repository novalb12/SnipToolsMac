import AppKit
import AVFoundation
import Carbon.HIToolbox
import ScreenCaptureKit
import XCTest
@testable import SnipToolsMac

/// Screen recording from the user's side: select → record bar → 3-2-1 → recording → saved.
/// The recorder itself is a stand-in here (it would need the screen-recording permission);
/// RecorderEngineTests feed the real one synthetic frames.
final class RecordingFlowTests: SnipToolsMacTestCase {
    @MainActor func testSelectingAnAreaInVideoModeShowsTheRecordBarAndTheRegionFrame() throws {
        let session = try XCTUnwrap(openOverlay(.video, .rectangle))
        let panel = try XCTUnwrap(mainPanel())
        drag(panel, from: screenPoint(200, 200), to: screenPoint(600, 450))
        XCTAssertTrue(session.isFinished)
        XCTAssertTrue(RecordingController.shared.isActive)
        let bar = try XCTUnwrap(recordingBar())
        XCTAssertNotNil(button("Record", in: bar.contentView))
        XCTAssertTrue(bar.canBecomeKey)
        let frame = try XCTUnwrap(regionFrame())
        XCTAssertFalse(frame.canBecomeKey, "the frame never takes clicks or focus")
        frame.display()
        XCTAssertEqual(RecordingController.shared.chromeWindowNumbers,
                       [CGWindowID(frame.windowNumber), CGWindowID(bar.windowNumber)])
        XCTAssertNil(clipboardImageSize(), "nothing is recorded yet")
    }

    @MainActor func testEscapeCancelsBeforeRecording() throws {
        let fake = try useFakeRecorder()
        armRecording()
        NSApp.postEvent(key(kVK_Escape, "\u{1b}"), atStart: false)
        XCTAssertTrue(waitUntil { !RecordingController.shared.isActive })
        XCTAssertNil(recordingBar())
        XCTAssertNil(regionFrame())
        XCTAssertTrue(fake.calls.isEmpty)
    }

    @MainActor func testTheCancelButtonAndTheShortcutAlsoCancel() throws {
        armRecording()
        try XCTUnwrap(barButton("Cancel")).performClick(nil)
        XCTAssertFalse(RecordingController.shared.isActive)
        armRecording()
        SnipController.shared.shortcutPressed()
        XCTAssertFalse(RecordingController.shared.isActive)
    }

    @MainActor func testReturnStartsRecordingAndStopSavesIt() throws {
        let fake = try useFakeRecorder()
        armRecording()
        NSApp.postEvent(key(kVK_Return, "\r"), atStart: false)
        XCTAssertTrue(waitUntil { fake.calls == ["start"] })
        XCTAssertTrue(waitUntil { labels(in: recordingBar()?.contentView).contains("0:00") })
        regionFrame()?.display()

        fake.holdStop = true
        try XCTUnwrap(barButton("Stop")).performClick(nil)
        XCTAssertTrue(waitUntil { labels(in: recordingBar()?.contentView).contains("Saving…") })
        fake.holdStop = false
        XCTAssertTrue(waitUntil { !RecordingController.shared.isActive })
        XCTAssertEqual(fake.calls, ["start", "stop"])
        XCTAssertEqual(clipboardURL(), fake.url, "the file is on the clipboard")
        XCTAssertTrue(waitUntil { toastPanel != nil })
        XCTAssertTrue(toastTexts().contains("Screen recording saved"))

        clickToast()
        let player = try XCTUnwrap(waitForWindow(PlayerWindowController.self))
        XCTAssertEqual(player.title, fake.url.deletingPathExtension().lastPathComponent)
    }

    @MainActor func testPauseResumeAndDiscard() throws {
        let fake = try useFakeRecorder()
        armRecording()
        XCTAssertTrue(startRecording(fake))
        let pause = try XCTUnwrap(barButton("Pause"))
        pause.performClick(nil)
        XCTAssertEqual(fake.calls.last, "pause")
        XCTAssertEqual(pause.toolTip, "Resume")
        regionFrame()?.display()
        pause.performClick(nil)
        XCTAssertEqual(fake.calls.last, "resume")
        XCTAssertEqual(pause.toolTip, "Pause")

        try XCTUnwrap(barButton("Discard recording")).performClick(nil)
        XCTAssertTrue(waitUntil { !RecordingController.shared.isActive })
        XCTAssertEqual(fake.calls.last, "discard")
        XCTAssertNil(toastPanel, "a discarded recording isn't announced")
    }

    @MainActor func testTheCountdownCountsThreeTwoOneBeforeRecording() throws {
        Prefs.shared.recordCountdown = true
        let fake = try useFakeRecorder()
        armRecording()
        try XCTUnwrap(barButton("Record")).performClick(nil)
        XCTAssertTrue(labels(in: recordingBar()?.contentView).contains("Starting…"))
        regionFrame()?.display()
        spin(1.2)
        XCTAssertTrue(fake.calls.isEmpty)
        XCTAssertTrue(waitUntil(4) { fake.calls == ["start"] })
    }

    @MainActor func testEscapeDuringTheCountdownCancels() throws {
        Prefs.shared.recordCountdown = true
        let fake = try useFakeRecorder()
        armRecording()
        try XCTUnwrap(barButton("Record")).performClick(nil)
        spin(0.3)
        NSApp.postEvent(key(kVK_Escape, "\u{1b}"), atStart: false)
        XCTAssertTrue(waitUntil { !RecordingController.shared.isActive })
        spin(3)
        XCTAssertTrue(fake.calls.isEmpty)
    }

    @MainActor func testTheShortcutStopsARecordingAndTheMenuBarShowsTheTime() throws {
        launchAppOnce()
        let fake = try useFakeRecorder()
        armRecording()
        XCTAssertTrue(startRecording(fake))
        XCTAssertTrue(waitUntil { StatusItemController.shared.item?.button?.title == " 0:00" })
        SnipController.shared.shortcutPressed()
        XCTAssertTrue(waitUntil { !RecordingController.shared.isActive })
        XCTAssertEqual(fake.calls, ["start", "stop"])
        XCTAssertEqual(StatusItemController.shared.item?.button?.title, "")
    }

    @MainActor func testTurningTheMicrophoneOnAsksForAccessOnce() throws {
        TestEnv.micStatus = .notDetermined
        armRecording()
        let mic = try XCTUnwrap(barButton("Microphone"))
        mic.performClick(nil)
        XCTAssertTrue(waitUntil { Prefs.shared.recordMic })
        XCTAssertEqual(Calls.micRequests, 1)
        mic.performClick(nil)
        XCTAssertFalse(Prefs.shared.recordMic)
    }

    @MainActor func testWhenMicrophoneAccessIsOffSnipToolsMacOffersToOpenSettings() throws {
        TestEnv.micStatus = .denied
        armRecording()
        answerNextModal(.alertFirstButtonReturn)
        try XCTUnwrap(barButton("Microphone")).performClick(nil)
        XCTAssertTrue(waitUntil { Calls.opened.contains { $0.absoluteString.contains("Privacy_Microphone") } })
        XCTAssertFalse(Prefs.shared.recordMic)
    }

    @MainActor func testSystemAudioCanBeSwitchedOff() throws {
        armRecording()
        let audio = try XCTUnwrap(barButton("System audio"))
        audio.performClick(nil)
        XCTAssertFalse(Prefs.shared.recordSystemAudio)
        audio.performClick(nil)
        XCTAssertTrue(Prefs.shared.recordSystemAudio)
    }

    @MainActor func testWithMicrophoneAndSystemAudioTheSoundIsMixedIntoOneTrack() throws {
        Prefs.shared.recordMic = true
        let fake = try useFakeRecorder(audioTracks: 2)
        armRecording()
        XCTAssertTrue(startRecording(fake))
        try XCTUnwrap(barButton("Stop")).performClick(nil)
        XCTAssertTrue(waitUntil { toastPanel != nil })
        XCTAssertEqual(movieInfo(fake.url).audioTracks, 1)
    }

    @MainActor func testIfRecordingCantStartSnipToolsMacSaysSo() throws {
        armRecording()
        try XCTUnwrap(barButton("Record")).performClick(nil)
        XCTAssertTrue(waitUntil { !RecordingController.shared.isActive })
        XCTAssertTrue(waitUntil { toastPanel != nil })
        XCTAssertTrue(toastTexts().contains("Couldn't start recording"))
    }

    @MainActor func testIfTheRecordingCantBeSavedSnipToolsMacSaysSo() throws {
        let fake = try useFakeRecorder()
        fake.stopError = CaptureError.failed("Disk full")
        armRecording()
        XCTAssertTrue(startRecording(fake))
        try XCTUnwrap(barButton("Stop")).performClick(nil)
        XCTAssertTrue(waitUntil { toastPanel != nil })
        XCTAssertTrue(toastTexts().contains("Recording not saved"))
        XCTAssertTrue(toastTexts().contains("Disk full"))
    }

    @MainActor func testWhenTheRecordedWindowClosesTheRecordingStops() throws {
        let fake = try useFakeRecorder()
        armRecording(windowID: 1)
        XCTAssertNil(regionFrame())
        XCTAssertTrue(startRecording(fake))
        fake.onUnexpectedStop?(nil)
        XCTAssertTrue(waitUntil { !RecordingController.shared.isActive })
        XCTAssertEqual(fake.calls.last, "stop")
    }

    @MainActor func testQuittingWhileRecordingFinishesTheFile() throws {
        let fake = try useFakeRecorder()
        armRecording()
        XCTAssertTrue(startRecording(fake))
        RecordingController.shared.abortForQuit()
        XCTAssertEqual(fake.calls.last, "stop")
    }

    @MainActor func testTheRecordBarStaysOnScreenForFullScreenAndEdgeRegions() throws {
        let f = NSScreen.screens[0].frame
        armRecording(f)
        let full = try XCTUnwrap(recordingBar()).frame
        XCTAssertTrue(NSScreen.screens[0].visibleFrame.contains(full))
        try XCTUnwrap(barButton("Cancel")).performClick(nil)
        armRecording(CGRect(x: f.minX, y: f.maxY - 60, width: 300, height: 60))
        XCTAssertTrue(NSScreen.screens[0].visibleFrame.insetBy(dx: -1, dy: -1).contains(try XCTUnwrap(recordingBar()).frame))
    }
}

/// The real recorder engine, fed synthetic ScreenCaptureKit frames and audio.
final class RecorderEngineTests: SnipToolsMacTestCase {
    private func recorder(_ url: URL, size: CGSize = CGSize(width: 320, height: 240), audio: Bool = true) -> ScreenRecorder {
        ScreenRecorder(options: .init(filter: SCContentFilter(), sourceRect: CGRect(x: 0, y: 0, width: 160, height: 120),
                                      pixelSize: size, systemAudio: audio, microphone: audio, outputURL: url))
    }

    @MainActor private func feed(_ rec: ScreenRecorder, for seconds: Double) {
        let stream = SCStream(filter: SCContentFilter(), configuration: SCStreamConfiguration(), delegate: nil)
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            let t = hostNow()
            rec.stream(stream, didOutputSampleBuffer: screenFrame(at: t), of: .screen)
            rec.stream(stream, didOutputSampleBuffer: silence(frames: 1600, at: t), of: .audio)
            rec.stream(stream, didOutputSampleBuffer: silence(frames: 1600, at: t, channels: 1), of: .microphone)
            spin(1.0 / 30)
        }
    }

    @MainActor func testRecordsVideoWithSystemAudioAndMicrophoneAndLeavesNoGapForAPause() throws {
        let url = TestEnv.scratch.appendingPathComponent("engine.mp4")
        let rec = recorder(url)
        try runAsync { try await rec.start() }
        feed(rec, for: 0.6)
        rec.pause()
        spin(0.05)
        feed(rec, for: 0.5)
        rec.resume()
        spin(0.05)
        feed(rec, for: 0.6)
        XCTAssertGreaterThan(rec.writtenFrames, 15)

        XCTAssertEqual(try runAsync(15) { try await rec.stop() }, url)
        let info = movieInfo(url)
        XCTAssertEqual(info.videoTracks, 1)
        XCTAssertEqual(info.audioTracks, 2)
        XCTAssertEqual(info.seconds, 1.25, accuracy: 0.35, "the paused half second isn't in the file")

        XCTAssertEqual(try runAsync(20) { await AudioMixdown.mixIfNeeded(url) }, url)
        XCTAssertEqual(movieInfo(url).audioTracks, 1, "mixed into one track every player understands")
    }

    @MainActor func testStoppingWhilePausedEndsAtThePause() throws {
        let url = TestEnv.scratch.appendingPathComponent("paused.mp4")
        let rec = recorder(url, audio: false)
        try runAsync { try await rec.start() }
        feed(rec, for: 0.5)
        rec.pause()
        spin(0.4)
        XCTAssertEqual(try runAsync(15) { try await rec.stop() }, url)
        XCTAssertEqual(movieInfo(url).seconds, 0.5, accuracy: 0.25)
    }

    @MainActor func testStoppingBeforeAnyFrameArrivedSaysNothingWasRecorded() throws {
        let url = TestEnv.scratch.appendingPathComponent("empty.mp4")
        let rec = recorder(url, size: CGSize(width: 5120, height: 2880), audio: false)
        try runAsync { try await rec.start() }
        XCTAssertThrowsError(try runAsync { try await rec.stop() }) {
            XCTAssertEqual($0.localizedDescription, "Nothing was recorded.")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor func testStoppingARecorderThatNeverStartedFails() throws {
        let rec = recorder(TestEnv.scratch.appendingPathComponent("never.mp4"))
        XCTAssertThrowsError(try runAsync { try await rec.stop() }) {
            XCTAssertEqual($0.localizedDescription, "The recording couldn't be saved: no writer")
        }
    }

    @MainActor func testDiscardingDeletesTheFile() throws {
        let url = TestEnv.scratch.appendingPathComponent("discard.mp4")
        let rec = recorder(url)
        try runAsync { try await rec.start() }
        feed(rec, for: 0.2)
        try runAsync { await rec.discard() }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor func testWhenTheStreamStopsByItselfTheAppIsTold() throws {
        let rec = recorder(TestEnv.scratch.appendingPathComponent("stopped.mp4"))
        var told = false
        rec.onUnexpectedStop = { _ in told = true }
        rec.stream(SCStream(filter: SCContentFilter(), configuration: SCStreamConfiguration(), delegate: nil),
                   didStopWithError: CaptureError.windowNotFound)
        XCTAssertTrue(waitUntil { told })
    }

    @MainActor func testVideoSizesAreEven() {
        XCTAssertEqual(ScreenRecorder.evenSize(CGSize(width: 101.7, height: 1)), CGSize(width: 100, height: 2))
        XCTAssertEqual(ScreenRecorder.evenSize(CGSize(width: 640, height: 400)), CGSize(width: 640, height: 400))
    }
}

/// The preview window that opens after a recording.
final class PlayerTests: SnipToolsMacTestCase {
    @MainActor private func openPlayer() throws -> (URL, NSWindow) {
        let url = TestEnv.scratch.appendingPathComponent("Clip.mp4")
        try makeMovie(at: url)
        PlayerWindowController.open(url: url)
        return (url, try XCTUnwrap(waitForWindow(PlayerWindowController.self)))
    }

    @MainActor func testARecordingOpensInOnePlayerWindow() throws {
        let (url, w) = try openPlayer()
        XCTAssertEqual(w.title, "Clip")
        PlayerWindowController.open(url: url)
        XCTAssertEqual(NSApp.windows.filter { $0.isVisible && $0.windowController is PlayerWindowController }.count, 1)
    }

    @MainActor func testShowInFinderCopyAndSaveAs() throws {
        let (url, w) = try openPlayer()
        try XCTUnwrap(button("Show in Finder", in: w.contentView)).performClick(nil)
        XCTAssertEqual(Calls.revealed, [[url]])

        try XCTUnwrap(button("Copy", in: w.contentView)).performClick(nil)
        XCTAssertEqual(clipboardURL(), url)
        XCTAssertTrue(labels(in: w.contentView).contains("Copied"))

        try XCTUnwrap(button("Save As…", in: w.contentView)).performClick(nil)
        let panel = try XCTUnwrap(Calls.savePanels.last)
        XCTAssertEqual(panel.nameFieldStringValue, url.lastPathComponent)
        XCTAssertEqual(panel.allowedContentTypes, [.mpeg4Movie])
        XCTAssertEqual(realPath(panel.directoryURL), realPath(Prefs.shared.lastSaveFolder))
        let copy = Prefs.shared.lastSaveFolder.appendingPathComponent("Clip.mp4")
        answerSave(copy)
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: url))
        XCTAssertTrue(labels(in: w.contentView).contains("Saved"))

        try Data("an older file".utf8).write(to: copy)
        try XCTUnwrap(button("Save As…", in: w.contentView)).performClick(nil)
        answerSave(copy)
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: url), "saving over a file replaces it")

        try XCTUnwrap(button("Save As…", in: w.contentView)).performClick(nil)
        answerSave(nil)
        try XCTUnwrap(button("Save As…", in: w.contentView)).performClick(nil)
        answerSave(copy.deletingLastPathComponent().appendingPathComponent("gone/Clip.mp4"))
        XCTAssertNotNil(endSheet(on: w, .OK), "a save that fails says why")
    }

    @MainActor func testExportGIFMakesAGIFNextToTheVideoAndCopiesIt() throws {
        let (url, w) = try openPlayer()
        let gif = FileNames.unique(url.deletingPathExtension().appendingPathExtension("gif"))
        try XCTUnwrap(button("Export GIF", in: w.contentView)).performClick(nil)
        XCTAssertTrue(waitUntil(20) { labels(in: w.contentView).contains("GIF saved and copied") })
        XCTAssertTrue(FileManager.default.fileExists(atPath: gif.path))
        XCTAssertEqual(clipboardURL(), gif)
        XCTAssertEqual(Calls.revealed.last, [gif])
    }

    @MainActor func testDeleteAsksFirstThenMovesTheFileToTheTrash() throws {
        let (url, w) = try openPlayer()
        try XCTUnwrap(button("Delete", in: w.contentView)).performClick(nil)
        XCTAssertNotNil(endSheet(on: w, .alertSecondButtonReturn))
        XCTAssertTrue(Calls.trashed.isEmpty, "Cancel keeps it")
        try XCTUnwrap(button("Delete", in: w.contentView)).performClick(nil)
        XCTAssertNotNil(endSheet(on: w, .alertFirstButtonReturn))
        XCTAssertEqual(Calls.trashed, [url])
        XCTAssertTrue(waitUntil { visibleWindow(PlayerWindowController.self) == nil })
    }
}

final class VideoFileTests: SnipToolsMacTestCase {
    @MainActor func testGIFExportMakesALoopingAnimationAndReportsProgress() throws {
        let video = TestEnv.scratch.appendingPathComponent("gif-source.mp4")
        try makeMovie(at: video, seconds: 1)
        let gif = TestEnv.scratch.appendingPathComponent("out.gif")
        let progress = Box<Double>()
        try runAsync(20) { try await GIFExporter.export(video: video, to: gif) { progress.value = $0 } }
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(gif as CFURL, nil))
        XCTAssertGreaterThanOrEqual(CGImageSourceGetCount(source), 11, "about 12 frames per second")
        XCTAssertEqual(progress.value, 1)
    }

    @MainActor func testGIFExportOfSomethingThatIsntAVideoFails() throws {
        let bad = TestEnv.scratch.appendingPathComponent("not-a-video.mp4")
        try Data("hello".utf8).write(to: bad)
        XCTAssertThrowsError(try runAsync { try await GIFExporter.export(video: bad, to: TestEnv.scratch.appendingPathComponent("x.gif")) { _ in } })
    }

    @MainActor func testMixdownLeavesAFileWithOneAudioTrackAlone() throws {
        let url = TestEnv.scratch.appendingPathComponent("one-track.mp4")
        try makeMovie(at: url, audioTracks: 1)
        let before = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        XCTAssertEqual(try runAsync { await AudioMixdown.mixIfNeeded(url) }, url)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, before)
    }

    @MainActor func testMixdownMergesTwoAudioTracks() throws {
        let url = TestEnv.scratch.appendingPathComponent("two-tracks.mp4")
        try makeMovie(at: url, audioTracks: 2)
        XCTAssertEqual(movieInfo(url).audioTracks, 2)
        XCTAssertEqual(try runAsync(20) { await AudioMixdown.mixIfNeeded(url) }, url)
        let info = movieInfo(url)
        XCTAssertEqual(info.audioTracks, 1)
        XCTAssertEqual(info.videoTracks, 1)
        XCTAssertEqual(info.seconds, 1, accuracy: 0.2)
    }

    @MainActor func testARecordingGetsAThumbnailForThePopup() throws {
        let url = TestEnv.scratch.appendingPathComponent("thumb.mp4")
        try makeMovie(at: url)
        XCTAssertNotNil(try runAsync { await VideoThumbnail.make(url: url) })
        XCTAssertNil(try runAsync { await VideoThumbnail.make(url: TestEnv.scratch.appendingPathComponent("missing.mp4")) })
    }
}
