import AVFoundation
import RadarKit
import SwiftUI
import WebKit

/// Holds the player's layer and the danmaku above it.
struct VideoSurface: UIViewRepresentable {
    let session: WatchSession
    let surfaceID: Int
    let scale: VideoScale
    let danmaku: DanmakuOptions
    let topInset: CGFloat
    /// The stream's own size, once known.
    let shape: CGSize

    func makeUIView(context: Context) -> VideoStageView {
        let view = VideoStageView()
        // Of several rooms one is left, or another one joins: that is a new page, and the comments go on in it.
        view.canvas.before = session.canvas
        session.canvas = view.canvas
        session.onDanmaku = { [weak view] in view?.canvas.push($0) }
        session.holdDanmaku = { [weak view] in view?.canvas.hold(at: $0) }
        session.letDanmakuGo = { [weak view] in view?.canvas.letGo() }
        return view
    }
    func updateUIView(_ view: VideoStageView, context: Context) {
        if !session.lent, case .layer(let layer) = session.surface { view.show(layer); session.pip.sit(in: view) } else { view.show(nil) }
        view.scale = scale
        view.canvas.options = danmaku
        view.shape = shape
        view.topInset = topInset
    }
}

final class VideoStageView: UIView {
    let canvas = DanmakuCanvas()
    private var video: CALayer?
    var scale = VideoScale.fit { didSet { if scale != oldValue { setNeedsLayout() } } }
    var shape = CGSize.zero { didSet { if shape != oldValue { setNeedsLayout() } } }
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { inset() } } }
    /// Controls may lie above the picture, where they cover no comments.
    private func inset() { canvas.topInset = max(0, topInset - canvas.frame.minY) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        addSubview(canvas)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ next: CALayer?) {
        guard next !== video || (next != nil && next?.superlayer !== layer) else { return }
        if video?.superlayer === layer { video?.removeFromSuperlayer() }
        video = next
        if let next { layer.insertSublayer(next, at: 0) }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Comments use the full width but stay within the picture's height, off the black above and below it.
        let picture = scale == .fit && shape.width > 0 && shape.height > 0 ? AVMakeRect(aspectRatio: shape, insideRect: bounds) : frame(in: bounds)
        canvas.frame = CGRect(x: 0, y: picture.minY, width: bounds.width, height: picture.height)
        inset()
        guard let video else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.frame = frame(in: bounds)
        let gravity: AVLayerVideoGravity = switch scale { case .fit: .resizeAspect; case .fill: .resizeAspectFill; default: .resize }
        (video as? AVSampleBufferDisplayLayer)?.videoGravity = gravity
        (video as? AVPlayerLayer)?.videoGravity = gravity
        CATransaction.commit()
    }

    private func frame(in box: CGRect) -> CGRect {
        let ratio: CGFloat
        switch scale {
        case .fit, .fill, .stretch: return box
        case .wide: ratio = 16 / 9
        case .classic: ratio = 4 / 3
        case .tall: ratio = 9 / 16
        }
        return AVMakeRect(aspectRatio: CGSize(width: ratio, height: 1), insideRect: box)
    }
}

/// A platform's own player: YouTube's, which is the only one it allows, or the picture out of a platform's web page.
struct EmbedPlayer: UIViewRepresentable {
    let url: URL
    let session: WatchSession
    /// Only one place at a time can show the page.
    var mine = true

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        guard mine else { return }
        let page = session.page ?? make()
        session.page = page
        if session.pageURL != url { session.pageURL = url; load(page) }
        if page.superview !== view {
            page.frame = view.bounds
            page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(page)
        }
    }

    /// A page with the platform's own storage, and with that the person's sign-in.
    static func official(_ platform: Platform, desktop: Bool? = nil, quiet: Bool = false) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = AccountStore.webData(platform)
        // CCTV's player for computers needs MSE, which an iPhone does not have; to a phone it gives plain HLS.
        let phone = platform == .cctv && UIDevice.current.userInterfaceIdiom == .phone
        config.defaultWebpagePreferences.preferredContentMode = (desktop ?? platform.signIn.desktop) && !phone ? .desktop : .mobile
        if quiet || WatchSession.silent { config.userContentController.addUserScript(WKUserScript(source: "setInterval(() => document.querySelectorAll('video,audio').forEach(v => v.muted = true), 200)", injectionTime: .atDocumentStart, forMainFrameOnly: false)) }
        return config
    }

    /// Lays the page's picture over everything else in it. When the picture stops or never comes, the page is shown as it is, because then it has something to say.
    private static let fill = """
    (() => {
      // A sheet of this kind is not subject to the page's own rules about styles.
      const style = new CSSStyleSheet();
      style.replaceSync(`html.lr-on, html.lr-on body { overflow: hidden !important; background: #000 !important }
        html.lr-on body * { visibility: hidden !important }
        html.lr-on .lr-up { transform: none !important; filter: none !important; contain: none !important; perspective: none !important; backdrop-filter: none !important; will-change: auto !important; opacity: 1 !important; z-index: 2147483647 !important;
          overflow: visible !important; clip: auto !important; clip-path: none !important; mask: none !important; border-radius: 0 !important; container-type: normal !important }
        html.lr-wait, html.lr-wait body { background: #000 !important }
        html.lr-wait body, html.lr-wait body * { visibility: hidden !important }
        html.lr-on body video.lr-top { visibility: visible !important; position: fixed !important; inset: 0 !important; width: 100vw !important; height: 100vh !important; max-width: none !important; max-height: none !important; margin: 0 !important; transform: none !important; object-fit: contain !important; background: #000 !important; z-index: 2147483647 !important }`);
      // Until the picture comes there is nothing to look at but the page building itself. After a while it is shown, because it may be waiting for the person.
      let top = null, last = 0, still = 0, waited = 0;
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, style];
      document.documentElement.classList.add("lr-wait");
      setInterval(() => {
        if (!document.adoptedStyleSheets.includes(style)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, style];
        const found = [...document.querySelectorAll("video")].filter(v => v.readyState > 1 && v.videoWidth).sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0];
        if (found && found !== top) {
          document.querySelectorAll(".lr-up,.lr-top").forEach(e => e.classList.remove("lr-up", "lr-top"));
          top = found; last = 0; still = 0;
          top.classList.add("lr-top");
          top.setAttribute("playsinline", "");
          for (let e = top.parentElement; e && e !== document.documentElement; e = e.parentElement) e.classList.add("lr-up");
          if (top.paused) top.play().catch(() => {});
        }
        document.documentElement.classList.toggle("lr-wait", !top && ++waited < 30);
        if (!top) return;
        // Pages that draw themselves again drop these marks.
        if (!top.classList.contains("lr-top")) { top = null; return; }
        still = top.isConnected && top.currentTime !== last ? 0 : still + 1;
        last = top.currentTime;
        document.documentElement.classList.toggle("lr-on", still < 10);
      }, 500);
    })();
    """

    private func make() -> WKWebView {
        if session.key.platform.isOfficialPage {
            let config = Self.official(session.key.platform)
            config.userContentController.addUserScript(WKUserScript(source: Self.fill, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            let view = WKWebView(frame: .zero, configuration: config)
            view.scrollView.contentInsetAdjustmentBehavior = .never
            view.isOpaque = false
            view.backgroundColor = .black
            return view
        }
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // Shared with the sign-in page, so that the player knows the account.
        config.websiteDataStore = AccountStore.webData(.youtube)
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        return view
    }

    private func load(_ view: WKWebView) {
        if session.key.platform.isOfficialPage {
            view.load(URLRequest(url: url))
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "pages") {
                Task {
                    for _ in 0..<5 {
                        try? await Task.sleep(for: .seconds(4))
                        print("page", (try? await view.evaluateJavaScript("""
                        JSON.stringify({at: location.href.slice(0, 80), html: document.documentElement.className, sheets: document.adoptedStyleSheets?.length, up: document.querySelectorAll('.lr-up').length,
                          size: [innerWidth, innerHeight], v: [...document.querySelectorAll('video')].map(v => { const c = getComputedStyle(v), r = v.getBoundingClientRect(); return [v.className.slice(-40), c.position, r.x, r.y, r.width, r.height, v.currentTime, v.readyState, v.videoWidth, v.paused, v.error?.message] })})
                        """)) ?? "-")
                    }
                }
            }
            #endif
            return
        }
        // Inside another page the player cannot see the account, so signed in it is the page itself.
        var direct = AccountStore.shared.accounts[.youtube] != nil
        #if DEBUG
        direct = direct || UserDefaults.standard.bool(forKey: "direct")
        #endif
        if direct, let address = URL(string: url.absoluteString + (WatchSession.silent ? "&mute=1" : "")) {
            var request = URLRequest(url: address)
            request.setValue("https://liveradar.pages.dev/", forHTTPHeaderField: "Referer")
            view.load(request)
            return
        }
        let page = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;background:#000;height:100%}iframe{border:0;width:100%;height:100%}</style>
        <iframe src="\(url.absoluteString)\(WatchSession.silent ? "&mute=1" : "")" allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>
        """
        view.loadHTMLString(page, baseURL: URL(string: "https://liveradar.pages.dev/"))
    }
}
