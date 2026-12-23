import RadarKit
import SwiftUI
import WebKit

/// A platform's own site inside the app, with the sign-in the person made there.
struct SiteView: View {
    let platform: Platform
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var host = ""
    @State private var loading = true
    @State private var turn = 0
    @State private var back = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill").font(.caption2)
                    Text(host).font(theme.small).lineLimit(1)
                    if loading { ProgressView().controlSize(.mini) }
                }
                .foregroundStyle(theme.quiet).frame(maxWidth: .infinity, minHeight: 28).background(.bar)
                SitePage(platform: platform, url: url, turn: turn, back: back, host: $host, loading: $loading).ignoresSafeArea(edges: .bottom)
            }
            .navigationTitle(platform.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { back += 1 } label: { Icon.back.image }.accessibilityLabel("上一页")
                    Button { turn += 1 } label: { Icon.refresh.image }.accessibilityLabel("重新载入")
                }
            }
        }
        // Swiping down belongs to the page.
        .interactiveDismissDisabled()
    }
}

private struct SitePage: UIViewRepresentable {
    let platform: Platform
    let url: URL
    let turn: Int
    let back: Int
    @Binding var host: String
    @Binding var loading: Bool

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: EmbedPlayer.official(platform))
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url: url))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.turn != turn { context.coordinator.turn = turn; view.reload() }
        if context.coordinator.back != back { context.coordinator.back = back; view.goBack() }
    }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) { view.stopLoading(); view.loadHTMLString("", baseURL: nil) }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: SitePage
        var turn = 0, back = 0
        init(_ parent: SitePage) { self.parent = parent }
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, ["https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") else { return .cancel }
            // "Allow, but not in another app", as on the sign-in page.
            return WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow
        }
        /// Links that ask for a window of their own open here.
        func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { view.load(action.request); return nil }
        func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { parent.loading = true; parent.host = view.url?.host() ?? "" }
        func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) { parent.host = view.url?.host() ?? "" }
        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { parent.loading = false }
        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { parent.loading = false }
        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { parent.loading = false }
    }
}
