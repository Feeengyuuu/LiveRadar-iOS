import RadarKit
import SwiftUI
import UniformTypeIdentifiers

/// Takes sign-ins the person copied from another app of theirs. What was pasted is never shown, logged or kept apart from the Keychain.
struct PasteSignInView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var choosing = false
    /// The row that is being checked; "" is the one that takes anything.
    @State private var busy: String?
    /// Stays while more are pasted, so the whole list can be worked through in one go.
    @State private var results: [Platform: Outcome] = [:]
    @State private var note: String?

    private struct Outcome { let good: Bool; let text: String }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Platform.allCases.filter { $0.pasteNeeds != nil }) { row($0) }
                } header: { Text("一个一个粘贴") } footer: {
                    Text("在原来的 App 里复制一个平台的凭证，回来点它右边的粘贴，再去复制下一个。每个平台分开保存，互不影响。YouTube 只能在它自己的页面登录。")
                }
                Section {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动识别").font(theme.body.weight(.semibold))
                            Text(note ?? "一段内容里有好几个平台时用这个").font(theme.small).foregroundStyle(note == nil ? theme.quiet : theme.live)
                        }
                        Spacer(minLength: 4)
                        button(nil)
                    }
                    Button("从文件导入") { choosing = true }.disabled(busy != nil)
                } header: { Text("一次全部导入") } footer: {
                    Text("可以是整段 Cookie、导出的 JSON 或 cookies.txt。登录凭证等于你的账号，只粘贴到这里，不要发给任何人。导入成功后会清空剪贴板。")
                }
            }
            .navigationTitle("粘贴登录凭证").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.json, .text, .data]) { result in
                guard let url = try? result.get() else { return }
                let open = url.startAccessingSecurityScopedResource()
                defer { if open { url.stopAccessingSecurityScopedResource() } }
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 4 << 20, let text = try? String(contentsOf: url, encoding: .utf8) else {
                    note = "这个文件读不出文字，可能是加密的"
                    return
                }
                Task { await take(text, for: nil, fromClipboard: false) }
            }
        }
    }

    private func row(_ platform: Platform) -> some View {
        let store = AccountStore.shared, account = store.accounts[platform], result = results[platform], signed = account != nil && !store.expired.contains(platform)
        let words = result?.text ?? (signed ? "已登录 \(account?.name ?? "")" : store.expired.contains(platform) ? "登录已失效，请重新粘贴" : "未登录")
        return HStack(spacing: 12) {
            PlatformLogo(platform, size: 34)
                .overlay(alignment: .bottomTrailing) { if signed { Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(.white, .green).offset(x: 4, y: 4) } }
            VStack(alignment: .leading, spacing: 2) {
                Text(platform.name).font(theme.body.weight(.semibold))
                Text(words).font(theme.small).foregroundStyle(result?.good == false ? theme.live : theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            button(platform)
        }
        .animation(.snappy(duration: 0.25), value: signed)
    }

    @ViewBuilder private func button(_ platform: Platform?) -> some View {
        if busy == platform?.rawValue ?? "" { ProgressView().frame(width: 76) } else {
            PasteButton(payloadType: String.self) { texts in
                let text = texts.joined(separator: "\n")
                Task { @MainActor in await take(text, for: platform, fromClipboard: true) }
            }
            .labelStyle(.titleAndIcon).buttonBorderShape(.capsule).disabled(busy != nil)
        }
    }

    private func take(_ text: String, for platform: Platform?, fromClipboard: Bool) async {
        guard busy == nil else { return }
        busy = platform?.rawValue ?? ""
        defer { busy = nil }
        note = nil
        if let platform { results[platform] = nil }
        // The row only says what a bare token is for. Whatever else the text holds is taken too, since the clipboard is emptied afterwards.
        var found = Credential.read(text)
        if let platform, !found.contains(where: { $0.platform == platform }) { found += Credential.read(text, hint: platform) }
        if let platform, let needs = platform.pasteNeeds, !found.contains(where: { $0.platform == platform }) {
            results[platform] = Outcome(good: false, text: "没有找到\(platform.name)的登录凭证，里面需要有 \(needs.joined(separator: "、"))")
        } else if found.isEmpty { note = "没有认出任何平台的登录凭证" }
        var stored = false
        for account in found {
            do {
                try await AccountStore.shared.add(account)
                stored = true
                let name = AccountStore.shared.accounts[account.platform]?.name ?? ""
                let checked = !name.isEmpty || [.bilibili, .twitch, .kick, .douyu].contains(account.platform)
                var words = checked ? "已登录 \(name)" : "已保存。这个平台没法当场确认是否有效"
                if account.platform == .bilibili, account.cookies["bili_jct"] == nil { words += "。缺少 bili_jct，所以不能发弹幕" }
                results[account.platform] = Outcome(good: true, text: words)
            } catch { results[account.platform] = Outcome(good: false, text: error.localizedDescription) }
        }
        if fromClipboard, stored { UIPasteboard.general.items = [] }
    }
}
