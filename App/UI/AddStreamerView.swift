import RadarKit
import SwiftUI
import UniformTypeIdentifiers

struct AddStreamerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var text = ""
    @State private var platform = Platform.bilibili
    @State private var found: RoomStatus?
    @State private var problem: String?
    @State private var looking = false
    private let store = RoomStore.shared

    private var key: RoomKey? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let linked = RoomLink.parse(clean) { return linked }
        guard !clean.isEmpty, !clean.contains(where: { $0.isWhitespace || $0 == "/" }) else { return nil }
        return RoomKey(platform, clean)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("直播间链接或房间号", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search).onSubmit(look)
                    if RoomLink.parse(text) == nil {
                        // A page of its own: a menu would ignore the size and the round corners of the logos.
                        Picker("平台", selection: $platform) {
                            ForEach(Platform.allCases.filter(\.hasRooms)) { platform in
                                HStack(spacing: 10) { PlatformLogo(platform, size: 26); Text(platform.name).foregroundStyle(theme.text) }.tag(platform)
                            }
                        }
                        .pickerStyle(.navigationLink).accessibilityIdentifier("platform")
                    }
                } footer: { Text("可以粘贴这些平台的直播间链接：\(Platform.allCases.filter(\.hasRooms).map(\.name).joined(separator: "、"))。") }
                if !platform.channels.isEmpty, text.isEmpty {
                    Section("频道") { ForEach(platform.channels, id: \.id) { channel in Button(channel.name) { text = channel.id; look() }.foregroundStyle(theme.text) } }
                }
                if looking { Section { HStack { ProgressView(); Text("正在查找") } } }
                if let problem { Section { Label(problem, systemImage: Icon.warning.rawValue).foregroundStyle(theme.quiet) } }
                if let found {
                    Section {
                        HStack(spacing: 12) {
                            Face(url: found.avatar, name: found.name, size: 48)
                            VStack(alignment: .leading) {
                                Text((found.name.isEmpty ? found.key.id : found.name).spaced).font(theme.heading)
                                Text((found.title.isEmpty ? found.key.platform.name : found.title).spaced).font(theme.small).foregroundStyle(theme.quiet).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            PlatformLogo(found.key.platform, size: 28)
                        }
                        Button("进入直播间") { dismiss(); Stage.shared.open(streamer(found)) }
                        if store.contains(found.key) { Label("已关注", systemImage: Icon.check.rawValue).foregroundStyle(theme.quiet) } else {
                            Button("关注") { store.add(streamer(found)); Task { await store.refresh() }; dismiss() }.accessibilityIdentifier("follow")
                        }
                    }
                }
            }
            .navigationTitle("添加主播").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("查找", action: look).disabled(key == nil || looking) }
            }
        }
        .onChange(of: text) { if !looking { found = nil; problem = nil } }
        .onChange(of: platform) { found = nil; problem = nil }
    }

    private func streamer(_ room: RoomStatus) -> Streamer { Streamer(room.key, name: room.name.isEmpty ? room.key.id : room.name, avatar: room.avatar) }

    private func look() {
        guard let key, !looking else { return }
        looking = true
        found = nil
        problem = nil
        Task {
            defer { looking = false }
            switch await Platforms.service(key.platform).statuses([key.id])[key.id] {
            case .success(let room): found = room
            case .failure(let error): problem = error.localizedDescription
            case nil: problem = "平台没有返回结果"
            }
        }
    }
}

struct ListFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
