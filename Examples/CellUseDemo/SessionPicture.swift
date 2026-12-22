import SwiftUI
import AVKit

private final class PictureSurface: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var display: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
}

private struct PictureSource: UIViewRepresentable {
    let picture: SessionPicture
    func makeUIView(context: Context) -> PictureSurface { picture.surface }
    func updateUIView(_ view: PictureSurface, context: Context) {}
}

struct SessionPictureView: View {
    @ObservedObject var picture: SessionPicture
    let live: GlideLive
    let height: CGFloat
    @AppStorage("picture.compact") private var compact = true

    var body: some View {
        VStack(spacing: 8) {
            PictureSource(picture: picture)
                .frame(width: height * 2, height: compact ? height * 128 / 240 : height)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .accessibilityHidden(true)
            if picture.phase.visible {
                Text("Pinch to shrink · Slide aside to hide · Close to stop").font(.footnote)
            } else if !live.paused {
                Button { picture.start() } label: {
                    Label("Small window", systemImage: "pip.enter")
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }
                .accessibilityHint("Closing the window ends sharing.")
                .disabled(picture.phase == .starting)
                if picture.phase == .unavailable {
                    Text("PiP unavailable. Keep using Skydive here or retry.")
                        .font(.footnote)
                }
            }
        }
        .onAppear { picture.prepare(live, compact: compact) }
    }
}

@MainActor
final class SessionPicture: NSObject, ObservableObject, @MainActor AVPictureInPictureControllerDelegate,
    @MainActor AVPictureInPictureSampleBufferPlaybackDelegate {
    fileprivate let surface = PictureSurface()
    @Published private(set) var phase = PicturePhase.inline
    private weak var live: GlideLive?
    private var controller: AVPictureInPictureController?
    private var frames: Task<Void, Never>?
    private var meter = VoiceMeter()
    private let clock = AVSampleBufferRenderSynchronizer()
    private lazy var receiver = clock.sampleBufferReceiver(adding: surface.display.sampleBufferRenderer)

    private var compact = true
    private var previous: SessionPreview?
    private var previousLevels = [Int]()
    private var lastDraw = -Double.infinity

    func prepare(_ live: GlideLive, compact: Bool) {
        guard controller == nil, live.connected else { return }
        self.compact = compact
        self.live = live
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: surface.display, playbackDelegate: self)
        let pip = AVPictureInPictureController(contentSource: source)
        pip.delegate = self
        pip.requiresLinearPlayback = true
        pip.canStartPictureInPictureAutomaticallyFromInline = false
        // Attach the renderer before advancing the synchronizer.
        _ = receiver
        clock.setRate(1, time: CMClock.hostTimeClock.time)
        controller = pip
        frames = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let live = self.live, live.connected else { return }
                let visible = self.phase == .starting || (self.phase.visible
                    ? self.controller?.isPictureInPictureSuspended != true
                    : UIApplication.shared.applicationState == .active)
                if visible { self.render(live) }
                let interval = !visible || live.paused ? 1000 : (live.cooling ? 500 : 200)
                do { try await Task.sleep(for: .milliseconds(interval)) }
                catch { return }
            }
        }
    }

    func start() {
        guard phase == .inline || phase == .unavailable, live?.streaming == true else { return }
        guard let controller, controller.isPictureInPicturePossible else {
            phase = .unavailable
            return
        }
        phase = .starting
        controller.startPictureInPicture()
    }

    func replyChanged() {
        guard let live, phase.visible || phase == .starting || UIApplication.shared.applicationState == .active else { return }
        render(live)
    }

    func refreshPlayback() {
        guard let live else { return }
        render(live)
        controller?.invalidatePlaybackState()
    }

    func end() {
        guard live != nil else { return }
        frames?.cancel()
        frames = nil
        live = nil
        controller?.delegate = nil
        controller?.stopPictureInPicture()
        controller?.contentSource = nil
        controller = nil
        Task { @MainActor [weak self] in
            guard let self, self.controller == nil else { return }
            await self.receiver.flush(removingDisplayedImage: true)
        }
        phase = .inline
        meter = VoiceMeter()
        previous = nil
        previousLevels = []
        lastDraw = -.infinity
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pip: AVPictureInPictureController) {
        guard controller === pip else { return }
        phase = .floating
    }

    func pictureInPictureController(_ pip: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        guard controller === pip else { return }
        phase = .unavailable
    }

    func pictureInPictureController(_ pip: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
        guard controller === pip, live?.connected == true else { completion(false); return }
        phase = .restoring
        completion(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pip: AVPictureInPictureController) {
        guard controller === pip else { return }
        // Fail closed on dismissal (including replacement by another PiP app).
        let endSession = phase.endsSessionOnDismissal
        phase = .inline
        if endSession { live?.stop() }
    }

    func pictureInPictureController(_ pip: AVPictureInPictureController, setPlaying playing: Bool) {
        guard controller === pip, phase == .floating else { return }
        // A media play event must never restart screen or mic capture.
        if !playing { live?.pause() }
        pip.invalidatePlaybackState()
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pip: AVPictureInPictureController) -> Bool {
        live?.streaming != true
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pip: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    func pictureInPictureController(_ pip: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}
    func pictureInPictureController(_ pip: AVPictureInPictureController, skipByInterval interval: CMTime,
                                    completion: @escaping () -> Void) { completion() }

    private func render(_ live: GlideLive) {
        let preview = SessionPreview(paused: live.paused, ready: live.audioReady, quiet: live.quietInput,
                                     issue: live.issue, note: live.note,
                                     hidden: UserDefaults.standard.bool(forKey: "replies.private"), compact: compact)
        let levels = meter.sample(live.pictureWaveform)
        let now = ProcessInfo.processInfo.systemUptime
        guard preview != previous || levels != previousLevels || now - lastDraw >= 1 else { return }
        if let sample = sample(preview, levels: levels, paused: live.paused) {
            switch receiver.enqueueImmediately(sample) {
            case .enqueued:
                previous = preview
                previousLevels = levels
                lastDraw = now
            case .cancelledDueToFlushRequiredToResume: receiver.flush()
            default: break
            }
        }
    }

    // Only render the session card. No screenshots or microphone samples enter this layer.
    private func sample(_ preview: SessionPreview, levels: [Int], paused: Bool) -> CMReadySampleBuffer<CMSampleBuffer.DynamicContent>? {
        let width = 480, height = compact ? 128 : 240
        let attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
            size: .init(width: width, height: height), compatibility: [.cgBitmapContext, .ioSurfaceCoreAnimation])
        guard var image = try? CVMutablePixelBuffer(attributes) else { return nil }
        let drawn = image.accessUnsafeMutableRawPlaneBytes { planes -> Bool in
            guard let plane = planes.first,
                  let context = CGContext(data: plane.bytes.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: plane.properties.bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            else { return false }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            UIColor(red: 0.04, green: 0.09, blue: 0.19, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let tint = paused ? UIColor.systemOrange : UIColor(red: 0.42, green: 0.90, blue: 0.89, alpha: 1)
            tint.setFill()
            for (i, level) in levels.enumerated() {
                let bar = CGFloat(10 + min(level, 8) * (compact ? 4 : 5))
                UIBezierPath(roundedRect: CGRect(x: 28 + CGFloat(i * 14), y: (compact ? 35 : 49) - bar / 2,
                                                  width: 9, height: bar), cornerRadius: 5).fill()
            }
            (preview.title as NSString).draw(at: CGPoint(x: 112, y: compact ? 13 : 27), withAttributes: [
                .font: UIFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: tint])
            let font = UIFont.systemFont(ofSize: compact ? 41 : (preview.detail.count > 18 ? 37 : 45), weight: .bold)
            (preview.detail as NSString).draw(with: CGRect(x: 26, y: compact ? 60 : 80, width: 428, height: compact ? 56 : 138),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: [.font: font, .foregroundColor: UIColor.white], context: nil)
            return true
        }
        guard drawn else { return nil }
        let frame = CMReadySampleBuffer(pixelBuffer: CVReadOnlyPixelBuffer(image), presentationTimeStamp: clock.currentTime())
        return CMReadySampleBuffer(frame)
    }
}
