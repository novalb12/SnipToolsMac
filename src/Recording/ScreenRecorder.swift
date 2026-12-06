import AVFoundation
import ScreenCaptureKit

/// What RecordingController needs from a recorder: ScreenRecorder in the app, a stand-in in the
/// tests (they can't get screen-recording permission).
protocol Recorder: AnyObject, Sendable {
    var onUnexpectedStop: ((Error?) -> Void)? { get set }
    func start() async throws
    func pause()
    func resume()
    func stop() async throws -> URL
    func discard() async
}

/// Records a ScreenCaptureKit stream to an MP4 (H.264 + AAC) with AVAssetWriter.
/// Supports pause/resume by shifting timestamps, so the file has no gaps.
/// Thread safety: the recording state is only touched on `queue`.
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate, Recorder, @unchecked Sendable {
    struct Options {
        var filter: SCContentFilter
        /// Region inside the display, in points, top-left origin. nil = whole content.
        var sourceRect: CGRect?
        /// Output size in pixels (even numbers).
        var pixelSize: CGSize
        var fps: Int = 30
        var systemAudio: Bool
        var microphone: Bool
        var showsCursor = true
        var outputURL: URL
    }

    enum RecorderError: LocalizedError {
        case nothingRecorded
        case writerFailed(String)
        var errorDescription: String? {
            switch self {
            case .nothingRecorded: return "Nothing was recorded."
            case .writerFailed(let s): return "The recording couldn't be saved: \(s)"
            }
        }
    }

    /// Called (on the main queue) if the stream stops by itself, e.g. the window closed.
    var onUnexpectedStop: ((Error?) -> Void)?

    private let options: Options
    private let queue = DispatchQueue(label: "app.sniptoolsmac.recorder", qos: .userInitiated)
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var systemAudioInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?

    // Accessed only on `queue`.
    private var sessionStarted = false
    private var paused = false
    private var pauseStartedAt = CMTime.invalid
    private var resumedAt = CMTime.zero
    private var offset = CMTime.zero
    private var lastVideoPTS = CMTime.invalid
    private var lastAudioPTS: [ObjectIdentifier: CMTime] = [:]
    private var stopping = false
    private(set) var writtenFrames = 0

    init(options: Options) {
        self.options = options
        super.init()
    }

    /// Video encoders need even pixel sizes: rounds each side down to an even number (at least 2).
    static func evenSize(_ s: CGSize) -> CGSize {
        CGSize(width: max(2, (s.width / 2).rounded(.down) * 2), height: max(2, (s.height / 2).rounded(.down) * 2))
    }

    // MARK: Control

    func start() async throws {
        let config = SCStreamConfiguration()
        config.width = Int(options.pixelSize.width)
        config.height = Int(options.pixelSize.height)
        if let r = options.sourceRect { config.sourceRect = r }
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.fps))
        config.showsCursor = options.showsCursor
        config.queueDepth = 8
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.colorSpaceName = CGColorSpace.sRGB
        config.scalesToFit = true
        config.capturesAudio = options.systemAudio
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        if options.microphone {
            config.captureMicrophone = true
            config.microphoneCaptureDeviceID = AVCaptureDevice.default(for: .audio)?.uniqueID
        }

        try setUpWriter()

        let stream = SCStream(filter: options.filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if options.systemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if options.microphone { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        self.stream = stream
        try await Outside.startCapture(stream)
        Log.info("recording started \(Int(options.pixelSize.width))×\(Int(options.pixelSize.height)) @\(options.fps) sys=\(options.systemAudio) mic=\(options.microphone)")
    }

    private func setUpWriter() throws {
        try? FileManager.default.removeItem(at: options.outputURL)
        let writer = try AVAssetWriter(outputURL: options.outputURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let w = Int(options.pixelSize.width), h = Int(options.pixelSize.height)
        // H.264 tops out around 4096×2304; bigger areas (5K/6K displays) are encoded as HEVC.
        let useHEVC = max(w, h) > 4096 || min(w, h) > 2304
        let bitsPerPixel: Double = useHEVC ? 0.08 : 0.12
        let bitrate = max(2_000_000, min(60_000_000, Int(Double(w * h * options.fps) * bitsPerPixel)))
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoExpectedSourceFrameRateKey: options.fps,
            AVVideoMaxKeyFrameIntervalKey: options.fps * 2,
        ]
        if !useHEVC { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: useHEVC ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: compression,
        ])
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { throw RecorderError.writerFailed("video input") }
        writer.add(video)
        videoInput = video

        if options.systemAudio {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 160_000,
            ])
            a.expectsMediaDataInRealTime = true
            if writer.canAdd(a) { writer.add(a); systemAudioInput = a }
        }
        if options.microphone {
            let m = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 96_000,
            ])
            m.expectsMediaDataInRealTime = true
            if writer.canAdd(m) { writer.add(m); micInput = m }
        }
        guard writer.startWriting() else {
            throw RecorderError.writerFailed(writer.error?.localizedDescription ?? "startWriting")
        }
        self.writer = writer
    }

    func pause() {
        queue.async {
            guard !self.paused else { return }
            self.paused = true
            self.pauseStartedAt = CMClockGetTime(CMClockGetHostTimeClock())
        }
    }

    func resume() {
        queue.async {
            guard self.paused else { return }
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            if self.pauseStartedAt.isValid { self.offset = self.offset + (now - self.pauseStartedAt) }
            self.resumedAt = now
            self.paused = false
        }
    }

    /// Stops and finalises the file, and returns its URL.
    func stop() async throws -> URL {
        if let stream { try? await Outside.stopCapture(stream) }
        stream = nil
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            queue.async {
                self.stopping = true
                guard let writer = self.writer else {
                    cont.resume(throwing: RecorderError.writerFailed("no writer"))
                    return
                }
                guard self.sessionStarted, self.writtenFrames > 0 else {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: self.options.outputURL)
                    cont.resume(throwing: RecorderError.nothingRecorded)
                    return
                }
                // Hold the last frame until "now" so a still screen at the end isn't cut off.
                var end = CMClockGetTime(CMClockGetHostTimeClock())
                if self.paused, self.pauseStartedAt.isValid { end = self.pauseStartedAt }
                end = end - self.offset
                if self.lastVideoPTS.isValid, end > self.lastVideoPTS {
                    writer.endSession(atSourceTime: end)
                }
                self.videoInput?.markAsFinished()
                self.systemAudioInput?.markAsFinished()
                self.micInput?.markAsFinished()
                writer.finishWriting {
                    if writer.status == .completed {
                        cont.resume(returning: self.options.outputURL)
                    } else {
                        cont.resume(throwing: RecorderError.writerFailed(writer.error?.localizedDescription ?? "unknown"))
                    }
                }
            }
        }
    }

    /// Stops and deletes the file.
    func discard() async {
        if let stream { try? await Outside.stopCapture(stream) }
        stream = nil
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                self.stopping = true
                self.writer?.cancelWriting()
                try? FileManager.default.removeItem(at: self.options.outputURL)
                cont.resume()
            }
        }
    }

    // MARK: SCStreamOutput (on `queue`)

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !stopping, sampleBuffer.isValid, let writer, writer.status == .writing else { return }
        switch type {
        case .screen:
            handleVideo(sampleBuffer, writer: writer)
        case .audio:
            if let input = systemAudioInput { handleAudio(sampleBuffer, input: input) }
        case .microphone:
            if let input = micInput { handleAudio(sampleBuffer, input: input) }
        @unknown default:
            break
        }
    }

    private func handleVideo(_ sb: CMSampleBuffer, writer: AVAssetWriter) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: rawStatus), status == .complete,
              CMSampleBufferGetImageBuffer(sb) != nil else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        guard !paused, pts >= resumedAt else { return }
        let adjusted = pts - offset
        if !sessionStarted {
            writer.startSession(atSourceTime: adjusted)
            sessionStarted = true
        }
        if lastVideoPTS.isValid && adjusted <= lastVideoPTS { return }
        guard let input = videoInput, input.isReadyForMoreMediaData,
              let buffer = retimed(sb, by: offset) else { return }
        if input.append(buffer) {
            lastVideoPTS = adjusted
            writtenFrames += 1
        } else if let e = writer.error {
            Log.error("video append failed: \(e)")
        }
    }

    private func handleAudio(_ sb: CMSampleBuffer, input: AVAssetWriterInput) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        guard sessionStarted, !paused, pts >= resumedAt else { return }
        let adjusted = pts - offset
        let key = ObjectIdentifier(input)
        if let last = lastAudioPTS[key], adjusted <= last { return }
        guard input.isReadyForMoreMediaData, let buffer = retimed(sb, by: offset) else { return }
        if input.append(buffer) { lastAudioPTS[key] = adjusted }
    }

    private func retimed(_ sb: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        if offset == .zero { return sb }
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return nil }
        var infos = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: count, arrayToFill: &infos, entriesNeededOut: &count)
        for i in 0..<count {
            infos[i].presentationTimeStamp = infos[i].presentationTimeStamp - offset
            if infos[i].decodeTimeStamp.isValid { infos[i].decodeTimeStamp = infos[i].decodeTimeStamp - offset }
        }
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sb,
                                              sampleTimingEntryCount: count, sampleTimingArray: &infos,
                                              sampleBufferOut: &out)
        return out
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.error("stream stopped: \(error)")
        DispatchQueue.main.async { self.onUnexpectedStop?(error) }
    }
}
