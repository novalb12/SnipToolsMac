import AVFoundation
import AVKit
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Preview of a finished recording: play it, copy, save a copy, export a GIF, delete.
@MainActor
final class PlayerWindowController: NSWindowController, NSWindowDelegate {
    private static var open: [PlayerWindowController] = []

    static func open(url: URL) {
        if let existing = open.first(where: { $0.url == url }), let w = existing.window {
            AppActivation.bringToFront(w)
            return
        }
        let c = PlayerWindowController(url: url)
        open.append(c)
        if let w = c.window { AppActivation.bringToFront(w) }
        c.player.play()
    }

    let url: URL
    private let player: AVPlayer
    private let playerView = AVPlayerView()
    private let progress = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "")
    private var exporting = false

    init(url: URL) {
        self.url = url
        player = AVPlayer(url: url)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = url.deletingPathExtension().lastPathComponent
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 480, height: 320)
        w.collectionBehavior.insert(.fullScreenAuxiliary)
        super.init(window: w)
        w.delegate = self
        build()
        w.center()
    }

    required init?(coder: NSCoder) { nil }

    private func build() {
        guard let window else { return }
        playerView.player = player
        playerView.controlsStyle = .inline
        playerView.showsSharingServiceButton = true
        playerView.translatesAutoresizingMaskIntoConstraints = false

        func button(_ title: String, _ symbol: String, _ action: Selector) -> NSButton {
            let b = NSButton(title: title, image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!,
                             target: self, action: action)
            b.bezelStyle = .rounded
            b.imagePosition = .imageLeading
            return b
        }
        progress.style = .bar
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.isHidden = true
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.widthAnchor.constraint(equalToConstant: 120).isActive = true
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)

        let bar = NSStackView(views: [
            button("Show in Finder", "folder", #selector(reveal)),
            button("Copy", "doc.on.doc", #selector(copyFile)),
            button("Save As…", "square.and.arrow.down", #selector(saveAs)),
            button("Export GIF", "photo.on.rectangle", #selector(exportGIF)),
            progress, status,
            NSView(),
            button("Delete", "trash", #selector(deleteFile)),
        ])
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        bar.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView()
        root.addSubview(playerView)
        root.addSubview(bar)
        NSLayoutConstraint.activate([
            playerView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            playerView.topAnchor.constraint(equalTo: root.topAnchor),
            playerView.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        window.contentView = root
    }

    @objc private func reveal() { Outside.reveal([url]) }

    @objc private func copyFile() {
        Clipboard.shared.copy(fileURL: url)
        status.stringValue = "Copied"
    }

    @objc private func saveAs() {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.directoryURL = Prefs.shared.lastSaveFolder
        Outside.askWhereToSave(panel, window) { [url] dest in
            guard let dest else { return }
            do {
                if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                try FileManager.default.copyItem(at: url, to: dest)
                Prefs.shared.lastSaveFolder = dest.deletingLastPathComponent()
                self.status.stringValue = "Saved"
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    @objc private func exportGIF() {
        guard !exporting else { return }
        exporting = true
        progress.isHidden = false
        progress.doubleValue = 0
        status.stringValue = "Making GIF…"
        let dest = FileNames.unique(url.deletingPathExtension().appendingPathExtension("gif"))
        Task { @MainActor in
            do {
                try await GIFExporter.export(video: url, to: dest) { p in
                    Task { @MainActor in self.progress.doubleValue = p }
                }
                self.status.stringValue = "GIF saved and copied"
                Clipboard.shared.copy(fileURL: dest)
                Outside.reveal([dest])
            } catch {
                self.status.stringValue = "GIF failed: \(error.localizedDescription)"
            }
            self.progress.isHidden = true
            self.exporting = false
        }
    }

    @objc private func deleteFile() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Move this recording to the Trash?"
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .alertFirstButtonReturn else { return }
                self.player.pause()
                Outside.moveToTrash(self.url)
                window.close()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        player.pause()
        PlayerWindowController.open.removeAll { $0 === self }
        AppActivation.windowClosed(notification.object as? NSWindow)
    }
}

enum GIFExporter {
    /// 12 fps, at most 800 px wide.
    static func export(video: URL, to dest: URL, fps maxFPS: Double = 12, maxWidth: CGFloat = 800,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: video)
        let duration = try await asset.load(.duration).seconds
        guard duration > 0 else { throw CaptureError.failed("The video is empty.") }
        // Writing a GIF takes ~4 MB of memory per frame: at most 240 frames, so long videos get fewer per second.
        let fps = min(maxFPS, 240 / duration)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxWidth, height: maxWidth * 4)
        let tolerance = CMTime(seconds: 0.5 / fps, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tolerance
        gen.requestedTimeToleranceAfter = tolerance

        let count = max(1, Int(duration * fps))
        let times = (0..<count).map { CMTime(seconds: Double($0) / fps, preferredTimescale: 600) }
        guard let destination = CGImageDestinationCreateWithURL(dest as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw CaptureError.failed("Couldn't create the GIF file.")
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary
        var done = 0
        for await result in gen.images(for: times) {
            if let image = try? result.image {
                CGImageDestinationAddImage(destination, image, frameProps)
            }
            done += 1
            progress(Double(done) / Double(count))
        }
        guard CGImageDestinationFinalize(destination) else { throw CaptureError.failed("Couldn't write the GIF.") }
    }
}

/// When both microphone and system audio were recorded they land on two tracks; many players
/// only play the first. This rewrites the file with one mixed audio track (video is copied as-is).
enum AudioMixdown {
    static func mixIfNeeded(_ url: URL) async -> URL {
        let asset = AVURLAsset(url: url)
        guard let audioTracks = try? await asset.loadTracks(withMediaType: .audio), audioTracks.count > 1,
              let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else { return url }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".mix-\(UUID().uuidString).mp4")
        do {
            let reader = try AVAssetReader(asset: asset)
            let writer = try AVAssetWriter(outputURL: tmp, fileType: .mp4)

            let videoOut = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
            let audioOut = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            guard reader.canAdd(videoOut), reader.canAdd(audioOut) else { return url }
            reader.add(videoOut)
            reader.add(audioOut)

            let formatHint = try await videoTrack.load(.formatDescriptions).first
            let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: formatHint)
            let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000,
            ])
            writer.add(videoIn)
            writer.add(audioIn)
            guard reader.startReading(), writer.startWriting() else { return url }
            writer.startSession(atSourceTime: .zero)

            await withTaskGroup(of: Void.self) { group in
                group.addTask { await pump(videoOut, into: videoIn) }
                group.addTask { await pump(audioOut, into: audioIn) }
            }
            await writer.finishWriting()
            guard writer.status == .completed else {
                try? FileManager.default.removeItem(at: tmp)
                return url
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
            return url
        } catch {
            Log.error("audio mixdown failed: \(error)")
            try? FileManager.default.removeItem(at: tmp)
            return url
        }
    }

    private static func pump(_ readerOutput: AVAssetReaderOutput, into writerInput: AVAssetWriterInput) async {
        // Both objects are only touched on `queue` from here on.
        nonisolated(unsafe) let output = readerOutput
        nonisolated(unsafe) let input = writerInput
        let queue = DispatchQueue(label: "app.sniptoolsmac.mixdown.\(UUID().uuidString)")
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    if let sb = output.copyNextSampleBuffer() {
                        if !input.append(sb) {
                            input.markAsFinished()
                            cont.resume()
                            return
                        }
                    } else {
                        input.markAsFinished()
                        cont.resume()
                        return
                    }
                }
            }
        }
    }
}
