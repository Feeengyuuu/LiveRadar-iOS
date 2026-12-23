import RadarKit
import SwiftUI

/// The name in full, with every platform on its way round the lamp.
struct AboutView: View {
    @Environment(\.theme) private var theme
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Image("Galaxy").resizable().interpolation(.high).scaledToFit().frame(maxWidth: 440).accessibilityHidden(true)
                VStack(spacing: 12) {
                    Wordmark().frame(width: 34 * Wordmark.ratio, height: 34).accessibilityElement().accessibilityLabel("LiveRadar").accessibilityAddTraits(.isHeader)
                    Text("\(Platform.allCases.count) 个平台的直播，都在这里").font(theme.body).foregroundStyle(theme.quiet)
                    Text("版本 \(Self.version)").font(theme.small.monospacedDigit()).foregroundStyle(theme.quiet)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 16) {
                    ForEach(Platform.allCases, id: \.self) { platform in
                        VStack(spacing: 6) { PlatformLogo(platform, size: 34); Text(platform.name).font(theme.small).lineLimit(1).minimumScaleFactor(0.8) }.accessibilityElement(children: .combine)
                    }
                }
                .padding(16).background(theme.card, in: .rect(cornerRadius: theme.panelRadius))
                VStack(alignment: .leading, spacing: 18) {
                    note("第三方软件", "LiveRadar 由个人制作，和上面这些平台没有关联，也没有得到它们的认可。名称和标志属于各自的公司，直播内容属于主播和平台。")
                    note("你的隐私", "LiveRadar 没有自己的服务器，不收集也不上传你的信息。关注名单和观看统计存在这台设备上，登录信息存在系统的钥匙串里，只发给对应的平台。语音字幕在设备上识别。")
                    note("关于登录", "不登录也能看大多数直播。登录在各平台自己的页面上完成。用第三方软件登录可能不符合某些平台的规定，请自行决定。")
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16).background(theme.card, in: .rect(cornerRadius: theme.panelRadius))
            }
            .padding(theme.edge).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background(theme.background).navigationTitle("关于").navigationBarTitleDisplayMode(.inline)
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(theme.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(text).font(theme.small).foregroundStyle(theme.quiet).fixedSize(horizontal: false, vertical: true)
        }
    }
}
