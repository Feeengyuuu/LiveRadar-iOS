import RadarKit
import SwiftUI
import WebKit

/// A platform's own site inside the app, with the sign-in the person made there.
struct SiteView: View {
    let platform: Platform
    let url: URL
    /// For writing in a room that already plays: the page keeps quiet, and says what it is for.
    var writing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var host = ""
    @State private var loading = true
    @State private var turn = 0
    @State private var back = 0
    /// The whole page instead of only its chat.
    @State private var whole = false
    @State private var signingIn = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill").font(.caption2)
                    Text(host).font(theme.small).lineLimit(1)
                    if loading { ProgressView().controlSize(.mini) }
                }
                .foregroundStyle(theme.quiet).frame(maxWidth: .infinity, minHeight: 28).background(.bar)
                SitePage(platform: platform, url: url, writing: writing, whole: whole, signingIn: $signingIn, turn: turn, back: back, host: $host, loading: $loading)
                    // The chat's field stands at the bottom, so there the page ends where the keyboard begins.
                    .ignoresSafeArea(writing ? .container : .all, edges: .bottom)
            }
            .navigationTitle(writing ? "在\(platform.name)官网发弹幕" : platform.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    if writing, platform.chatColumn != nil {
                        Button { whole.toggle() } label: { Image(systemName: whole ? "text.bubble" : "macwindow") }.accessibilityLabel(whole ? "只看聊天" : "整个页面")
                    }
                    Button { back += 1 } label: { Icon.back.image }.accessibilityLabel("上一页")
                    Button { turn += 1 } label: { Icon.refresh.image }.accessibilityLabel("重新载入")
                }
            }
        }
        // Swiping down belongs to the page.
        .interactiveDismissDisabled()
        .sheet(isPresented: $signingIn, onDismiss: { turn += 1 }) { SignInView(platform: platform) }
    }
}

private struct SitePage: UIViewRepresentable {
    let platform: Platform
    let url: URL
    let writing: Bool
    let whole: Bool
    @Binding var signingIn: Bool
    let turn: Int
    let back: Int
    @Binding var host: String
    @Binding var loading: Bool

    func makeUIView(context: Context) -> Frame {
        let config = writing ? EmbedPlayer.official(platform, desktop: true, quiet: true) : EmbedPlayer.official(platform)
        if writing, let column = platform.chatColumn { config.userContentController.addUserScript(WKUserScript(source: Self.alone(column), injectionTime: .atDocumentEnd, forMainFrameOnly: true)) }
        if writing { config.userContentController.add(context.coordinator, name: "radar") }
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url: url))
        return Frame(view, wide: writing && platform.chatColumn != nil)
    }
    func updateUIView(_ frame: Frame, context: Context) {
        let view = frame.page
        context.coordinator.parent = self
        if frame.whole != whole { frame.whole = whole }
        if context.coordinator.turn != turn { context.coordinator.turn = turn; view.reload() }
        if context.coordinator.back != back { context.coordinator.back = back; view.goBack() }
    }
    /// Lets the page's chat fill the screen, with the field to write in. Only what is seen changes: the page works as always.
    private static func alone(_ column: String) -> String {
        """
        (() => {
          const style = new CSSStyleSheet();
          style.replaceSync(`html.lr-chat, html.lr-chat body { overflow: hidden !important; min-width: 0 !important }
            html.lr-chat body * { visibility: hidden !important }
            html.lr-chat .lr-up { transform: none !important; filter: none !important; contain: none !important; perspective: none !important; backdrop-filter: none !important; will-change: auto !important; container-type: normal !important; clip-path: none !important; opacity: 1 !important; overflow: visible !important }
            html.lr-chat body .lr-column, html.lr-chat body .lr-column * { visibility: visible !important }
            html.lr-chat body .lr-column { position: fixed !important; inset: 0 auto 0 0 !important; width: var(--lr-width, 100vw) !important; height: 100dvh !important; max-width: none !important; max-height: none !important; margin: 0 !important; transform: none !important; z-index: 2147483000 !important }
            /* Douyu's lists of givers leave no room for the comments and the field when the keyboard is up. */
            html.lr-chat body .lr-column :is(video, .layout-Player-rank, .layout-Player-rankAll) { display: none !important }`);
          window.lrLook = () => {
            if (window.lrWidth) document.documentElement.style.setProperty("--lr-width", window.lrWidth + "px");
            if (!document.adoptedStyleSheets.includes(style)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, style];
            const column = document.querySelector("\(column)");
            if (column && !column.classList.contains("lr-column")) {
              document.querySelectorAll(".lr-up,.lr-column").forEach(e => e.classList.remove("lr-up", "lr-column"));
              column.classList.add("lr-column");
              for (let e = column.parentElement; e && e !== document.documentElement; e = e.parentElement) e.classList.add("lr-up");
            }
            document.documentElement.classList.toggle("lr-chat", !!column && !window.lrWhole);
          };
          lrLook();
          setInterval(lrLook, 500);
          // The page asks for the sign-in outside its chat, where it would not be seen. The app has a page for that.
          addEventListener("click", event => {
            const near = event.target.closest?.("a,button,span,div");
            if (!window.lrWhole && near && /^\\s*(需先)?登录/.test(near.textContent) && near.textContent.length < 30) {
              event.preventDefault();
              event.stopImmediatePropagation();
              webkit.messageHandlers.radar.postMessage("sign-in");
            }
          }, true);
          addEventListener("focusin", () => webkit.messageHandlers.radar.postMessage("field"), true);
          // Douyin holds its main program back until its own player shows a picture, which may never happen here.
          setTimeout(() => {
            try { window.__pace_load_deferred_scripts?.() } catch {}
            try { window.startHydration?.() } catch {}
          }, 300);
        })();
        """
    }
    static func dismantleUIView(_ frame: Frame, coordinator: Coordinator) { frame.page.stopLoading(); frame.page.loadHTMLString("", baseURL: nil) }

    /// Holds the page. For its chat alone the page is laid out as wide as on a computer, because on a narrow one some leave the chat away; what is wanted of it then stands at the left edge.
    final class Frame: UIView {
        let page: WKWebView
        private let wide: Bool
        var whole = false { didSet { setNeedsLayout() } }
        init(_ page: WKWebView, wide: Bool) {
            (self.page, self.wide) = (page, wide)
            super.init(frame: .zero)
            clipsToBounds = true
            addSubview(page)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layoutSubviews() {
            super.layoutSubviews()
            page.frame = CGRect(x: 0, y: 0, width: wide && !whole ? max(1180, bounds.width) : bounds.width, height: bounds.height)
            tell()
        }
        /// The system enlarges a page made for computers when a field in it is chosen, and half of the page is out of sight then.
        func settle() {
            Task { [weak page] in
                for _ in 0..<6 {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard let scroll = page?.scrollView else { return }
                    if scroll.zoomScale > scroll.minimumZoomScale * 1.02 { scroll.setZoomScale(scroll.minimumZoomScale, animated: false) }
                }
            }
        }
        func tell() { if wide { page.evaluateJavaScript("window.lrWhole = \(whole); window.lrWidth = \(Int(bounds.width)); window.lrLook && lrLook()") } }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: SitePage
        var turn = 0, back = 0
        init(_ parent: SitePage) { self.parent = parent }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            switch message.body as? String {
            case "sign-in": parent.signingIn = true
            case "field": (message.webView?.superview as? Frame)?.settle()
            default: break
            }
        }
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, ["https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") else { return .cancel }
            // "Allow, but not in another app", as on the sign-in page.
            return WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow
        }
        /// Links that ask for a window of their own open here.
        func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { view.load(action.request); return nil }
        func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { parent.loading = true; parent.host = view.url?.host() ?? "" }
        func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) { parent.host = view.url?.host() ?? ""; (view.superview as? Frame)?.tell() }
        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { parent.loading = false; (view.superview as? Frame)?.tell() }
        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { parent.loading = false }
        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { parent.loading = false }
    }
}
