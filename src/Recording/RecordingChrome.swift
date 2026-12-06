import AppKit

/// Click-through window over the recorded display: dims outside the region while armed,
/// outlines it while recording, and shows the 3-2-1 countdown.
final class RegionFrameWindow: NSPanel {
    enum Mode { case armed, recording, paused }

    var mode: Mode = .armed { didSet { frameView.mode = mode; frameView.needsDisplay = true } }
    var countdown: Int? { didSet { frameView.countdown = countdown; frameView.needsDisplay = true } }

    private let frameView: RegionFrameView

    init(screen: NSScreen, region: CGRect) {
        frameView = RegionFrameView(frame: NSRect(origin: .zero, size: screen.frame.size),
                                    region: region.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = frameView
    }

    override var canBecomeKey: Bool { false }
}

final class RegionFrameView: NSView {
    var mode: RegionFrameWindow.Mode = .armed
    var countdown: Int?
    private let region: CGRect

    init(frame: NSRect, region: CGRect) {
        self.region = region
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let full = bounds
        let isFullScreen = region.insetBy(dx: -1, dy: -1).contains(full)

        if mode == .armed || countdown != nil {
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.42).cgColor)
            let p = CGMutablePath()
            p.addRect(full)
            p.addRect(region)
            ctx.addPath(p)
            ctx.fillPath(using: .evenOdd)
        }

        if !isFullScreen {
            // Outline just outside the region so it never ends up in the video.
            let outline = region.insetBy(dx: -2, dy: -2)
            ctx.setLineWidth(2)
            switch mode {
            case .armed:
                ctx.setStrokeColor(NSColor.white.cgColor)
            case .recording:
                ctx.setStrokeColor(NSColor.systemRed.cgColor)
                ctx.setLineDash(phase: 0, lengths: [8, 5])
            case .paused:
                ctx.setStrokeColor(NSColor.systemOrange.cgColor)
                ctx.setLineDash(phase: 0, lengths: [8, 5])
            }
            ctx.stroke(outline)
        }

        if let n = countdown {
            let text = "\(n)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 120, weight: .bold),
                .foregroundColor: NSColor.white,
            ]
            let size = text.size(withAttributes: attrs)
            let circle = CGRect(x: region.midX - 90, y: region.midY - 90, width: 180, height: 180)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.fillEllipse(in: circle)
            text.draw(at: NSPoint(x: region.midX - size.width / 2, y: region.midY - size.height / 2), withAttributes: attrs)
        }
    }
}

/// The floating control bar: [Record][Mic][System audio][✕] → [● 0:12][Pause][Stop][Delete].
final class RecordingBarPanel: NSPanel {
    var onRecord: (() -> Void)?
    var onCancel: (() -> Void)?
    var onToggleMic: ((Bool) -> Void)?
    var onToggleSystemAudio: ((Bool) -> Void)?
    var onPause: (() -> Void)?
    var onStop: (() -> Void)?
    var onDiscard: (() -> Void)?

    private let effect = NSVisualEffectView()
    private let stack = NSStackView()
    private var micButton: ToolButton?
    private var audioButton: ToolButton?
    private var pauseButton: ToolButton?
    private let timeLabel = NSTextField(labelWithString: "0:00")
    private let dot = NSView()
    private var micOn = false
    private var audioOn = true

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 48),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        contentView = effect

        stack.orientation = .horizontal
        stack.spacing = 4
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        timeLabel.textColor = .labelColor
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = 5
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 10), dot.heightAnchor.constraint(equalToConstant: 10)])
    }

    override var canBecomeKey: Bool { true }

    private func reset(_ views: [NSView]) {
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        for v in views { stack.addArrangedSubview(v) }
        let size = stack.fittingSize
        let origin = frame.origin
        let oldWidth = frame.width
        setFrame(NSRect(x: origin.x + (oldWidth - size.width) / 2, y: origin.y, width: size.width, height: size.height), display: true)
    }

    private func button(_ symbol: String, _ tip: String, _ action: Selector) -> ToolButton {
        ToolButton(symbol: symbol, tooltip: tip, target: self, action: action)
    }

    func showArmed(mic: Bool, systemAudio: Bool) {
        micOn = mic
        audioOn = systemAudio
        let record = NSButton(title: " Record", image: NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: nil)!,
                              target: self, action: #selector(recordTapped))
        record.contentTintColor = .systemRed
        record.bezelStyle = .rounded
        record.controlSize = .large
        record.keyEquivalent = "\r"
        let micB = button(mic ? "mic.fill" : "mic.slash", "Microphone", #selector(micTapped))
        let audioB = button(systemAudio ? "speaker.wave.2.fill" : "speaker.slash", "System audio", #selector(audioTapped))
        micB.isSelectedTool = mic
        audioB.isSelectedTool = systemAudio
        micButton = micB
        audioButton = audioB
        let close = button("xmark", "Cancel (Esc)", #selector(cancelTapped))
        reset([record, micB, audioB, close])
    }

    func setMic(_ on: Bool) {
        micOn = on
        micButton?.image = NSImage(systemSymbolName: on ? "mic.fill" : "mic.slash", accessibilityDescription: "Microphone")
        micButton?.isSelectedTool = on
    }

    func showCountdown() {
        let label = NSTextField(labelWithString: "Starting…")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        let close = button("xmark", "Cancel (Esc)", #selector(cancelTapped))
        reset([label, close])
    }

    func showRecording() {
        let pause = button("pause.fill", "Pause", #selector(pauseTapped))
        pauseButton = pause
        let stop = button("stop.fill", "Stop (\(Prefs.shared.hotkey.displayString))", #selector(stopTapped))
        stop.contentTintColor = .systemRed
        let trash = button("trash", "Discard recording", #selector(discardTapped))
        reset([dot, timeLabel, pause, stop, trash])
        blink(true)
    }

    func showFinishing() {
        let label = NSTextField(labelWithString: "Saving…")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        reset([label])
    }

    func setPaused(_ paused: Bool) {
        pauseButton?.image = NSImage(systemSymbolName: paused ? "play.fill" : "pause.fill", accessibilityDescription: nil)
        pauseButton?.toolTip = paused ? "Resume" : "Pause"
        dot.layer?.backgroundColor = (paused ? NSColor.systemOrange : NSColor.systemRed).cgColor
        blink(!paused)
    }

    func setTime(_ text: String) {
        timeLabel.stringValue = text
    }

    private func blink(_ on: Bool) {
        dot.layer?.removeAllAnimations()
        guard on else { dot.layer?.opacity = 1; return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0.25
        a.duration = 0.8
        a.autoreverses = true
        a.repeatCount = .infinity
        dot.layer?.add(a, forKey: "blink")
    }

    @objc private func recordTapped() { onRecord?() }
    @objc private func cancelTapped() { onCancel?() }
    @objc private func micTapped() {
        let on = !micOn
        setMic(on)
        onToggleMic?(on)
    }
    @objc private func audioTapped() {
        audioOn.toggle()
        audioButton?.image = NSImage(systemSymbolName: audioOn ? "speaker.wave.2.fill" : "speaker.slash", accessibilityDescription: nil)
        audioButton?.isSelectedTool = audioOn
        onToggleSystemAudio?(audioOn)
    }
    @objc private func pauseTapped() { onPause?() }
    @objc private func stopTapped() { onStop?() }
    @objc private func discardTapped() { onDiscard?() }
}
