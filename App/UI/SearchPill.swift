import SwiftUI

/// The search field as one more piece of the row of platforms.
struct SearchPill: View {
    @Environment(\.theme) private var theme
    @Binding var text: String
    /// Asks for the keyboard once. The field also appears when it scrolls back into sight, and then the keyboard stays away.
    var opening: Binding<Bool> = .constant(false)
    /// Set where the field takes the row's place and has to give it back.
    var cancel: (() -> Void)?
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Icon.search.image.font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.quiet).accessibilityHidden(true)
                TextField("名字或房间号", text: $text).font(theme.body).focused($typing).submitLabel(.search)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if !text.isEmpty {
                    Button { text = "" } label: { Icon.clear.image.font(.system(size: 15)).foregroundStyle(theme.quiet).frame(width: 34, height: 40).contentShape(.rect) }
                        .buttonStyle(PressStyle()).accessibilityLabel("清空")
                }
            }
            .padding(.leading, 13).padding(.trailing, text.isEmpty ? 13 : 2).frame(minHeight: 40).background(theme.card, in: .capsule)
            .contentShape(.capsule).onTapGesture { typing = true }
            if let cancel { Button("取消") { typing = false; cancel() }.font(theme.body).foregroundStyle(theme.text).frame(minHeight: 40).buttonStyle(PressStyle()) }
        }
        .onAppear { if opening.wrappedValue { typing = true; opening.wrappedValue = false } }
    }
}
