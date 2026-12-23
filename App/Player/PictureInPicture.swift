import AVKit
import RadarKit

final class PictureInPicture: NSObject {
    private(set) var active = false
    var onActive: ((Bool) -> Void)?
    /// Asked when the small window's play or pause is pressed.
    var onPlay: ((Bool) -> Void)?
    var isPaused: () -> Bool = { false }
    /// Asked when the small window is expanded; the player may need to be shown again.
    var onRestore: (() -> Void)?
    var onPossible: ((Bool) -> Void)?
    private var controller: AVPictureInPictureController?
    private var watch: NSKeyValueObservation?

    static var supported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// With it, the small window shows comments and captions too, but has no pause button.
    private(set) var words: WordsWindow?
    private var layer: CALayer?
    /// The view the picture is in now. The window grows out of it.
    private weak var place: UIView?
    /// The picture is in a window of our own.
    var onHold: ((Bool) -> Void)?

    private var automatic = false

    func attach(_ surface: CALayer, automatic: Bool, words: WordsWindow? = nil) {
        guard Self.supported, !active else { return }
        self.words = words
        self.automatic = automatic
        layer = surface
        build()
    }

    /// The picture moved to another view, from the full player to the corner or back.
    func sit(in view: UIView) {
        guard place !== view else { return }
        place = view
        if words != nil, !active { build() }
    }

    private func build() {
        let source: AVPictureInPictureController.ContentSource
        if let words {
            // Only a controller made for the view it grows out of ever opens. One that is given the view later stays silent.
            guard let place else { return }
            source = .init(activeVideoCallSourceView: place, contentViewController: words)
        } else if let layer = layer as? AVSampleBufferDisplayLayer {
            source = .init(sampleBufferDisplayLayer: layer, playbackDelegate: self)
        } else if let layer = layer as? AVPlayerLayer { source = .init(playerLayer: layer) } else { return }
        let next = AVPictureInPictureController(contentSource: source)
        next.delegate = self
        next.canStartPictureInPictureAutomaticallyFromInline = automatic
        next.requiresLinearPlayback = true
        controller = next
        watch = next.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, change in
            let possible = change.newValue ?? false
            Task { @MainActor in self?.onPossible?(possible) }
        }
    }

    private func hold(_ on: Bool) {
        guard let words else { return }
        words.take(on ? layer : nil)
        onHold?(on)
    }

    func detach() {
        guard !active else { return }
        words = nil
        layer = nil
        watch = nil
        controller = nil
        onPossible?(false)
    }

    /// Closed by the app itself, because the person is back in it. That neither ends the room nor opens it.
    private(set) var returning = false
    func comeBack() {
        guard active, !returning else { return }
        returning = true
        controller?.stopPictureInPicture()
    }

    func setAutomatic(_ on: Bool) { automatic = on; controller?.canStartPictureInPictureAutomaticallyFromInline = on }
    func toggle() { active ? controller?.stopPictureInPicture() : controller?.startPictureInPicture() }
    func refresh() { controller?.invalidatePlaybackState() }
}

extension PictureInPicture: AVPictureInPictureControllerDelegate {
    /// Counts from here, because the app may reach the background before the window has finished opening.
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) { active = true; hold(true) }
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        active = true
        onActive?(true)
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        active = false
        hold(false)
        onActive?(false)
        returning = false
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) {
        print("small window:", error.localizedDescription)
        active = false
        hold(false)
        onActive?(false)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        if !returning { onRestore?() }
        done(true)
    }
}

extension PictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) { onPlay?(playing) }
    /// An endless range tells the system that this is live.
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { isPaused() }
    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}
    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval interval: CMTime, completion done: @escaping () -> Void) { done() }
}
