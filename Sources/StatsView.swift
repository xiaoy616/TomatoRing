import SwiftUI

private final class StatsUI: ObservableObject {
    enum Metric { case focus, pomodoros }
    @Published var metric: Metric = .focus
}

struct StatsView: View {
    @ObservedObject private var store = StatsStore.shared
    @StateObject private var clearConfirm = TwoStepConfirm()
    @StateObject private var ui = StatsUI()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEE"
        return f
    }()

    private var entries: [DayEntry] { store.recent(7) }
    private var maxFocusSeconds: Int { max(1, entries.map { $0.stat.focusSeconds }.max() ?? 0) }
    private var maxPomodoros: Int { max(1, entries.map { $0.stat.pomodoros }.max() ?? 0) }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height, alignment: .center)
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                StatCard(
                    value: "\(minutes(store.today.focusSeconds))",
                    unit: "分钟",
                    label: "今日专注",
                    tint: .breakGreen
                )
                StatCard(
                    value: "\(store.today.pomodoros)",
                    unit: "个",
                    label: "今日番茄",
                    tint: .ringGreen
                )
            }

            HStack {
                Text("今日正计时 \(store.today.countUpSessions) 次")
                Spacer()
                Text("休息 \(store.today.rests) 次")
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)

            chart

            VStack(spacing: 0) {
                totalRow(title: "累计专注", value: formatMinutes(store.totalFocusMinutes))
                Divider().padding(.vertical, 5)
                totalRow(title: "累计番茄", value: "\(store.totalPomodoros) 个")
                Divider().padding(.vertical, 5)
                totalRow(title: "正计时", value: "\(store.totalCountUpSessions) 次 · \(formatMinutes(store.totalCountUpMinutes))")
                Divider().padding(.vertical, 5)
                totalRow(title: "累计休息", value: "\(store.totalRestSessions) 次 · \(formatMinutes(store.totalRestMinutes))")
                Divider().padding(.vertical, 5)
                totalRow(title: "连续专注", value: "\(store.currentStreak) 天 · 最长 \(store.longestStreak) 天")
                Divider().padding(.vertical, 5)
                totalRow(title: "记录天数", value: "\(store.activeDays) 天")
                Divider().padding(.vertical, 5)
                totalRow(title: "日均专注", value: formatMinutes(store.averageFocusMinutes))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )

            Button {
                clearConfirm.trigger { store.reset() }
            } label: {
                Text(clearConfirm.pending ? "确认清空" : "清空数据")
                    .font(.system(size: 11, weight: clearConfirm.pending ? .semibold : .regular))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 图表

    private var chart: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近 7 天")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 2) {
                    metricButton("时长", .focus)
                    metricButton("番茄", .pomodoros)
                }
                .padding(2)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
            }

            if ui.metric == .focus {
                HStack(spacing: 10) {
                    legendDot(.ringGreen, "番茄钟")
                    legendDot(.breakGreen, "正计时")
                    Spacer()
                    Text("7 天专注 \(formatMinutes(Int((Double(store.weekFocusSeconds) / 60).rounded())))")
                }
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            }

            HStack(alignment: .bottom, spacing: 6) {
                ForEach(entries) { entry in
                    VStack(spacing: 5) {
                        Text(valueLabel(entry))
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        bar(for: entry)
                            .frame(maxHeight: 74, alignment: .bottom)

                        Text(Self.weekdayFormatter.string(from: entry.date))
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 108, alignment: .bottom)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private func metricButton(_ title: String, _ metric: StatsUI.Metric) -> some View {
        let selected = ui.metric == metric
        return Button {
            ui.metric = metric
        } label: {
            Text(title)
                .font(.system(size: 9, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(selected ? Color(nsColor: .windowBackgroundColor) : Color.clear)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
        }
    }

    @ViewBuilder
    private func bar(for entry: DayEntry) -> some View {
        if ui.metric == .pomodoros {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(entry.id == entries.last?.id ? Color.ringGreen : Color.ringGreen.opacity(0.30))
                .frame(height: pomodoroBarHeight(entry.stat.pomodoros))
        } else {
            let total = entry.stat.focusSeconds
            if total <= 0 {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.primary.opacity(0.12))
                    .frame(height: 3)
            } else {
                let totalHeight = focusBarHeight(total)
                let countUp = min(entry.stat.countUpSeconds, total)
                let upHeight = totalHeight * CGFloat(countUp) / CGFloat(total)
                let downHeight = totalHeight - upHeight
                VStack(spacing: 0) {
                    if upHeight > 0.5 {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(Color.breakGreen)
                            .frame(height: upHeight)
                    }
                    if downHeight > 0.5 {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(entry.id == entries.last?.id ? Color.ringGreen : Color.ringGreen.opacity(0.30))
                            .frame(height: downHeight)
                    }
                }
                .frame(height: totalHeight, alignment: .bottom)
            }
        }
    }

    private func valueLabel(_ entry: DayEntry) -> String {
        if ui.metric == .pomodoros { return "\(entry.stat.pomodoros)" }
        return "\(minutes(entry.stat.focusSeconds))"
    }

    private func focusBarHeight(_ seconds: Int) -> CGFloat {
        guard seconds > 0 else { return 3 }
        let ratio = CGFloat(seconds) / CGFloat(maxFocusSeconds)
        return max(8, ratio * 74)
    }

    private func pomodoroBarHeight(_ count: Int) -> CGFloat {
        guard count > 0 else { return 3 }
        let ratio = CGFloat(count) / CGFloat(maxPomodoros)
        return max(8, ratio * 74)
    }

    private func minutes(_ seconds: Int) -> Int {
        Int((Double(seconds) / 60).rounded())
    }

    private func totalRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium))
        }
    }
}

private struct StatCard: View {
    let value: String
    let unit: String
    let label: String
    let tint: Color

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint)
                Text(unit)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}
