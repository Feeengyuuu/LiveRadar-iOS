import RadarKit
import SwiftUI

struct SettingsView: View {
    @Environment(\.theme) private var theme
    @Bindable private var preferences = Preferences.shared
    private let store = RoomStore.shared
    @State private var importing = false
    @State private var exporting: ListFile?
    @State private var note: String?

    var body: some View {
        Form {
            Section { NavigationLink { StatsView() } label: { StatsCard() } }
            Section {
                NavigationLink { AccountsView() } label: {
                    LabeledContent { Text(AccountStore.shared.accounts.isEmpty ? "未登录" : "已登录 \(AccountStore.shared.accounts.count) 个") } label: { tile("平台账号", .account, .blue) }
                }
            } footer: { Text("登录后可以发弹幕、导入关注，看需要登录的直播。") }
            Section {
                Picker(selection: $preferences.options.wifiQuality) { ForEach(QualityLimit.allCases) { Text($0.name).tag($0) } } label: { tile("Wi-Fi 画质上限", .wifi, .blue) }
                Picker(selection: $preferences.options.cellularQuality) { ForEach(QualityLimit.allCases) { Text($0.name).tag($0) } } label: { tile("蜂窝网络画质上限", .cellular, .green) }
                Picker(selection: $preferences.options.latency) { ForEach(Latency.allCases) { Text($0.rawValue).tag($0) } } label: { tile("延迟", .buffer, .orange) }
                Picker(selection: $preferences.options.scale) { ForEach(VideoScale.allCases) { Text($0.rawValue).tag($0) } } label: { tile("画面比例", .scale, .gray) }
            } header: { Text("画质和播放") } footer: { Text("每一档都会自动追直播：网络稳时悄悄加速，落后很多才跳一次；卡顿后直接回到最新画面，只有接连卡顿才先多留一点缓冲，稳定了再收回来。改动从下次进直播间起生效。") }
            Section {
                Toggle(isOn: $preferences.options.miniPlayer) { tile("退出直播间后小窗播放", .mini, .indigo) }
                Toggle(isOn: $preferences.options.autoPiP) { tile("回到桌面时自动画中画", .pip, .indigo) }
                Toggle(isOn: $preferences.options.wordsInWindow) { tile("画中画显示弹幕和字幕", .danmakuOn, .indigo) }
                Toggle(isOn: $preferences.options.backgroundAudio) { tile("后台继续播放声音", .background, .pink) }
            } header: { Text("离开直播间以后") } footer: { Text("带弹幕的小窗没有暂停键，请在锁屏或控制中心暂停。改动从下次进直播间起生效。") }
            Section("弹幕和字幕") {
                NavigationLink { DanmakuSettingsView().navigationTitle("弹幕设置") } label: { LabeledContent { Text(preferences.options.danmaku.on ? "已打开" : "已关闭") } label: { tile("弹幕设置", .danmakuSettings, .teal) } }
                NavigationLink { CaptionSettingsView().navigationTitle("字幕设置") } label: { LabeledContent { Text(preferences.options.captions.on ? "已打开" : "已关闭") } label: { tile("实时字幕", .captionsOn, .teal) } }
            }
            Section("外观和首页") {
                Picker(selection: $preferences.options.appearance) { ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) } } label: { tile("主题", .theme, .purple) }
                Toggle(isOn: $preferences.options.showReplays) { tile("显示正在放录像的直播间", .replay, .orange) }
            }
            Section {
                Button { importing = true } label: { tile("导入主播名单", .download, .gray) }
                Button {
                    do { exporting = ListFile(data: try StreamerList.write(store.streamers)) } catch { note = error.localizedDescription }
                } label: { tile("导出主播名单", .share, .gray) }
            } header: { Text("主播名单") } footer: { Text("共 \(store.streamers.count) 位。导入只会添加没有关注过的主播，不会删除现有的。") }
            Section {
                NavigationLink { AboutView() } label: {
                    HStack { Brand(height: 18); Spacer(); Text(AboutView.version).foregroundStyle(theme.quiet) }.padding(.vertical, 6)
                }
                .accessibilityLabel("关于 LiveRadar，版本 \(AboutView.version)")
            }
        }
        .navigationTitle("设置")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get(), open = url.startAccessingSecurityScopedResource()
                defer { if open { url.stopAccessingSecurityScopedResource() } }
                let list = try StreamerList.read(Data(contentsOf: url)), added = store.merge(list)
                note = "名单里有 \(list.count) 位，新增 \(added) 位"
                Task { await store.refresh() }
            } catch { note = "没有导入：\(error.localizedDescription)" }
        }
        .fileExporter(isPresented: Binding { exporting != nil } set: { if !$0 { exporting = nil } }, document: exporting, contentType: .json, defaultFilename: "LiveRadar") { result in
            if case .failure(let error) = result { note = error.localizedDescription }
        }
        .alert(note ?? "", isPresented: Binding { note != nil } set: { if !$0 { note = nil } }) { Button("好") {} }
    }

    /// A name with its sign on a coloured tile, as in the system's own settings.
    private func tile(_ name: String, _ icon: Icon, _ color: Color) -> some View {
        Label { Text(name).foregroundStyle(theme.text) } icon: {
            icon.image.font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 29, height: 29).background(color.gradient, in: .rect(cornerRadius: 7))
        }
    }
}

struct DanmakuSettingsView: View {
    @Bindable private var preferences = Preferences.shared
    @State private var word = ""
    @State private var regex = false
    @State private var bad = false
    @State private var choosingFont = false
    @State private var fontName: String?
    @State private var fontNote: String?

    var body: some View {
        Form {
            Section {
                Toggle("显示弹幕", isOn: $preferences.options.danmaku.on)
                Toggle("弹幕跟随画面", isOn: $preferences.options.danmaku.follows)
                slider("不透明度", $preferences.options.danmaku.opacity, 0.2...1, "\(Int((preferences.options.danmaku.opacity * 100).rounded()))%")
                slider("弹幕速度", $preferences.options.danmaku.speed, 0.4...2.4, pace)
                slider("字号", $preferences.options.danmaku.size, 12...48, "\(Int(preferences.options.danmaku.size))")
                slider("显示区域", $preferences.options.danmaku.area, 0.15...1, "\(Int((preferences.options.danmaku.area * 100).rounded()))%")
                Picker("密度", selection: $preferences.options.danmaku.density) { ForEach(DanmakuDensity.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            } footer: { Text("弹幕速度 1.0× 和哔哩哔哩直播一样快，默认 1.2×。拖动时，画面里的弹幕会跟着变。「弹幕跟随画面」会在画面落后时让弹幕等一等，免得提前剧透；只在读得到延迟的线路上起作用，例如 Twitch 和 Kick。") }
            Section {
                Picker("字体", selection: $preferences.options.danmaku.font) {
                    ForEach(FontShelf.shared.available) { Text($0.name).tag($0) }
                }
                Button("导入字体文件") { choosingFont = true }
                if let fontNote { Text(fontNote).font(.caption).foregroundStyle(.secondary) }
                Picker("样式", selection: $preferences.options.danmaku.style) { ForEach(DanmakuStyle.allCases) { Text($0.rawValue).tag($0) } }
                Toggle("粗体", isOn: $preferences.options.danmaku.bold)
                Toggle("彩色弹幕显示为白色", isOn: $preferences.options.danmaku.white)
            } header: { Text("文字") } footer: { Text((FontShelf.shared.available.contains(.bilibili) ? "「哔哩哔哩黑体」和 B 站网页弹幕用同一款字形（SimHei）。" : "") + "「清晰黑体」是系统字体，粗细和描边照着斗鱼弹幕调。") }
            .fileImporter(isPresented: $choosingFont, allowedContentTypes: [.font]) { result in
                do {
                    let url = try result.get(), open = url.startAccessingSecurityScopedResource()
                    defer { if open { url.stopAccessingSecurityScopedResource() } }
                    let name = try FontShelf.shared.use(url)
                    fontName = name
                    fontNote = "正在使用 \(name)"
                    preferences.options.danmaku.font = .imported
                } catch { fontNote = "这个文件不能用作字体" }
            }
            Section {
                Picker("自动翻译成", selection: $preferences.options.talk.target) { ForEach(CaptionTarget.allCases) { Text($0.rawValue).tag($0) } }
                Toggle("聊天栏同时显示原文", isOn: $preferences.options.talk.original).disabled(preferences.options.talk.target == .none)
            } header: { Text("弹幕翻译") } footer: {
                Text(Interpreter.available ? "翻译在手机上完成，内容不会上传。飞过的弹幕显示译文，聊天栏在原文下面显示译文。第一次遇到一种语言时，系统会问你要不要下载语言包。只翻译有意思的句子，表情和口号保持原样。" : "弹幕翻译需要 iOS 26 或更新的系统。")
            }
            .disabled(!Interpreter.available)
            Section {
                Picker("聊天栏里的礼物", selection: $preferences.options.gifts) { ForEach(GiftShow.allCases) { Text($0.rawValue).tag($0) } }
                Toggle("全屏时在画面上显示卡片和礼物", isOn: $preferences.options.cards)
                if preferences.options.cards {
                    GiftPreview(opacity: preferences.options.cardOpacity)
                    slider("卡片和礼物的不透明度", $preferences.options.cardOpacity, 0.2...1, "\(Int((preferences.options.cardOpacity * 100).rounded()))%")
                }
                Toggle("醒目留言也作为弹幕飞过", isOn: $preferences.options.danmaku.highlights)
                Toggle("礼物也作为弹幕飞过", isOn: $preferences.options.danmaku.gifts)
            } header: { Text("醒目留言和礼物") } footer: { Text("卡片显示在画面左侧，十几秒后收成小圆牌，点一下可以再展开，展开的卡片不透明。不透明度调低后，礼物的底色变淡，名字和数量仍然看得清。显示卡片时，醒目留言不再重复飞过。") }
            Section {
                HStack {
                    TextField(regex ? "正则表达式" : "关键词", text: $word).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(add)
                    Button("添加", action: add).disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Toggle("按正则表达式匹配", isOn: $regex)
                if bad { Text("这条正则表达式写法有误").foregroundStyle(.red).font(.caption) }
                ForEach(preferences.options.danmaku.words, id: \.self) { Text($0) }.onDelete { preferences.options.danmaku.words.remove(atOffsets: $0) }
                ForEach(preferences.options.danmaku.patterns, id: \.self) { Text("/\($0)/").monospaced() }.onDelete { preferences.options.danmaku.patterns.remove(atOffsets: $0) }
                ForEach(preferences.options.danmaku.people, id: \.self) { one in
                    let parts = one.split(separator: "|", maxSplits: 1).map(String.init)
                    HStack(spacing: 8) {
                        if let platform = parts.first.flatMap(Platform.init(rawValue:)) { PlatformMark(platform: platform, height: 17) }
                        Text(parts.last ?? one)
                    }
                }
                .onDelete { preferences.options.danmaku.people.remove(atOffsets: $0) }
            } header: { Text("屏蔽") } footer: { Text("匹配的内容和屏蔽的人不会出现在弹幕和聊天里。点飞着的弹幕，或长按聊天里的一条，也可以屏蔽。左滑可以删除。") }
        }
        .onChange(of: word) { bad = false }
    }

    /// The words are Bilibili's own, for the same speeds.
    private var pace: String {
        let speed = preferences.options.danmaku.speed
        let word = switch speed { case ..<0.55: "极慢"; case ..<0.85: "较慢"; case ..<1.15: "适中"; case ..<1.45: "较快"; default: "极快" }
        return String(format: "%@ %.1f×", word, speed)
    }

    private func slider(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(name) { Text(text).monospacedDigit() }
            Slider(value: value, in: range).accessibilityLabel(name).accessibilityValue(text)
        }
    }

    private func add() {
        let text = word.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if regex {
            guard (try? NSRegularExpression(pattern: text)) != nil else { bad = true; return }
            if !preferences.options.danmaku.patterns.contains(text) { preferences.options.danmaku.patterns.append(text) }
        } else if !preferences.options.danmaku.words.contains(text) { preferences.options.danmaku.words.append(text) }
        word = ""
    }
}

/// A made-up gift over a made-up picture, bright on one side and dark on the other.
private struct GiftPreview: View {
    let opacity: Double
    private static let message: ChatMessage = {
        var gift = Tribute(.gift, name: "小花花")
        (gift.count, gift.yuan) = (6, 6)
        return ChatMessage(kind: .gift, user: "海盐汽水", parts: [], tribute: gift)
    }()

    var body: some View {
        GiftLine(message: Self.message, platform: .bilibili, opacity: opacity)
            .frame(maxWidth: .infinity, minHeight: 84)
            .background {
                ZStack(alignment: .bottom) {
                    LinearGradient(colors: [.cyan, .orange, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(0..<24, id: \.self) { Rectangle().fill($0.isMultiple(of: 3) ? .white.opacity(0.7) : .black.opacity(0.45)).frame(height: 22 + CGFloat($0 * 37 % 48)) }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityElement(children: .ignore).accessibilityLabel("礼物预览")
    }
}
