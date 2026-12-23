import AVKit
import RadarKit
import SwiftUI

/// The system's small window filled with views of our own: the picture, the comments flying over it and the captions.
/// This is the kind made for video calls, the only one that shows more than a bare picture.
final class WordsWindow: AVPictureInPictureVideoCallViewController {
    private let stage = VideoStageView()
    private unowned let session: WatchSession
    private var words: UIHostingController<WindowCaptions>?
    private var relay: Relay?

    init(_ session: WatchSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 480, height: 270)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // The app itself is in the background while this is on screen.
        stage.canvas.away = true
        view.addSubview(stage)
        let words = UIHostingController(rootView: WindowCaptions(session: session))
        words.view.backgroundColor = .clear
        words.view.isUserInteractionEnabled = false
        words.safeAreaRegions = []
        addChild(words)
        view.addSubview(words.view)
        words.didMove(toParent: self)
        self.words = words
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        stage.frame = view.bounds
        words?.view.frame = view.bounds
        dress()
    }

    /// The same settings as in the full player, only smaller.
    private func dress() {
        var options = Preferences.shared.options.danmaku
        options.size = max(9, options.size * stage.bounds.width / 440)
        stage.canvas.options = options
    }

    func shape(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        stage.shape = size
        let long = 480.0, next = size.width >= size.height ? CGSize(width: long, height: long * size.height / size.width) : CGSize(width: long * size.width / size.height, height: long)
        if preferredContentSize != next { preferredContentSize = next }
    }

    func take(_ layer: CALayer?) {
        loadViewIfNeeded()
        dress()
        relay = nil
        if let player = (layer as? AVPlayerLayer)?.player {
            let relay = Relay(player)
            self.relay = relay
            stage.show(relay.layer)
        } else { stage.show(layer) }
        if layer == nil { stage.canvas.clear() }
    }
    func push(_ message: ChatMessage) { stage.canvas.push(message) }
}

/// The system player's own layer goes black while the app is away, even in a window that is seen. So its pictures are taken out one by one and shown by a layer that does not.
private final class Relay {
    let layer = AVSampleBufferDisplayLayer()
    private let player: AVPlayer
    private weak var item: AVPlayerItem?
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferIOSurfacePropertiesKey as String: [String: String]()])
    private var timer: Timer?
    private(set) var shown = 0

    init(_ player: AVPlayer) {
        self.player = player
        layer.videoGravity = .resizeAspect
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pass() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func pass() {
        guard let now = player.currentItem else { return }
        // A new line of the stream is a new item.
        if now !== item {
            item?.remove(output)
            now.add(output)
            item = now
        }
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time), let picture = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
        var format: CMVideoFormatDescription?, sample: CMSampleBuffer?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: picture, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        guard let format else { return }
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: picture, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        if let notes = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] { notes.first?[kCMSampleAttachmentKey_DisplayImmediately] = true }
        if layer.sampleBufferRenderer.status == .failed || layer.sampleBufferRenderer.requiresFlushToResumeDecoding { layer.sampleBufferRenderer.flush() }
        layer.sampleBufferRenderer.enqueue(sample)
        shown += 1
        #if DEBUG
        if shown % 120 == 1 { print("window pictures", shown) }
        #endif
    }

    isolated deinit {
        timer?.invalidate()
        item?.remove(output)
    }
}

struct WindowCaptions: View {
    let session: WatchSession
    var body: some View {
        GeometryReader { box in
            if Preferences.shared.options.captions.on, session.phase == .playing || session.phase == .stalled {
                CaptionView(captions: session.captions, size: max(9, Preferences.shared.options.captions.size * box.size.width / 440), brief: true)
                    .padding(.horizontal, 6).padding(.bottom, 6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            if session.phase == .paused { Icon.pause.image.font(.title2).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .environment(\.colorScheme, .dark)
    }
}
