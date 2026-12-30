import SwiftUI

private final class StatsUI: ObservableObject {
    enum Period: Int, CaseIterable {
        case day, week, month

        var title: String {
            switch self {
            case .day: return "日"
            case .week: return "周"
            case .month: return "月"
            }
        }

        var dayCount: Int {
            switch self {
            case .day: return 1
            case .week: return 7
            case .month: return 31
            }
        }
    }

    @Published var period: Period = .week
    @Published var anchor: Date = Calendar.current.startOfDay(for: Date())

    func select(_ newPeriod: Period) {
        period = newPeriod
        anchor = Calendar.current.startOfDay(for: Date())
    }

    func shift(_ delta: Int) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let next = calendar.date(byAdding: .day, value: delta * period.dayCount, to: anchor) else { return }
        anchor = min(next, today)
    }

    var canGoForward: Bool {
        anchor < Calendar.current.startOfDay(for: Date())
    }
}

private struct TimelineBlock: Identifiable {
    let id: UUID
    let start: CGFloat
    let end: CGFloat
    let kind: FocusKind
}

private struct HourBucket {
    var countdown: Double = 0
    var countUp: Double = 0
    var total: Double { countdown + countUp }
}

struct StatsView: View {
    @ObservedObject private var store = StatsStore.shared
    @StateObject private var ui = StatsUI()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEE"
        return f
    }()

    private static let monthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M/d"
        return f
    }()

    private var rangeEntries: [DayEntry] {
        if ui.period == .day {
            return [store.entry(for: ui.anchor)]
        }
        return store.entries(daysEnding: ui.anchor, count: ui.period.dayCount)
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height, alignment: .center)
            }
        }
    }

    private var content: some View {
        VStack(spacing: 8) {
            overviewCard

            periodSwitch
                .frame(maxWidth: .infinity)

            dateNav

            summary

            chartCard
        }
    }

    // MARK: - 累计与连续统计

    private var overviewCard: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 4) {
                    metricRow("累计专注", formatMinutes(store.totalFocusMinutes))
                    metricRow("专注次数", "\(store.totalSessions) 次")
                    metricRow("记录天数", "\(store.activeDays) 天")
                }
                VStack(spacing: 4) {
                    metricRow("连续专注", "\(store.currentStreak) 天")
                    metricRow("最长连续", "\(store.longestStreak) 天")
                    metricRow("日均专注", formatMinutes(store.averageFocusMinutes))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private func metricRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Text(value)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    // MARK: - 顶部切换与日期导航

    private var periodSwitch: some View {
        HStack(spacing: 2) {
            periodButton("日", .day)
            periodButton("周", .week)
            periodButton("月", .month)
        }
        .padding(2)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private func periodButton(_ title: String, _ period: StatsUI.Period) -> some View {
        let selected = ui.period == period
        return Button {
            ui.select(period)
        } label: {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(selected ? Color(nsColor: .windowBackgroundColor) : Color.clear)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var dateNav: some View {
        HStack {
            navButton("chevron.left", enabled: true) { ui.shift(-1) }
            Spacer()
            Text(rangeTitle)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
            Spacer()
            navButton("chevron.right", enabled: ui.canGoForward) { ui.shift(1) }
        }
    }

    private func navButton(_ systemName: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.4))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var rangeTitle: String {
        let entries = rangeEntries
        guard let first = entries.first, let last = entries.last else { return "" }
        let calendar = Calendar.current
        let y1 = calendar.component(.year, from: first.date)
        let m1 = calendar.component(.month, from: first.date)
        let d1 = calendar.component(.day, from: first.date)
        let y2 = calendar.component(.year, from: last.date)
        let m2 = calendar.component(.month, from: last.date)
        let d2 = calendar.component(.day, from: last.date)

        if ui.period == .day {
            return "\(y1)年\(m1)月\(d1)日 \(Self.weekdayFormatter.string(from: first.date))"
        }
        if y1 == y2 {
            if m1 == m2 {
                return "\(y1)年\(m1)月\(d1)日 - \(d2)日"
            }
            return "\(y1)年\(m1)月\(d1)日 - \(m2)月\(d2)日"
        }
        return "\(y1)年\(m1)月\(d1)日 - \(y2)年\(m2)月\(d2)日"
    }

    // MARK: - 汇总

    private var periodFocusSeconds: Int {
        rangeEntries.reduce(0) { $0 + $1.stat.focusSeconds }
    }

    private var periodCountUpSeconds: Int {
        rangeEntries.reduce(0) { $0 + $1.stat.countUpSeconds }
    }

    private var periodCountdownSeconds: Int {
        max(0, periodFocusSeconds - periodCountUpSeconds)
    }

    private var activeDayCount: Int {
        rangeEntries.filter { $0.stat.hasFocus }.count
    }

    private var averageSeconds: Int {
        guard activeDayCount > 0 else { return 0 }
        return periodFocusSeconds / activeDayCount
    }

    private var periodSessions: Int {
        rangeEntries.reduce(0) { $0 + $1.stat.countdownSessions + $1.stat.countUpSessions }
    }

    private var summary: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("总专注")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text(formatMinutes(minutes(periodFocusSeconds)))
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if ui.period != .day {
                    Text("日均 \(formatMinutes(minutes(averageSeconds)))")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            HStack(spacing: 0) {
                Text("倒计时 \(formatMinutes(minutes(periodCountdownSeconds)))  ·  正计时 \(formatMinutes(minutes(periodCountUpSeconds)))")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Text("共 \(periodSessions) 次")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 图表

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(ui.period == .day ? "时段专注（分钟）" : "专注时段")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 8) {
                    legendDot(.ringGreen, "倒计时")
                    legendDot(.ringBlue, "正计时")
                }
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            }

            if ui.period == .day {
                dayChart
            } else {
                timelineChart
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
        }
    }

    private func color(for kind: FocusKind) -> Color {
        kind == .countdown ? .ringGreen : .ringBlue
    }

    // MARK: - 周 / 月时间轴

    private var timelineChart: some View {
        let days = rangeEntries
        return GeometryReader { geo in
            let axisWidth: CGFloat = 32
            let bottomHeight: CGFloat = 16
            let plotWidth = max(1, geo.size.width - axisWidth)
            let plotHeight = max(1, geo.size.height - bottomHeight)
            let columnWidth = plotWidth / CGFloat(max(days.count, 1))
            let hourLabels = ["00:00", "06:00", "12:00", "18:00", "24:00"]

            ZStack(alignment: .topLeading) {
                ForEach(0..<5, id: \.self) { index in
                    let y = plotHeight * CGFloat(index) / 4
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: plotWidth, height: 1)
                        .offset(x: axisWidth, y: y)
                    Text(hourLabels[index])
                        .font(.system(size: 8))
                        .foregroundStyle(.secondary)
                        .frame(width: axisWidth - 4, alignment: .trailing)
                        .offset(x: 0, y: y - 5)
                }

                ForEach(Array(days.enumerated()), id: \.element.id) { index, entry in
                    let xCenter = axisWidth + columnWidth * (CGFloat(index) + 0.5)
                    let barWidth = max(2, min(columnWidth * 0.55, 18))

                    ForEach(blocks(for: entry)) { block in
                        let yStart = plotHeight * block.start
                        let yEnd = plotHeight * block.end
                        RoundedRectangle(cornerRadius: min(barWidth / 2, 3), style: .continuous)
                            .fill(color(for: block.kind))
                            .frame(width: barWidth, height: max(2, yEnd - yStart))
                            .offset(x: xCenter - barWidth / 2, y: yStart)
                    }

                    if shouldShowDateLabel(index: index, count: days.count) {
                        let labelWidth = ui.period == .month ? 28.0 : columnWidth
                        Text(dateLabel(for: entry))
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(width: labelWidth)
                            .offset(x: xCenter - labelWidth / 2, y: plotHeight + 3)
                    }
                }
            }
        }
        .frame(height: 208)
    }

    private func blocks(for entry: DayEntry) -> [TimelineBlock] {
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: entry.date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let dayLength = dayEnd.timeIntervalSince(dayStart)
        guard dayLength > 0 else { return [] }

        var result: [TimelineBlock] = []
        for record in store.records where record.end > dayStart && record.start < dayEnd {
            let start = max(record.start, dayStart)
            let end = min(record.end, dayEnd)
            guard end > start else { continue }
            let startFraction = CGFloat(start.timeIntervalSince(dayStart) / dayLength)
            let endFraction = CGFloat(end.timeIntervalSince(dayStart) / dayLength)
            result.append(TimelineBlock(id: record.id, start: startFraction, end: endFraction, kind: record.kind))
        }
        return result
    }

    private func shouldShowDateLabel(index: Int, count: Int) -> Bool {
        if ui.period == .month { return index == 0 || index % 7 == 0 }
        return true
    }

    private func dateLabel(for entry: DayEntry) -> String {
        if ui.period == .month { return Self.monthDayFormatter.string(from: entry.date) }
        return Self.weekdayFormatter.string(from: entry.date)
    }

    // MARK: - 日：横轴时间、纵轴专注时长

    private var dayChart: some View {
        let date = rangeEntries.first?.date ?? ui.anchor
        let buckets = hourBuckets(for: date)
        let maxSeconds = max(60.0, buckets.map { $0.total }.max() ?? 0)
        let niceMinutes = max(10, Int(ceil(maxSeconds / 60.0 / 10.0)) * 10)
        let scaleSeconds = Double(niceMinutes) * 60
        return GeometryReader { geo in
            let left: CGFloat = 26
            let bottom: CGFloat = 16
            let plotWidth = max(1, geo.size.width - left)
            let plotHeight = max(1, geo.size.height - bottom)
            let columnWidth = plotWidth / 24

            ZStack(alignment: .topLeading) {
                ForEach([0.0, 0.5, 1.0], id: \.self) { fraction in
                    let y = plotHeight * (1 - CGFloat(fraction))
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: plotWidth, height: 1)
                        .offset(x: left, y: y)
                    Text("\(Int(Double(niceMinutes) * fraction))")
                        .font(.system(size: 8))
                        .foregroundStyle(.secondary)
                        .frame(width: left - 4, alignment: .trailing)
                        .offset(x: 0, y: y - 5)
                }

                ForEach(0..<24, id: \.self) { hour in
                    let bucket = buckets[hour]
                    let totalHeight = plotHeight * CGFloat(bucket.total / scaleSeconds)
                    let barWidth = max(2, columnWidth * 0.55)
                    let x = left + columnWidth * CGFloat(hour) + (columnWidth - barWidth) / 2
                    let upHeight = bucket.total > 0 ? totalHeight * CGFloat(bucket.countUp / bucket.total) : 0
                    let downHeight = totalHeight - upHeight
                    VStack(spacing: 0) {
                        if upHeight > 0.1 {
                            Rectangle().fill(Color.ringBlue).frame(height: upHeight)
                        }
                        if downHeight > 0.1 {
                            Rectangle().fill(Color.ringGreen).frame(height: downHeight)
                        }
                    }
                    .frame(width: barWidth, height: totalHeight, alignment: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: 1.5, style: .continuous))
                    .offset(x: x, y: plotHeight - totalHeight)

                    if hour % 6 == 0 {
                        Text(String(format: "%02d", hour))
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                            .offset(x: left + columnWidth * CGFloat(hour) - 10, y: plotHeight + 3)
                    }
                }

                Text("24")
                    .font(.system(size: 8))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                    .offset(x: left + plotWidth - 10, y: plotHeight + 3)
            }
        }
        .frame(height: 208)
    }

    private func hourBuckets(for date: Date) -> [HourBucket] {
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            return Array(repeating: HourBucket(), count: 24)
        }
        var buckets = Array(repeating: HourBucket(), count: 24)

        for record in store.records where record.end > dayStart && record.start < dayEnd {
            let clipStart = max(record.start, dayStart)
            let clipEnd = min(record.end, dayEnd)
            var cursor = clipStart
            while cursor < clipEnd {
                let hour = calendar.component(.hour, from: cursor)
                let components = calendar.dateComponents([.year, .month, .day, .hour], from: cursor)
                guard let hourStart = calendar.date(from: components),
                      let nextHour = calendar.date(byAdding: .hour, value: 1, to: hourStart) else { break }
                let segmentEnd = min(clipEnd, nextHour)
                let seconds = segmentEnd.timeIntervalSince(cursor)
                if hour >= 0 && hour < 24 {
                    if record.kind == .countdown {
                        buckets[hour].countdown += seconds
                    } else {
                        buckets[hour].countUp += seconds
                    }
                }
                guard segmentEnd > cursor else { break }
                cursor = segmentEnd
            }
        }
        return buckets
    }

    private func minutes(_ seconds: Int) -> Int {
        Int((Double(seconds) / 60).rounded())
    }
}
