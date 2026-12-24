import RadarKit
import SwiftUI

/// The room that was left, still playing in a corner of the app. It can be dragged to any corner, a flick to either side sends it off, and a tap opens the room again.
struct MiniPlayer: View {
    @Environment(\.theme) private var theme
    @Environment(\.cards) private var cards
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var still
    let session: WatchSession
    /// The full player lies over the page and has the picture.
    let covered: Bool
    @State private var right = true
    @State private var low = true
    @GestureState private var drag = CGSize.zero
    /// Where it leaves to.
    @State private var gone: CGFloat = 0

    private var embedded: URL? { if case .embed(let url) = session.surface { url } else { nil } }

    var body: some View {
        GeometryReader { box in
            let size = Self.size(CGSize(width: session.stats.width, height: session.stats.height), in: box.size), home = home(size, in: box.size)
            picture(size)
                .frame(width: size.width, height: size.height)
                .position(x: home.x + drag.width + gone, y: home.y + drag.height).opacity(gone == 0 ? 1 : 0.4)
                .animation(drag == .zero && !still ? .spring(duration: 0.38, bounce: 0.18) : nil, value: drag)
                .animation(still ? nil : .spring(duration: 0.38, bounce: 0.18), value: home)
                .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global).updating($drag) { now, state, _ in state = now.translation }.onEnded { end in
                    guard gone == 0 else { return }
                    let speed = end.velocity, far = end.translation.width
                    // Fast and level, and still moving when the finger leaves. Anything calmer only moves it.
                    if abs(speed.width) > 900, abs(speed.width) > abs(speed.height) * 2, abs(far) > 24, far * speed.width > 0 {
                        withAnimation(still ? .linear(duration: 0.01) : .easeOut(duration: 0.24)) { gone = (speed.width > 0 ? 1 : -1) * (box.size.width + size.width) } completion: { Stage.shared.end() }
                        return
                    }
                    // Thrown a little, it goes where it was heading.
                    right = home.x + end.predictedEndTranslation.width > box.size.width / 2
                    low = home.y + end.predictedEndTranslation.height > box.size.height / 2
                })
        }
        .task(id: session.phase) {
            // Nothing more will come: say so for a moment, then make room.
            guard session.phase == .offline else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, !Stage.shared.showing { Stage.shared.end() }
        }
    }

    static func size(_ shape: CGSize, in room: CGSize) -> CGSize {
        let ratio = shape.width > 0 && shape.height > 0 ? min(2.2, max(0.5, shape.width / shape.height)) : 16 / 9, long = min(300, max(190, room.width * 0.46))
        return ratio >= 1 ? CGSize(width: long, height: long / ratio) : CGSize(width: long * ratio, height: long)
    }

    /// Clear of the title bar and the tabs, which are at the bottom on a narrow screen and on top of a wide one.
    private func home(_ size: CGSize, in room: CGSize) -> CGPoint {
        let side: CGFloat = 12, top: CGFloat = 56, bottom: CGFloat = width == .regular ? 14 : 66
        return CGPoint(x: right ? room.width - side - size.width / 2 : side + size.width / 2, y: low ? room.height - bottom - size.height / 2 : top + size.height / 2)
    }

    private func picture(_ size: CGSize) -> some View {
        ZStack {
            theme.stage
            RemoteImage(url: session.room?.cover, pixels: 700).overlay(.black.opacity(0.35))
            if let embedded { EmbedPlayer(url: embedded, session: session, mine: !covered).allowsHitTesting(false) }
            MiniSurface(session: session, surfaceID: session.surfaceID, covered: covered, shape: CGSize(width: session.stats.width, height: session.stats.height), danmaku: danmaku(size)).allowsHitTesting(false)
            if Preferences.shared.options.captions.on, embedded == nil, !covered, session.phase == .playing || session.phase == .stalled {
                CaptionView(captions: session.captions, size: max(10.5, Preferences.shared.options.captions.size * size.width / 440), brief: true)
                    // Beside the pause button.
                    .padding(.leading, 38).padding(.trailing, 6).padding(.bottom, 7).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            state
        }
        .clipShape(.rect(cornerRadius: theme.cardRadius))
        .overlay { RoundedRectangle(cornerRadius: theme.cardRadius).strokeBorder(.white.opacity(0.22), lineWidth: 1) }
        .contentShape(.rect(cornerRadius: theme.cardRadius))
        .onTapGesture { Stage.shared.expand(from: "mini") }
        .accessibilityElement().accessibilityLabel("小窗，\(session.name)").accessibilityHint("回到直播间").accessibilityAddTraits(.isButton).accessibilityIdentifier("mini")
        .overlay(alignment: .topTrailing) { button(.close, "关闭小窗") { Stage.shared.end() } }
        .overlay(alignment: .bottomLeading) {
            // YouTube's own player cannot be paused from here.
            if embedded == nil, session.phase == .playing || session.phase == .paused {
                button(session.phase == .paused ? .play : .pause, session.phase == .paused ? "继续播放" : "暂停播放") { session.phase == .paused ? session.resume() : session.pause() }
            }
        }
        .foregroundStyle(theme.onStage)
        .card("mini", in: cards)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
    }

    /// As it is set for the full player, only smaller.
    private func danmaku(_ size: CGSize) -> DanmakuOptions {
        var options = Preferences.shared.options.danmaku
        options.size = max(11, options.size * size.width / 440)
        return options
    }

    @ViewBuilder private var state: some View {
        switch session.phase {
        case .loading, .stalled, .retrying: ProgressView().tint(theme.onStage)
        case .waiting: Text("没有网络").font(theme.small.weight(.semibold)).padding(8).background(theme.scrim, in: .capsule)
        case .offline: Text("主播下播了").font(theme.small.weight(.semibold)).padding(8).background(theme.scrim, in: .capsule)
        case .failed: Text(session.expects ? "连接断开，正在重试" : "找不到直播间").font(theme.small.weight(.semibold)).padding(8).background(theme.scrim, in: .capsule)
        case .playing, .paused: EmptyView()
        }
    }

    private func button(_ icon: Icon, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            icon.image.contentTransition(.symbolEffect(.replace)).font(.system(size: 12, weight: .bold)).frame(width: 28, height: 28).background(.black.opacity(0.55), in: .circle)
                .frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel(name)
    }
}

/// Takes the picture and the comments over from the full player once that is gone, and gives it back when it returns.
private struct MiniSurface: UIViewRepresentable {
    let session: WatchSession
    let surfaceID: Int
    let covered: Bool
    let shape: CGSize
    let danmaku: DanmakuOptions
    final class Memory { var mine = false }
    func makeCoordinator() -> Memory { Memory() }

    func makeUIView(context: Context) -> VideoStageView {
        VideoStageView()
    }
    func updateUIView(_ view: VideoStageView, context: Context) {
        if !covered, !session.lent, case .layer(let layer) = session.surface { view.show(layer); session.pip.sit(in: view) } else { view.show(nil) }
        view.shape = shape
        view.canvas.options = danmaku
        // The full player listens for itself as soon as it is made.
        if !covered, !context.coordinator.mine { session.onDanmaku = { [weak view] in view?.canvas.push($0) } }
        if covered { view.canvas.clear() }
        context.coordinator.mine = !covered
    }
}
