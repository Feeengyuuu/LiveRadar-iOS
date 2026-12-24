import RadarKit
import SwiftUI
@preconcurrency import Translation

/// The caption over the lower edge of the picture.
struct CaptionView: View {
    @Environment(\.theme) private var theme
    let captions: Captions
    let size: Double
    /// In the corner there is room for the newest words of one language.
    var brief = false

    var body: some View {
        VStack(spacing: 3) {
            if let shown = captions.shown {
                Text(shown.line.spaced).font(.system(size: size, weight: .semibold)).lineLimit(brief ? 2 : 3).truncationMode(brief ? .head : .tail)
                if !brief, let below = shown.below, !below.isEmpty { Text(below.spaced).font(.system(size: max(11, size * 0.7), weight: .medium)).opacity(0.85).lineLimit(2).truncationMode(.head) }
            } else if let note = captions.note { Text(note).font(brief ? .system(size: size) : theme.small).lineLimit(brief ? 2 : nil) }
            if !brief, let hint = captions.hint { Text(hint).font(theme.small).opacity(0.85) }
        }
        .multilineTextAlignment(.center).foregroundStyle(theme.onStage)
        .padding(.horizontal, brief ? 6 : 12).padding(.vertical, brief ? 3 : 6)
        .background(captions.shown == nil && captions.note == nil && (brief || captions.hint == nil) ? .clear : .black.opacity(0.6), in: .rect(cornerRadius: brief ? 6 : 10))
        .accessibilityElement(children: .combine).accessibilityIdentifier("字幕行").accessibilityAddTraits(.updatesFrequently)
        .allowsHitTesting(false)
        .translationTask(captions.request) { [request = captions.request] session in
            nonisolated(unsafe) let session = session
            try? await session.prepareTranslation()
            captions.requestDone(request)
        }
    }
}

struct CaptionMenu<Label: View>: View {
    @Bindable private var preferences = Preferences.shared
    let session: WatchSession
    @ViewBuilder let label: Label

    init(session: WatchSession, @ViewBuilder label: () -> Label) { self.session = session; self.label = label() }

    var body: some View {
        Menu {
            Toggle("显示字幕", isOn: $preferences.options.captions.on)
            // Of several rooms each has its own menu for this.
            if !session.joined { LanguagePicker(session: session) }
            Picker("翻译成", selection: $preferences.options.captions.target) { ForEach(CaptionTarget.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.menu)
            Toggle("同时显示原文", isOn: $preferences.options.captions.original)
        } label: { label }
        .accessibilityLabel("字幕").accessibilityValue(preferences.options.captions.on ? "已打开" : "已关闭")
    }
}

/// What is spoken in one room.
struct LanguagePicker: View {
    @Bindable private var preferences = Preferences.shared
    let session: WatchSession
    init(session: WatchSession) { self.session = session }
    var body: some View {
        Picker("主播说的语言", selection: Binding { preferences.options.captions.languages[session.streamer.id] } set: { preferences.options.captions.languages[session.streamer.id] = $0 }) {
            Text("自动（\(session.guessedLanguage.rawValue)）").tag(SpokenLanguage?.none)
            ForEach(SpokenLanguage.allCases) { Text($0.rawValue).tag(SpokenLanguage?.some($0)) }
        }
        .pickerStyle(.menu)
    }
}

struct CaptionSettingsView: View {
    @Bindable private var preferences = Preferences.shared
    var body: some View {
        Form {
            Section {
                Toggle("显示字幕", isOn: $preferences.options.captions.on)
                Picker("翻译成", selection: $preferences.options.captions.target) { ForEach(CaptionTarget.allCases) { Text($0.rawValue).tag($0) } }
                Toggle("同时显示原文", isOn: $preferences.options.captions.original)
                LabeledContent("字号") { Text("\(Int(preferences.options.captions.size))").monospacedDigit() }
                Slider(value: $preferences.options.captions.size, in: 14...36, step: 1).accessibilityLabel("字号")
            } footer: { Text("识别和翻译都在手机上完成，声音不会上传。第一次使用某种语言时，系统会先下载语言包。主播说的语言在播放页的字幕按钮里选，每个直播间会记住。同屏观看时每个画面有自己的字幕，在画面右下角的菜单里可以单独关掉；iOS 26 最多同时识别 2 路。YouTube 用的是官方播放器，不能生成字幕。") }
        }
    }
}
