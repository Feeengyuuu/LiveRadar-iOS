import RadarKit
import SwiftUI
import WebKit

struct AccountsView: View {
    @Environment(\.theme) private var theme
    private let store = AccountStore.shared
    @State private var signingIn: Platform?
    @State private var leaving: Platform?
    @State private var busy: Platform?
    @State private var note: String?
    @State private var pasting = false
    @State private var visiting: Platform?

    var body: some View {
        List {
            Section {
                Button("粘贴登录凭证") { pasting = true }
            } footer: { Text("已经在别的 App 里登录过，并且能复制或导出登录凭证时用这个。") }
            Section("国内平台") { ForEach(Platform.allCases.filter(\.isChinese)) { row($0) } }
            Section {
                ForEach(Platform.allCases.filter { !$0.isChinese }) { row($0) }
            } header: { Text("海外平台") } footer: {
                Text("你在平台自己的页面里登录，LiveRadar 看不到密码。登录状态只存在这台设备的钥匙串里，不会同步或备份，也只会发给对应的平台。")
            }
        }
        .navigationTitle("平台账号").navigationBarTitleDisplayMode(.inline)
        .task { await store.adopt(); await store.check() }
        .sheet(item: $signingIn, onDismiss: { Task { await store.adopt() } }) { SignInView(platform: $0) }
        .sheet(isPresented: $pasting) { PasteSignInView() }
        .fullScreenCover(item: $visiting) { SiteView(platform: $0, url: $0.home) }
        .confirmationDialog("退出\(leaving?.name ?? "")？", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { if let leaving { Task { await store.signOut(leaving) } } }
        }
        .alert(note ?? "", isPresented: Binding { note != nil } set: { if !$0 { note = nil } }) { Button("好") {} }
    }

    private func row(_ platform: Platform) -> some View {
        let account = store.accounts[platform], old = store.expired.contains(platform)
        return HStack(spacing: 12) {
            if let account, account.avatar != nil { Face(url: account.avatar, name: account.name, size: 38).overlay(alignment: .bottomTrailing) { PlatformMark(platform: platform, height: 17, edged: true).offset(x: 3, y: 2) } } else {
                PlatformLogo(platform, size: 38)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(platform.name).font(theme.body.weight(.semibold))
                Text(old ? "登录已失效，请重新登录" : account.map { $0.name.isEmpty ? "已登录" : $0.name } ?? platform.signInBenefit)
                    .font(theme.small).foregroundStyle(old ? theme.live : theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if account == nil || old, platform.isOfficialPage || !platform.hasRooms {
                Button { visiting = platform } label: { Icon.site.image.frame(width: 40, height: 44).contentShape(.rect) }.buttonStyle(.borderless).accessibilityLabel("打开\(platform.name)官网")
            }
            if busy == platform { ProgressView() } else if account == nil || old {
                Button("登录") { signingIn = platform }.buttonStyle(.bordered).buttonBorderShape(.capsule).accessibilityLabel("登录\(platform.name)")
            } else {
                Menu {
                    if platform.canImport { Button("导入关注的主播", systemImage: Icon.download.rawValue) { importFollows(platform) } }
                    Button("打开官网", systemImage: Icon.site.rawValue) { visiting = platform }
                    Button("退出登录", systemImage: Icon.close.rawValue, role: .destructive) { leaving = platform }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }
                .accessibilityLabel("\(platform.name)账号选项")
            }
        }
        .padding(.vertical, 3)
    }

    private func importFollows(_ platform: Platform) {
        busy = platform
        Task {
            defer { busy = nil }
            do {
                let list = try await AccountService.follows(platform), added = RoomStore.shared.merge(list)
                note = "\(platform.name)关注了 \(list.count) 位，新增 \(added) 位"
                if added > 0 { await RoomStore.shared.refresh() }
            } catch { note = error.localizedDescription }
        }
    }
}

struct SignInView: View {
    let platform: Platform
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var host = ""
    @State private var loading = true
    @State private var checking = false
    @State private var problem: String?
    @State private var reload = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // The address is shown so that it is clear whose page is asking for the password.
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill").font(.caption2)
                    Text(host).font(theme.small).lineLimit(1)
                    if loading { ProgressView().controlSize(.mini) }
                }
                .foregroundStyle(theme.quiet).frame(maxWidth: .infinity, minHeight: 28).background(.bar)
                if !platform.isChinese {
                    Text("Google 可能不允许在 App 里登录。\(platform == .youtube ? "" : "遇到时请改用\(platform.name)自己的账号和密码。")").font(theme.small).foregroundStyle(theme.quiet)
                        .multilineTextAlignment(.center).padding(.horizontal, 12).padding(.bottom, 6).frame(maxWidth: .infinity).background(.bar)
                }
                SignInWeb(platform: platform, reload: reload, host: $host, loading: $loading) { cookies in finish(cookies) }
                    .ignoresSafeArea(edges: platform.signIn.proof.isEmpty ? [] : .bottom)
                if platform.signIn.proof.isEmpty {
                    // Nothing here says for certain that it worked. The page keeps the sign-in itself.
                    VStack(spacing: 6) {
                        Text("在上面的网页里登录好以后，点这里。").font(theme.small).foregroundStyle(theme.quiet)
                        Button { finish([:]) } label: { Text("我已登录").frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(theme.accent)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
                }
            }
                .overlay { if checking { ProgressView("正在确认登录").padding(20).background(.regularMaterial, in: .rect(cornerRadius: theme.cardRadius)) } }
                .navigationTitle("登录\(platform.name)").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { Button { reload += 1 } label: { Icon.refresh.image }.accessibilityLabel("重新载入") }
                }
        }
        .interactiveDismissDisabled()
        .alert(problem ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("好") {} }
    }

    private func finish(_ cookies: [String: String]) {
        guard !checking else { return }
        checking = true
        Task {
            defer { checking = false }
            do {
                try await AccountStore.shared.add(Account(platform, cookies: cookies))
                dismiss()
            } catch { problem = "登录没有完成：\(error.localizedDescription)。可以点右上角重新载入再试一次。" }
        }
    }
}

private struct SignInWeb: UIViewRepresentable {
    let platform: Platform
    let reload: Int
    @Binding var host: String
    @Binding var loading: Bool
    let done: ([String: String]) -> Void

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = AccountStore.webData(platform)
        config.defaultWebpagePreferences.preferredContentMode = platform.signIn.desktop ? .desktop : .mobile
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        context.coordinator.watch(view)
        context.coordinator.begin(view)
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.seen != reload { context.coordinator.seen = reload; context.coordinator.tried = nil; context.coordinator.begin(view) }
    }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: SignInWeb
        var seen = 0
        /// The sign-in last handed over, so that one that failed is not offered every second.
        var tried: String?
        private var opened = false
        private weak var popup: WKWebView?

        func begin(_ view: WKWebView) {
            popup?.removeFromSuperview()
            opened = false
            carried = nil
            // This site leaves its sign-in button out of narrow pages, so the page starts wide and out of sight.
            if parent.platform.signIn.button != nil { view.pageZoom = 0.36; view.alpha = 0 }
            view.load(URLRequest(url: parent.platform.signIn.url))
        }
        func webViewWebContentProcessDidTerminate(_ view: WKWebView) { if view === popup { view.removeFromSuperview() } else { begin(view) } }
        private var ticker: Task<Void, Never>?
        init(_ parent: SignInWeb) {
            self.parent = parent
            // After a sign-in ran out, its cookies are still in the page's storage.
            let old = AccountStore.shared.accounts[parent.platform]?.cookies ?? [:]
            let mark = parent.platform.signIn.proof.compactMap { old[$0] }.joined()
            tried = mark.isEmpty ? nil : mark
        }

        /// Many of these pages sign in without loading a new page, so the cookies are looked at regularly.
        func watch(_ view: WKWebView) {
            ticker = Task { [weak self, weak view] in
                while !Task.isCancelled, let view {
                    await self?.look(view)
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
        func stop() { ticker?.cancel() }

        /// Seconds for which the page has looked signed in without the last proof.
        private var waiting = 0

        private func look(_ view: WKWebView) async {
            guard !parent.platform.signIn.proof.isEmpty else { return }
            let page = parent.platform.signIn, found = await AccountStore.cookies(parent.platform, in: view.configuration.websiteDataStore)
            if !page.proof.allSatisfy({ found[$0] != nil }) {
                guard let step = page.handover, let first = page.proof.first, found[first] != nil, let host = view.url?.host(),
                      page.sites.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { waiting = 0; return }
                waiting += 1
                if waiting == 4 { view.load(URLRequest(url: step)) }
                // The person is signed in there all the same.
                guard waiting > 14 else { return }
            }
            let mark = page.proof.compactMap { found[$0] }.joined()
            guard mark != tried else { return }
            tried = mark
            parent.done(found)
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // Pages that try to open the platform's own app would leave the sign-in behind.
            guard let url = action.request.url, ["https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") else { return .cancel }
            // An installed app also takes ordinary links to its site, which happens at the last step, before the sign-in is complete.
            // The system never does that with a page that this app asks for itself.
            if action.targetFrame?.isMainFrame == true, (action.request.httpMethod ?? "GET") == "GET", let host = url.host(), host != view.url?.host(), carried != url,
               parent.platform.signIn.sites.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                carried = url
                view.load(action.request)
                return .cancel
            }
            // "Allow, but not in another app", for every other step. WebKit has no public name for it.
            return WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow
        }
        /// The page last asked for in place of a link, so that it is not asked for again.
        private var carried: URL?
        func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            // Signing in through another service opens a window that reports back to this page, so both have to stay.
            guard popup == nil, view.superview != nil else { view.load(action.request); return nil }
            let window = WKWebView(frame: view.bounds, configuration: configuration)
            window.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.navigationDelegate = self
            window.uiDelegate = self
            view.addSubview(window)
            popup = window
            return window
        }
        func webViewDidClose(_ view: WKWebView) {
            guard view === popup else { return }
            parent.host = (view.superview as? WKWebView)?.url?.host() ?? parent.host
            view.removeFromSuperview()
        }
        func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { parent.loading = true; parent.host = view.url?.host() ?? "" }
        func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) { parent.host = view.url?.host() ?? "" }
        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            guard view !== popup, let button = parent.platform.signIn.button, !opened else { parent.loading = false; return }
            opened = true
            Task { [weak self, weak view] in
                defer {
                    view?.pageZoom = 1
                    UIView.animate(withDuration: 0.2) { view?.alpha = 1 }
                    self?.parent.loading = false
                }
                // The page draws its buttons a little after it has loaded.
                for _ in 0..<12 {
                    try? await Task.sleep(for: .milliseconds(700))
                    guard let view else { return }
                    let found = try? await view.evaluateJavaScript("(() => { if (document.querySelector('input[type=password]')) return true; const b = [...document.querySelectorAll('\(button)')].find(b => b.getClientRects().length); if (b) b.click(); return false })()") as? Bool
                    if found == true { return }
                }
            }
        }
        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { parent.loading = false; view.alpha = 1 }
        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { parent.loading = false; view.alpha = 1 }
    }
}

/// The line for talking in the room.
struct Composer: View {
    @Environment(\.theme) private var theme
    @Bindable var session: WatchSession
    @Binding var signingIn: Platform?
    /// The keyboard belongs to this field.
    @Binding var writing: Bool
    private let accounts = AccountStore.shared
    @State private var sending = false
    @State private var problem: String?
    @State private var sent = 0
    @FocusState private var typing: Bool
    /// `-typing YES` shows the field without an account, so checks can open the keyboard.
    private static var trial: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "typing")
        #else
        false
        #endif
    }

    /// Whether the platform's page can be opened for writing. A page that is shown in full can ask for the sign-in itself.
    static func onSite(_ platform: Platform) -> Bool { platform.chatColumn == nil || ready(platform) }
    static func ready(_ platform: Platform) -> Bool { trial || AccountStore.shared.accounts[platform] != nil && !AccountStore.shared.expired.contains(platform) }

    var body: some View {
        let platform = session.key.platform, ready = Self.ready(platform)
        if platform.writesOnSite {
            Button { if Self.onSite(platform) { session.desk.visiting = true } else { signingIn = platform } } label: {
                Label(Self.onSite(platform) ? "去\(platform.name)官网发弹幕" : "登录\(platform.name)后发弹幕", systemImage: Icon.site.rawValue).font(theme.body).foregroundStyle(theme.quiet).frame(maxWidth: .infinity, minHeight: 40).background(.fill.tertiary, in: .capsule)
            }
            .buttonStyle(PressStyle()).padding(.horizontal, 12).padding(.vertical, 7)
        } else if platform.canSend {
            VStack(alignment: .leading, spacing: 4) {
                if let problem { Text(problem).font(theme.small).foregroundStyle(theme.live).padding(.horizontal, 6) }
                if ready {
                    HStack(spacing: 8) {
                        TextField("发弹幕", text: $session.draft).focused($typing).submitLabel(.send).onSubmit(send)
                            .padding(.horizontal, 14).frame(minHeight: 40).background(.fill.tertiary, in: .capsule)
                        if !session.draft.isEmpty {
                            Button(action: send) {
                                Group { if sending { ProgressView() } else { Image(systemName: "arrow.up").fontWeight(.bold) } }
                                    .frame(width: 40, height: 40).foregroundStyle(theme.onAccent).background(theme.accent, in: .circle)
                            }
                            .buttonStyle(PressStyle()).disabled(sending).accessibilityLabel("发送").transition(.scale.combined(with: .opacity))
                        }
                    }
                    .animation(.snappy(duration: 0.2), value: session.draft.isEmpty)
                } else {
                    Button { signingIn = platform } label: {
                        Text("登录\(platform.name)后发弹幕").font(theme.body).foregroundStyle(theme.quiet).frame(maxWidth: .infinity, minHeight: 40).background(.fill.tertiary, in: .capsule)
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .sensoryFeedback(.success, trigger: sent)
            .onChange(of: session.draft) { problem = nil }
            .onChange(of: session.desk.typing, initial: true) { if session.desk.typing { session.desk.typing = false; typing = true } }
            .onChange(of: typing) { writing = typing }
        }
    }

    private func send() {
        let words = session.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            do {
                try await AccountService.send(words, to: session.key)
                // Kept when it fails, so nothing has to be typed twice.
                session.draft = ""
                sent += 1
            } catch {
                problem = error.localizedDescription
                // Back to the words, to change them or try again.
                typing = true
            }
        }
    }
}
