import Foundation
import Combine

struct DayStat: Codable {
    var pomodoros: Int = 0
    var focusMinutes: Int = 0
    var rests: Int = 0
    var countUpSessions: Int = 0
    var countUpMinutes: Int = 0
    var restMinutes: Int = 0
    var longRests: Int = 0
    /// 以秒为准的精确累计，避免多次短会话各自四舍五入造成误差
    var focusSeconds: Int = 0
    var countUpSeconds: Int = 0
    var restSeconds: Int = 0

    init() {}

    enum CodingKeys: String, CodingKey {
        case pomodoros, focusMinutes, rests, countUpSessions, countUpMinutes
        case restMinutes, longRests, focusSeconds, countUpSeconds, restSeconds
    }

    /// 兼容旧数据：没有秒/休息细分字段时从分钟字段推算
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pomodoros = try container.decodeIfPresent(Int.self, forKey: .pomodoros) ?? 0
        focusMinutes = try container.decodeIfPresent(Int.self, forKey: .focusMinutes) ?? 0
        rests = try container.decodeIfPresent(Int.self, forKey: .rests) ?? 0
        countUpSessions = try container.decodeIfPresent(Int.self, forKey: .countUpSessions) ?? 0
        countUpMinutes = try container.decodeIfPresent(Int.self, forKey: .countUpMinutes) ?? 0
        restMinutes = try container.decodeIfPresent(Int.self, forKey: .restMinutes) ?? 0
        longRests = try container.decodeIfPresent(Int.self, forKey: .longRests) ?? 0
        focusSeconds = try container.decodeIfPresent(Int.self, forKey: .focusSeconds) ?? focusMinutes * 60
        countUpSeconds = try container.decodeIfPresent(Int.self, forKey: .countUpSeconds) ?? countUpMinutes * 60
        restSeconds = try container.decodeIfPresent(Int.self, forKey: .restSeconds) ?? restMinutes * 60
    }

    mutating func syncMinutes() {
        focusMinutes = Int((Double(focusSeconds) / 60).rounded())
        countUpMinutes = Int((Double(countUpSeconds) / 60).rounded())
        restMinutes = Int((Double(restSeconds) / 60).rounded())
    }

    var hasFocus: Bool { pomodoros > 0 || countUpSessions > 0 || focusSeconds > 0 }
    var hasAnyActivity: Bool { hasFocus || rests > 0 || restSeconds > 0 }
    var shortRests: Int { max(0, rests - longRests) }
    var countdownSeconds: Int { max(0, focusSeconds - countUpSeconds) }
}

struct DayEntry: Identifiable {
    let id: String
    let date: Date
    let stat: DayStat
}

/// 按天累计的专注统计，存成一个小 JSON 文件。
final class StatsStore: ObservableObject {
    static let shared = StatsStore()

    @Published private(set) var days: [String: DayStat] = [:]

    private let fileURL: URL
    private let keyFormatter: DateFormatter

    private init() {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
        let dir = base.appendingPathComponent("TomatoRing", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("stats.json")

        keyFormatter = DateFormatter()
        keyFormatter.dateFormat = "yyyy-MM-dd"
        keyFormatter.locale = Locale(identifier: "en_US_POSIX")
        keyFormatter.timeZone = .current

        load()
    }

    // MARK: - 读取

    var today: DayStat { days[key(for: Date())] ?? DayStat() }

    var totalFocusSeconds: Int { days.values.reduce(0) { $0 + $1.focusSeconds } }
    var totalCountUpSeconds: Int { days.values.reduce(0) { $0 + $1.countUpSeconds } }
    var totalRestSeconds: Int { days.values.reduce(0) { $0 + $1.restSeconds } }
    var totalRestSessions: Int { days.values.reduce(0) { $0 + $1.rests } }
    var totalLongRests: Int { days.values.reduce(0) { $0 + $1.longRests } }
    var totalRestMinutes: Int { Int((Double(totalRestSeconds) / 60).rounded()) }
    var totalFocusMinutes: Int { Int((Double(totalFocusSeconds) / 60).rounded()) }
    var totalCountUpMinutes: Int { Int((Double(totalCountUpSeconds) / 60).rounded()) }
    var totalPomodoros: Int { days.values.reduce(0) { $0 + $1.pomodoros } }
    var totalCountUpSessions: Int { days.values.reduce(0) { $0 + $1.countUpSessions } }

    /// 记录天数：有任何专注或休息记录的日子
    var activeDays: Int { days.values.filter { $0.hasAnyActivity }.count }
    var focusDays: Int { days.values.filter { $0.hasFocus }.count }
    var averageFocusMinutes: Int {
        guard focusDays > 0 else { return 0 }
        return Int((Double(totalFocusMinutes) / Double(focusDays)).rounded())
    }

    /// 最近 7 天（含今天）的合计
    var weekFocusSeconds: Int { recent(7).reduce(0) { $0 + $1.stat.focusSeconds } }
    var weekPomodoros: Int { recent(7).reduce(0) { $0 + $1.stat.pomodoros } }
    var weekCountUpSessions: Int { recent(7).reduce(0) { $0 + $1.stat.countUpSessions } }

    /// 连续专注天数（今天没有记录时从昨天往前数）
    var currentStreak: Int {
        let calendar = Calendar.current
        let focusDates = Set(focusDayDates)
        var day = calendar.startOfDay(for: Date())
        if !focusDates.contains(day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
            if !focusDates.contains(day) { return 0 }
        }
        var streak = 0
        while focusDates.contains(day) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return streak
    }

    var longestStreak: Int {
        let calendar = Calendar.current
        let dates = Set(focusDayDates).sorted()
        guard !dates.isEmpty else { return 0 }
        var longest = 1
        var current = 1
        for index in 1..<dates.count {
            if let next = calendar.date(byAdding: .day, value: 1, to: dates[index - 1]),
               calendar.isDate(next, inSameDayAs: dates[index]) {
                current += 1
                longest = max(longest, current)
            } else {
                current = 1
            }
        }
        return longest
    }

    private var focusDayDates: [Date] {
        let calendar = Calendar.current
        return days.filter { $0.value.hasFocus }.compactMap { key, _ in
            guard let date = keyFormatter.date(from: key) else { return nil }
            return calendar.startOfDay(for: date)
        }
    }

    /// 最近 count 天
    func recent(_ count: Int = 7) -> [DayEntry] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (0..<count).reversed().compactMap { offset -> DayEntry? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = keyFormatter.string(from: date)
            return DayEntry(id: key, date: date, stat: days[key] ?? DayStat())
        }
    }

    // MARK: - 写入

    func addPomodoro(seconds: Int) {
        mutate { stat in
            stat.pomodoros += 1
            stat.focusSeconds += max(0, seconds)
        }
    }

    /// 正计时结束：计入专注秒数，同时单独累计次数和正计时时长
    func addCountUp(seconds: Int) {
        mutate { stat in
            stat.countUpSessions += 1
            stat.countUpSeconds += max(0, seconds)
            stat.focusSeconds += max(0, seconds)
        }
    }

    func addRest(seconds: Int, long: Bool) {
        mutate { stat in
            stat.rests += 1
            stat.restSeconds += max(0, seconds)
            if long { stat.longRests += 1 }
        }
    }

    func reset() {
        days = [:]
        save()
    }

    private func mutate(_ change: (inout DayStat) -> Void) {
        let key = key(for: Date())
        var stat = days[key] ?? DayStat()
        change(&stat)
        stat.syncMinutes()
        days[key] = stat
        save()
    }

    private func key(for date: Date) -> String {
        keyFormatter.string(from: date)
    }

    // MARK: - 持久化

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        guard let decoded = try? JSONDecoder().decode([String: DayStat].self, from: data) else { return }
        days = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(days) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
