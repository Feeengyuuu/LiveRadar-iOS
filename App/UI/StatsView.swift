import Charts
import RadarKit
import SwiftUI

/// What the person has been watching, for themselves.
struct StatsView: View {
    enum Stretch: String, CaseIterable {
        case week = "7 天", month = "30 天", all = "全部"
        var days: Int? { switch self { case .week: 7; case .month: 30; case .all: nil } }
    }
    @Environment(\.theme) private var theme
    @Bindable private var preferences = Preferences.shared
    @State private var stretch = Stretch.week
    @State private var picked: Date?
    @State private var clearing = false
    private let keeper = WatchKeeper.shared
    private static let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        let sum = keeper.log.summary(days: stretch.days)
        ScrollView {
            VStack(spacing: 16) {
                Picker("时间", selection: $stretch) { ForEach(Stretch.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                if sum.total < 1 {
                    ContentUnavailableView { Label(keeper.log.isEmpty ? "还没有观看记录" : "这段时间没有看过直播", systemImage: Icon.stats.rawValue) } description: {
                        Text(preferences.options.recordsWatching ? "看直播时会自动记下时长，看过之后再来这里。" : "记录已经关闭。打开下面的开关后开始记。")
                    }
                    .padding(.vertical, 30)
                } else {
                    overview(sum)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 16) { VStack(spacing: 16) { platforms(sum); kinds(sum) }.frame(minWidth: 320); VStack(spacing: 16) { rooms(sum); clock(sum) }.frame(minWidth: 320) }
                        VStack(spacing: 16) { platforms(sum); rooms(sum); clock(sum); kinds(sum) }
                    }
                }
                VStack(spacing: 0) {
                    Toggle("记录观看时长", isOn: $preferences.options.recordsWatching).padding(.vertical, 9)
                    if !keeper.log.isEmpty {
                        Divider()
                        Button("清除全部记录", role: .destructive) { clearing = true }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    }
                }
                .padding(.horizontal, 16).background(theme.card, in: .rect(cornerRadius: theme.panelRadius))
                Text("只计算画面在播放的时间，包括小窗和后台播放，暂停不算。用官方网页播放的平台，按房间打开的时间算。记录只保存在这台设备上。")
                    .font(theme.small).foregroundStyle(theme.quiet).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
            }
            .padding(theme.edge).frame(maxWidth: 1000).frame(maxWidth: .infinity)
        }
        .background(theme.background)
        .navigationTitle("观看统计").navigationBarTitleDisplayMode(.inline)
        .onChange(of: stretch) { picked = nil }
        .confirmationDialog("清除全部观看记录？", isPresented: $clearing, titleVisibility: .visible) { Button("清除", role: .destructive) { keeper.clear() } } message: { Text("清除后无法恢复。") }
    }

    private func part(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if !title.isEmpty { Text(title).font(theme.heading).accessibilityAddTraits(.isHeader) }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16).background(theme.card, in: .rect(cornerRadius: theme.panelRadius))
    }

    private struct Bar: Identifiable { let id: Date, seconds: Double }

    /// Empty days in front of a record that has just begun, so that its first day does not fill the whole chart.
    private static func before(_ days: [WatchLog.Day]) -> [WatchLog.Day] {
        guard let first = days.first?.id, days.count < 7 else { return [] }
        return (1...(7 - days.count)).reversed().compactMap { back in Calendar.current.date(byAdding: .day, value: -back, to: first).map { WatchLog.Day(id: $0, seconds: 0) } }
    }

    private func overview(_ sum: WatchLog.Summary) -> some View {
        // Months, once the days would be too thin to tell apart.
        let unit: Calendar.Component = sum.days.count > 92 ? .month : .day, calendar = Calendar.current
        let bars = unit == .day ? (Self.before(sum.days) + sum.days).map { Bar(id: $0.id, seconds: $0.seconds) }
            : Dictionary(grouping: sum.days) { calendar.dateInterval(of: .month, for: $0.id)!.start }.map { Bar(id: $0.key, seconds: $0.value.reduce(0) { $0 + $1.seconds }) }.sorted { $0.id < $1.id }
        let shown = picked.flatMap { day in bars.first { calendar.isDate($0.id, equalTo: day, toGranularity: unit) } }
        let minutes = (bars.map(\.seconds).max() ?? 0) < 5400
        return part("") {
            VStack(alignment: .leading, spacing: 2) {
                // The chosen day takes the place of the total, so nothing covers the bars.
                Text(shown.map { unit == .day ? $0.id.near : $0.id.formatted(.dateTime.year().month().locale(Locale(identifier: "zh_CN"))) } ?? "一共看了").font(theme.body).foregroundStyle(theme.quiet)
                Text((shown?.seconds ?? sum.total).spent).font(.system(size: 34, weight: .bold)).contentTransition(.numericText()).accessibilityIdentifier("total")
            }
            .animation(.snappy(duration: 0.2), value: shown?.id)
            Chart(bars) { bar in
                BarMark(x: .value("日期", bar.id, unit: unit), y: .value("时长", bar.seconds / (minutes ? 60 : 3600)), width: .ratio(bars.count > 40 ? 0.8 : 0.62))
                    .cornerRadius(bars.count > 40 ? 1 : 4).foregroundStyle(theme.chart.opacity(shown == nil || shown?.id == bar.id ? 1 : 0.35))
                    .accessibilityLabel(bar.id.near).accessibilityValue(bar.seconds.spent)
            }
            .chartXSelection(value: $picked)
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { value in AxisGridLine().foregroundStyle(.gray.opacity(0.2)); AxisValueLabel { if let number = value.as(Double.self) { Text("\(number.formatted()) \(minutes ? "分" : "时")") } } } }
            .chartXAxis {
                AxisMarks(values: unit == .month ? .stride(by: .month) : bars.count <= 7 ? .stride(by: .day) : .automatic(desiredCount: 5)) { value in
                    AxisValueLabel(centered: bars.count <= 7 || unit == .month) {
                        // The last one may reach a little past the plot instead of being cut short.
                        if let day = value.as(Date.self) { Text(day, format: unit == .month ? .dateTime.month(.defaultDigits) : bars.count <= 7 ? .dateTime.weekday(.narrow).locale(Locale(identifier: "zh_CN")) : .dateTime.month(.defaultDigits).day()).fixedSize() }
                    }
                }
            }
            .frame(height: 170)
            Divider()
            HStack(alignment: .top) {
                figure("平均每天", sum.average.spent)
                figure("看了几天", "\(sum.active) / \(sum.days.count) 天")
                if let longest = sum.longest { figure("最多的一天", longest.seconds.spent, longest.id.near) }
            }
        }
    }

    private func figure(_ name: String, _ value: String, _ more: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(theme.small).foregroundStyle(theme.quiet)
            Text(value).font(theme.body.weight(.semibold)).minimumScaleFactor(0.8).lineLimit(1)
            if let more { Text(more).font(theme.tiny).foregroundStyle(theme.quiet) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    /// One line per thing: what it is, how long, its part of the whole, and a bar for that.
    private func line(_ name: String, _ seconds: Double, of total: Double, most: Double, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 11) {
            mark()
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(name).font(theme.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(seconds.spent).foregroundStyle(theme.quiet)
                    Text((seconds / total).formatted(.percent.precision(.fractionLength(0)))).fontWeight(.semibold).frame(minWidth: 38, alignment: .trailing)
                }
                .font(theme.number)
                GeometryReader { size in Capsule().fill(theme.chart).frame(width: max(4, size.size.width * seconds / max(1, most))) }.frame(height: 6)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func platforms(_ sum: WatchLog.Summary) -> some View {
        part("平台") {
            ForEach(sum.platforms) { one in line(one.id.name, one.seconds, of: sum.total, most: sum.platforms[0].seconds) { PlatformLogo(one.id, size: 32) } }
        }
    }

    private func rooms(_ sum: WatchLog.Summary) -> some View {
        part("主播") {
            ForEach(sum.rooms.prefix(8)) { one in
                let room = keeper.log.rooms[one.id]
                line(room?.name ?? one.id, one.seconds, of: sum.total, most: sum.rooms[0].seconds) {
                    RemoteImage(url: room?.avatar, pixels: 100).frame(width: 32, height: 32).clipShape(.circle)
                        .overlay(alignment: .bottomTrailing) { if let platform = Platform(rawValue: String(one.id.prefix { $0 != "|" })) { PlatformMark(platform: platform, height: 15, edged: true).offset(x: 3, y: 3) } }
                }
            }
            if sum.rooms.count > 8 { Text("还有 \(sum.rooms.count - 8) 位，一共 \(sum.rooms.dropFirst(8).reduce(0) { $0 + $1.seconds }.spent)").font(theme.small).foregroundStyle(theme.quiet) }
        }
    }

    private func kinds(_ sum: WatchLog.Summary) -> some View {
        part("分区") {
            ForEach(sum.kinds.prefix(6)) { one in line(one.id, one.seconds, of: sum.total, most: sum.kinds[0].seconds) { EmptyView() } }
        }
    }

    private func clock(_ sum: WatchLog.Summary) -> some View {
        let most = max(1, sum.week.joined().max() ?? 1)
        return part("时段") {
            if let peak = sum.peak { Text("看得最多的是周\(Self.weekdays[peak.day]) \(peak.hour) 点到 \(peak.hour + 1) 点").font(theme.body).foregroundStyle(theme.quiet) }
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                ForEach(0..<7, id: \.self) { day in
                    GridRow {
                        Text(Self.weekdays[day]).font(theme.tiny).foregroundStyle(theme.quiet).frame(width: 16)
                        ForEach(0..<24, id: \.self) { hour in
                            let seconds = sum.week[day][hour]
                            RoundedRectangle(cornerRadius: 2.5).fill(seconds < 30 ? Color.gray.opacity(0.13) : theme.chart.opacity(0.22 + 0.78 * seconds / most)).frame(height: 19)
                        }
                    }
                    .accessibilityElement().accessibilityLabel("周\(Self.weekdays[day])").accessibilityValue(sum.week[day].reduce(0, +).spent)
                }
                GridRow {
                    Color.clear.frame(width: 16, height: 1)
                    ForEach(0..<4, id: \.self) { Text("\($0 * 6) 点").font(theme.tiny).foregroundStyle(theme.quiet).frame(maxWidth: .infinity, alignment: .leading).gridCellColumns(6) }
                }
                .accessibilityHidden(true)
            }
            HStack(spacing: 4) {
                Text("少")
                ForEach([0.22, 0.48, 0.74, 1], id: \.self) { RoundedRectangle(cornerRadius: 2.5).fill(theme.chart.opacity($0)).frame(width: 14, height: 10) }
                Text("多")
            }
            .font(theme.tiny).foregroundStyle(theme.quiet).accessibilityHidden(true)
        }
    }
}

/// The last week at a glance, on top of the settings.
struct StatsCard: View {
    @Environment(\.theme) private var theme
    private let keeper = WatchKeeper.shared

    var body: some View {
        let week = keeper.log.summary(days: 7), most = max(1, week.days.map(\.seconds).max() ?? 1), blank = 7 - week.days.count
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("观看统计").font(theme.heading)
                Text(week.total < 1 ? "看过直播后，这里会有你的观看时长" : "最近 7 天看了 \(week.total.spent)").font(theme.body).foregroundStyle(theme.quiet)
            }
            Spacer(minLength: 8)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<7, id: \.self) { index in
                    let seconds = index < blank ? 0 : week.days[index - blank].seconds
                    RoundedRectangle(cornerRadius: 2.5).fill(seconds < 30 ? Color.gray.opacity(0.25) : theme.chart).frame(width: 7, height: max(5, 40 * seconds / most))
                }
            }
            .frame(height: 40, alignment: .bottom).accessibilityHidden(true)
        }
        .padding(.vertical, 6)
    }
}
