import RadarKit
import SwiftUI
@preconcurrency import Translation

/// What can be done with a comment, whether it is flying or stands in the chat.
enum ChatDeed: String, CaseIterable, Identifiable {
    case again = "跟发", reply = "回复", translate = "翻译", history = "TA 的发言", copy = "复制", word = "屏蔽词", person = "屏蔽此人", settings = "弹幕设置"
    var id: Self { self }
    var icon: String {
        switch self {
        case .again: "plus.bubble"
        case .reply: "arrowshape.turn.up.left"
        case .translate: "translate"
        case .history: "text.bubble"
        case .copy: "doc.on.doc"
        case .word: "character.cursor.ibeam"
        case .person: "person.slash"
        case .settings: Icon.danmakuSettings.rawValue
        }
    }

    static func all(_ message: ChatMessage, on platform: Platform) -> [ChatDeed] {
        // Bilibili shows guests only "路***", which stands for many people at once.
        let known = !message.user.isEmpty && !message.user.contains("***"), said = !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return allCases.filter {
            switch $0 {
            case .again: platform.canSend && said
            case .reply: platform.canSend && known
            case .history, .person: known
            case .translate, .copy, .word: said
            case .settings: true
            }
        }
    }
}

/// Carries out what was chosen for a comment in one room.
@Observable final class ChatDesk {
    struct Note: Equatable {
        let id = UUID()
        let text: String
        var undo: String?
    }
    @ObservationIgnored weak var session: WatchSession?
    var translating = false
    private(set) var foreign = ""
    var person: ChatMessage?
    var wording = false
    var word = ""
    var signIn: Platform?
    var settings = false
    /// The platform's own page is to be opened, to write there.
    var visiting = false
    /// Someone wants to write: the field takes the keyboard as soon as it is there.
    var typing = false
    private(set) var note: Note?
    @ObservationIgnored private var sending = false

    func carry(out deed: ChatDeed, _ message: ChatMessage) {
        guard let session else { return }
        let platform = session.key.platform, text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ready = Composer.ready(platform)
        switch deed {
        case .again:
            guard ready else { signIn = platform; return }
            guard !sending else { return }
            sending = true
            Task {
                defer { sending = false }
                do { try await AccountService.send(text, to: session.key); say("已发送") } catch { say(error.localizedDescription) }
            }
        case .reply:
            let name = "@\(message.user) "
            if !session.draft.hasPrefix(name) { session.draft = name + session.draft }
            if ready { typing = true } else { signIn = platform }
        case .translate: foreign = text; translating = true
        case .history: person = message
        case .copy: UIPasteboard.general.string = text; say("已复制")
        case .word: word = text; wording = true
        case .person:
            let name = Self.name(message.user, platform)
            if !Preferences.shared.options.danmaku.people.contains(name) { Preferences.shared.options.danmaku.people.append(name) }
            session.forget(message.user)
            say("已屏蔽 \(message.user)", undo: name)
        case .settings: settings = true
        }
    }

    static func name(_ user: String, _ platform: Platform) -> String { "\(platform.rawValue)|\(user)" }

    func blockWord() {
        let text = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !Preferences.shared.options.danmaku.words.contains(text) { Preferences.shared.options.danmaku.words.append(text) }
        say("不再显示含“\(text.prefix(12))\(text.count > 12 ? "…" : "")”的弹幕")
    }

    func undo() {
        guard let name = note?.undo else { return }
        Preferences.shared.options.danmaku.people.removeAll { $0 == name }
        say("已取消屏蔽")
    }

    private func say(_ text: String, undo: String? = nil) {
        let next = Note(text: text, undo: undo)
        note = next
        var time = undo == nil ? 2.0 : 4.0
        #if DEBUG
        // A check needs longer to look.
        if UserDefaults.standard.bool(forKey: "hold") { time = 9 }
        #endif
        Task { try? await Task.sleep(for: .seconds(time)); if note == next { note = nil } }
    }
}

/// A flying comment that was touched, and where it stands on the screen.
struct Touched: Equatable { let message: ChatMessage, frame: CGRect }

/// The choices beside a comment that was touched. Touching anything else lets it fly on.
struct ChatMenu: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    let touched: Touched, platform: Platform, edges: EdgeInsets
    let choose: (ChatDeed) -> Void, close: () -> Void
    @State private var size = CGSize(width: 312, height: 172)

    var body: some View {
        GeometryReader { box in
            let home = box.frame(in: .global), seen = touched.frame.offsetBy(dx: -home.minX, dy: -home.minY).intersection(CGRect(origin: .zero, size: box.size))
            let left = edges.leading + 10, right = max(left, box.size.width - edges.trailing - 10 - size.width)
            let below = seen.maxY + 12 + size.height < box.size.height - edges.bottom
            let x = min(right, max(left, seen.midX - size.width / 2)), y = below ? seen.maxY + 12 : max(edges.top + 6, seen.minY - 12 - size.height)
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(.rect).onTapGesture(perform: close).accessibilityLabel("关闭菜单").accessibilityAddTraits(.isButton)
                card.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .offset(x: x, y: y)
                    .transition(still ? .opacity : .scale(scale: 0.86, anchor: below ? .top : .bottom).combined(with: .opacity))
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PlatformMark(platform: platform, height: 19, night: true)
                Text(touched.message.user.isEmpty ? "观众" : touched.message.user).font(theme.heading).lineLimit(1)
            }
            .padding(.horizontal, 6).accessibilityElement(children: .combine).accessibilityLabel("\(platform.name)，\(touched.message.user)")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(70), spacing: 4), count: 4), spacing: 4) {
                ForEach(ChatDeed.all(touched.message, on: platform)) { deed in
                    Button { choose(deed) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: deed.icon).font(.system(size: 20, weight: .medium)).frame(height: 24)
                            Text(deed.rawValue).font(theme.small).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(width: 70, height: 58).contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .foregroundStyle(.white).padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 8).frame(width: 312)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 22)).background(.black.opacity(0.35), in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.14)) }
        .shadow(color: .black.opacity(0.4), radius: 18, y: 6)
        .environment(\.colorScheme, .dark).accessibilityElement(children: .contain).accessibilityIdentifier("弹幕菜单")
    }
}

extension View {
    /// The sheets and words that follow a choice.
    func chatDesk(_ desk: ChatDesk, _ session: WatchSession, bottom: CGFloat) -> some View { modifier(DeskLayer(desk: desk, session: session, bottom: bottom)) }
}

private struct DeskLayer: ViewModifier {
    @Environment(\.theme) private var theme
    @Bindable var desk: ChatDesk
    let session: WatchSession, bottom: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let note = desk.note {
                    HStack(spacing: 12) {
                        Text(note.text).lineLimit(2)
                        if note.undo != nil { Button("撤销") { desk.undo() }.fontWeight(.bold).foregroundStyle(.yellow).frame(minHeight: 44) }
                    }
                    .font(theme.body).foregroundStyle(.white).padding(.horizontal, 18).frame(minHeight: 44).background(.black.opacity(0.82), in: .capsule)
                    .padding(.horizontal, 24).padding(.bottom, bottom + 64).transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3, bounce: 0.1), value: desk.note)
            .overlay(alignment: .top) {
                if let hint = session.interpreter.hint { Text(hint).font(theme.small).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.75), in: .capsule).padding(.top, 70).transition(.opacity) }
            }
            .translationTask(session.interpreter.request) { [request = session.interpreter.request] fetching in
                nonisolated(unsafe) let fetching = fetching
                try? await fetching.prepareTranslation()
                session.interpreter.requestDone(request)
            }
            .translationPresentation(isPresented: $desk.translating, text: desk.foreign)
            .alert("屏蔽词", isPresented: $desk.wording) {
                TextField("词", text: $desk.word)
                Button("屏蔽") { desk.blockWord() }
                Button("取消", role: .cancel) {}
            } message: { Text("可以只留下要屏蔽的词。含有它的弹幕和聊天都不再出现，在设置里可以取消。") }
            .sheet(item: $desk.person) { PersonView(session: session, one: $0) }
    }
}

/// What one viewer has said since the room was opened.
private struct PersonView: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let session: WatchSession, one: ChatMessage

    var body: some View {
        let platform = session.key.platform, found = session.messages.filter { $0.user == one.user }, all = found.contains { $0.id == one.id } ? found : [one] + found
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(all) { message in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(message.at, format: .dateTime.hour().minute().second()).font(theme.tiny.monospacedDigit()).foregroundStyle(theme.quiet)
                            ChatRow(message, ink: theme.text, on: platform)
                        }
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { HStack(spacing: 7) { PlatformMark(platform: platform, height: 18); Text(one.user).font(theme.heading).lineLimit(1) } }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
