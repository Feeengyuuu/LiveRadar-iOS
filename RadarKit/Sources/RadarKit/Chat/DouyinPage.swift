import Foundation
import WebKit
#if canImport(UIKit)
import UIKit
#endif

/// Douyin's own page opens the chat connection. This only reads along with what the page receives.
@MainActor final class DouyinPage: NSObject, WKScriptMessageHandler {
    enum Note: Sendable { case open, closed, data([UInt8]), list([UInt8]) }

    nonisolated static func chat(_ id: String) -> AsyncStream<ChatEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(2000)) { output in
            let task = Task { @MainActor in
                var wait = 2, empty = 0, ever = false
                while !Task.isCancelled {
                    // Without a window on screen the page would never get anything.
                    if await inFront() { wait = 2 }
                    if Task.isCancelled { break }
                    let began = ContinuousClock.now
                    let reason = await follow(id, Accounts.current(.douyin), output)
                    if Task.isCancelled { break }
                    if reason == nil { ever = true }
                    // Only a page that did load and was in sight says anything about the sign-in.
                    if reason != nil, reason != unloaded, !away { empty += 1 }
                    if !ever, empty == (Accounts.current(.douyin) == nil ? 1 : 3) { output.yield(.unavailable(reason ?? "")); break }
                    if ContinuousClock.now - began > .seconds(120) { wait = 2 }
                    output.yield(.waiting(seconds: wait, reason: reason ?? "抖音弹幕中断"))
                    try? await Task.sleep(for: .seconds(wait))
                    wait = min(60, wait * 2)
                }
                output.finish()
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    private static let unloaded = "抖音页面没有打开"
    /// Whether the app was out of sight during the last attempt.
    private static var away = false
    private static var active: Bool {
        #if canImport(UIKit)
        UIApplication.shared.applicationState == .active
        #else
        true
        #endif
    }
    /// Waits until the app is in front, and says whether it had to.
    private static func inFront() async -> Bool {
        var waited = false
        while !active, !Task.isCancelled { waited = true; try? await Task.sleep(for: .milliseconds(500)) }
        return waited
    }

    /// Opens the page once and reads until it falls silent. Returns what was wrong if nothing ever came.
    private static func follow(_ id: String, _ account: Account?, _ output: AsyncStream<ChatEvent>.Continuation) async -> String? {
        guard let safe = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics), let url = URL(string: "https://live.douyin.com/\(safe)") else { return "房间号不对" }
        let (notes, feed) = AsyncStream.makeStream(of: Note.self, bufferingPolicy: .bufferingNewest(500))
        let page = DouyinPage(feed), book = await EmoteShelf.open { (await EmoteBook.shared.douyinBook(), true) }
        let heard = Stamp()
        away = false
        await page.open(url, account)
        defer { page.close() }
        let watch = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if !active { away = true }
                if heard.age > 45 { feed.finish(); return }
            }
        }
        defer { watch.cancel() }
        var seen = Set<String>(), order = [String](), any = false, refused = 0
        await withTaskCancellationHandler {
            for await note in notes {
                let messages: [ChatMessage]
                switch note {
                case .open: SocketChat.trace?("socket open"); continue
                case .closed: SocketChat.trace?("socket closed"); continue
                case .data(let bytes): messages = (try? DouyinChat.read(bytes, book.book)) ?? []; SocketChat.trace?("socket \(bytes.count) bytes, \(messages.count) comments"); heard.touch()
                case .list(let bytes):
                    // A refusal is an empty JSON list in place of the packet that was asked for.
                    guard bytes.first != UInt8(ascii: "{") else {
                        SocketChat.trace?("empty answer")
                        refused += 1
                        if !any, refused == 2 { feed.finish() }
                        continue
                    }
                    messages = (try? DouyinChat.list(bytes, book.book)) ?? []; SocketChat.trace?("list \(bytes.count) bytes, \(messages.count) comments"); heard.touch()
                }
                if !any { any = true; output.yield(.connected) }
                for message in messages where seen.insert(message.id).inserted {
                    output.yield(.message(message))
                    order.append(message.id)
                    if order.count > 600 { seen.subtract(order.prefix(200)); order.removeFirst(200) }
                }
            }
        } onCancel: { feed.finish() }
        if any { return nil }
        let title = page.view?.title ?? ""
        SocketChat.trace?("no connection; title \(title); at \(page.view?.url?.host() ?? "-")")
        if title.isEmpty { return unloaded }
        return title.contains("验证") ? "抖音要求人工验证，请在设置里重新登录抖音" : account == nil ? "抖音没有给游客弹幕，可以在设置里登录抖音" : "抖音没有给出弹幕，登录可能已失效"
    }

    private let feed: AsyncStream<Note>.Continuation
    private var view: WKWebView?

    private init(_ feed: AsyncStream<Note>.Continuation) { self.feed = feed }

    private func open(_ url: URL, _ account: Account?) async {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        // As a visitor, or with the person's own sign-in. A fresh store each time, forgotten when the room is closed.
        config.websiteDataStore = .nonPersistent()
        for (name, value) in account?.cookies ?? [:] {
            if let cookie = HTTPCookie(properties: [.name: name, .value: value, .domain: ".douyin.com", .path: "/", .secure: true]) { await config.websiteDataStore.httpCookieStore.setCookie(cookie) }
        }
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.userContentController.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(self, name: "radar")
        // The app already plays the stream itself, so the page need not load it a second time.
        let rules = #"[{"trigger":{"url-filter":".*","resource-type":["media"]},"action":{"type":"block"}},{"trigger":{"url-filter":"\\.flv"},"action":{"type":"block"}},{"trigger":{"url-filter":"\\.m3u8"},"action":{"type":"block"}}]"#
        if let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "douyin-chat", encodedContentRuleList: rules) { config.userContentController.add(list) }
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1100, height: 700), configuration: config)
        #if canImport(UIKit)
        // Behind everything else. A page outside the window is slowed down by the system.
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        (scene?.keyWindow ?? scene?.windows.first)?.insertSubview(view, at: 0)
        #endif
        self.view = view
        view.load(URLRequest(url: url))
    }

    private func close() {
        guard let view else { return }
        view.stopLoading()
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.loadHTMLString("", baseURL: nil)
        #if canImport(UIKit)
        view.removeFromSuperview()
        #endif
        self.view = nil
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.securityOrigin.host.hasSuffix("douyin.com"), let text = message.body as? String else { return }
        switch text {
        case "open": feed.yield(.open)
        case "closed": feed.yield(.closed)
        default:
            guard let data = Data(base64Encoded: String(text.dropFirst())) else { return }
            feed.yield(text.first == "f" ? .list([UInt8](data)) : .data([UInt8](data)))
        }
    }

    private static let script = """
    (() => {
      const say = text => { try { webkit.messageHandlers.radar.postMessage(text) } catch {} };
      const pass = (kind, data) => {
        const bytes = new Uint8Array(data); let text = "";
        for (let at = 0; at < bytes.length; at += 32768) text += String.fromCharCode.apply(null, bytes.subarray(at, at + 32768));
        say(kind + btoa(text));
      };
      // The page holds its main program back until its own player shows a picture. Here it has none to show.
      addEventListener("DOMContentLoaded", () => setTimeout(() => {
        try { window.__pace_load_deferred_scripts?.() } catch {}
        try { window.startHydration?.() } catch {}
      }, 300));
      const Base = window.WebSocket;
      window.WebSocket = class WebSocket extends Base {
        constructor(...all) {
          super(...all);
          if (!String(all[0]).includes("/webcast/im/")) return;
          this.addEventListener("open", () => say("open"));
          this.addEventListener("close", () => say("closed"));
          this.addEventListener("message", event => {
            if (event.data instanceof ArrayBuffer) pass("s", event.data);
            else if (event.data instanceof Blob) event.data.arrayBuffer().then(data => pass("s", data));
          });
        }
      };
      // The first comments, and all of them where the page does without a socket, come as plain answers.
      const ours = url => String(url).includes("/webcast/im/fetch");
      const open = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (method, url, ...rest) {
        if (ours(url)) this.addEventListener("load", () => {
          if (this.response instanceof ArrayBuffer) pass("f", this.response);
          else if (this.response instanceof Blob) this.response.arrayBuffer().then(data => pass("f", data));
        });
        return open.call(this, method, url, ...rest);
      };
      const load = window.fetch;
      window.fetch = async function (...all) {
        const answer = await load.apply(this, all);
        if (ours(all[0]?.url ?? all[0])) answer.clone().arrayBuffer().then(data => pass("f", data)).catch(() => {});
        return answer;
      };
    })();
    """
}

/// What Douyin's chat packets hold.
enum DouyinChat {
    static func read(_ bytes: [UInt8], _ book: [String: URL] = [:]) throws -> [ChatMessage] {
        let frame = try Proto(bytes)
        guard frame.text(7) == "msg" else { return [] }
        return try list(frame.bytes(8), book)
    }

    static func list(_ packed: [UInt8], _ book: [String: URL] = [:]) throws -> [ChatMessage] {
        let body = packed.starts(with: [0x1F, 0x8B]) ? try Unpack.gzip(packed) : packed
        return (try Proto(body).pieces[1] ?? []).compactMap { try? message(try Proto($0), book) }
    }

    private static func message(_ outer: Proto, _ book: [String: URL]) throws -> ChatMessage? {
        let id = "douyin-\(outer.numbers[3] ?? 0)"
        switch outer.text(1) {
        case "WebcastChatMessage":
            let body = try Proto(outer.bytes(2)), user = try Proto(body.bytes(2)), words = body.text(3)
            return words.isEmpty ? nil : ChatMessage(id: id, user: user.text(3), parts: EmoteText.brackets(words, book: book), badges: badges(user))
        case "WebcastEmojiChatMessage":
            let body = try Proto(outer.bytes(2)), user = try Proto(body.bytes(2)), words = body.text(5)
            // A sticker of its own; its picture lies somewhere inside.
            if let url = picture(body.bytes(4)) { return ChatMessage(id: id, user: user.text(3), parts: [.emote(name: words.isEmpty ? "[表情]" : words, url: url)], badges: badges(user)) }
            return words.isEmpty ? nil : ChatMessage(id: id, user: user.text(3), parts: EmoteText.brackets(words, book: book), badges: badges(user))
        case "WebcastGiftMessage":
            let body = try Proto(outer.bytes(2)), user = try Proto(body.bytes(7)), gift = try Proto(body.bytes(15)), name = gift.text(16)
            guard !name.isEmpty else { return nil }
            func number(_ field: Int) -> Int { max(1, Int(clamping: body.numbers[field] ?? 1)) }
            var tribute = Tribute(.gift, name: name)
            // Given `group` at a time, for the `repeat`th time in a row.
            tribute.count = number(4) * number(5)
            tribute.running = true
            // Ten coins to the yuan.
            tribute.yuan = gift.numbers[12].map { Double($0) / 10 * Double(tribute.count) }
            tribute.picture = picture(gift.bytes(1))
            tribute.avatar = picture(user.bytes(9))
            tribute.combo = "\(user.text(3))-\(name)-\(body.numbers[11] ?? 0)"
            return ChatMessage(id: id, kind: .gift, user: user.text(3), parts: [.text("送出 \(number(4)) 个\(name)")], badges: badges(user), tribute: tribute)
        default: return nil
        }
    }

    /// The fan club's name and level.
    private static func badges(_ user: Proto) -> [ChatBadge] {
        guard let club = try? Proto(user.bytes(24)), let data = try? Proto(club.bytes(1)), let level = data.numbers[2], level > 0, level < 1000, !data.text(1).isEmpty else { return [] }
        return [ChatBadge(.fan, data.text(1), level: Int(level))]
    }

    private static func picture(_ bytes: [UInt8], depth: Int = 0) -> URL? {
        if bytes.starts(with: Array("https://".utf8)) { return URL(string: String(decoding: bytes, as: UTF8.self)) }
        guard depth < 7, bytes.count > 8, let inside = try? Proto(bytes) else { return nil }
        for field in inside.pieces.keys.sorted() { for piece in inside.pieces[field]! { if let url = picture(piece, depth: depth + 1) { return url } } }
        return nil
    }
}
