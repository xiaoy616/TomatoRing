import Foundation
import Combine

struct DayStat: Codable {
    var countdownSessions: Int = 0
    var focusMinutes: Int = 0
    var rests: Int = 0
    var countUpSessions: Int = 0
    var countUpMinutes: Int = 0
    var restMinutes: Int = 0
    /// 以秒为准的精确累计，避免多次短会话各自四舍五入造成误差
    var focusSeconds: Int = 0
    var countUpSeconds: Int = 0
    var restSeconds: Int = 0

    init() {}

    enum CodingKeys: String, CodingKey {
        case countdownSessions, focusMinutes, rests, countUpSessions, countUpMinutes
        case restMinutes, focusSeconds, countUpSeconds, restSeconds
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int?
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { self.intValue = intValue; self.stringValue = String(intValue) }
    }

    /// 兼容旧数据：从旧的 pomodoros 字段、分钟字段推算
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try? decoder.container(keyedBy: AnyKey.self)
        let legacyCountdown = (try? legacy?.decodeIfPresent(Int.self, forKey: AnyKey(stringValue: "pomodoros")!)) ?? 0
        countdownSessions = try container.decodeIfPresent(Int.self, forKey: .countdownSessions) ?? legacyCountdown
        focusMinutes = try container.decodeIfPresent(Int.self, forKey: .focusMinutes) ?? 0
        rests = try container.decodeIfPresent(Int.self, forKey: .rests) ?? 0
        countUpSessions = try container.decodeIfPresent(Int.self, forKey: .countUpSessions) ?? 0
        countUpMinutes = try container.decodeIfPresent(Int.self, forKey: .countUpMinutes) ?? 0
        restMinutes = try container.decodeIfPresent(Int.self, forKey: .restMinutes) ?? 0
        focusSeconds = try container.decodeIfPresent(Int.self, forKey: .focusSeconds) ?? focusMinutes * 60
        countUpSeconds = try container.decodeIfPresent(Int.self, forKey: .countUpSeconds) ?? countUpMinutes * 60
        restSeconds = try container.decodeIfPresent(Int.self, forKey: .restSeconds) ?? restMinutes * 60
    }

    mutating func syncMinutes() {
        focusMinutes = Int((Double(focusSeconds) / 60).rounded())
        countUpMinutes = Int((Double(countUpSeconds) / 60).rounded())
        restMinutes = Int((Double(restSeconds) / 60).rounded())
    }

    var hasFocus: Bool { countdownSessions > 0 || countUpSessions > 0 || focusSeconds > 0 }
    var countdownSeconds: Int { max(0, focusSeconds - countUpSeconds) }
}

enum FocusKind: String, Codable {
    case countdown
    case countUp
}

struct FocusSegment {
    let start: Date
    let end: Date
}

struct FocusRecord: Codable, Identifiable {
    var id: UUID = UUID()
    var start: Date
    var end: Date
    var kind: FocusKind
}

struct DayEntry: Identifiable {
    let id: String
    let date: Date
    let stat: DayStat
}

/// 按天累计的专注统计 + 专注时间段，存成两个小 JSON 文件。
final class StatsStore: ObservableObject {
    static let shared = StatsStore()

    @Published private(set) var days: [String: DayStat] = [:]
    @Published private(set) var records: [FocusRecord] = []

    private let fileURL: URL
    private let recordsURL: URL
    private let keyFormatter: DateFormatter

    private init() {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
        let dir = base.appendingPathComponent("FocusLoop", isDirectory: true)
        let legacyDir = base.appendingPathComponent("TomatoRing", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // 首次运行时迁移旧版统计数据
        for name in ["stats.json", "records.json"] {
            let target = dir.appendingPathComponent(name)
            let source = legacyDir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: target.path),
               FileManager.default.fileExists(atPath: source.path) {
                try? FileManager.default.copyItem(at: source, to: target)
            }
        }

        fileURL = dir.appendingPathComponent("stats.json")
        recordsURL = dir.appendingPathComponent("records.json")

        keyFormatter = DateFormatter()
        keyFormatter.dateFormat = "yyyy-MM-dd"
        keyFormatter.locale = Locale(identifier: "en_US_POSIX")
        keyFormatter.timeZone = .current

        load()
        loadRecords()
    }

    // MARK: - 读取

    var today: DayStat { days[key(for: Date())] ?? DayStat() }

    var totalFocusSeconds: Int { days.values.reduce(0) { $0 + $1.focusSeconds } }
    var totalCountUpSeconds: Int { days.values.reduce(0) { $0 + $1.countUpSeconds } }
    var totalRestSeconds: Int { days.values.reduce(0) { $0 + $1.restSeconds } }
    var totalFocusMinutes: Int { Int((Double(totalFocusSeconds) / 60).rounded()) }
    var totalCountUpMinutes: Int { Int((Double(totalCountUpSeconds) / 60).rounded()) }
    var totalRestMinutes: Int { Int((Double(totalRestSeconds) / 60).rounded()) }
    var totalCountdownSessions: Int { days.values.reduce(0) { $0 + $1.countdownSessions } }
    var totalCountUpSessions: Int { days.values.reduce(0) { $0 + $1.countUpSessions } }
    var totalSessions: Int { totalCountdownSessions + totalCountUpSessions }
    var totalRestSessions: Int { days.values.reduce(0) { $0 + $1.rests } }

    /// 记录天数：有任何专注或休息记录的日子
    var activeDays: Int {
        days.values.filter { $0.hasFocus || $0.rests > 0 || $0.restSeconds > 0 }.count
    }
    var focusDays: Int { days.values.filter { $0.hasFocus }.count }
    var averageFocusMinutes: Int {
        guard focusDays > 0 else { return 0 }
        return Int((Double(totalFocusMinutes) / Double(focusDays)).rounded())
    }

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
            keyFormatter.timeZone = .current
            guard let date = keyFormatter.date(from: key) else { return nil }
            return calendar.startOfDay(for: date)
        }
    }

    /// 一个指定日期的统计
    func entry(for date: Date) -> DayEntry {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        let key = keyFormatter.string(from: day)
        return DayEntry(id: key, date: day, stat: days[key] ?? DayStat())
    }

    /// 截止到 end 的最近 count 天（含 end 当天）
    func entries(daysEnding end: Date, count: Int) -> [DayEntry] {
        let calendar = Calendar.current
        let endDay = calendar.startOfDay(for: end)
        return (0..<count).reversed().compactMap { offset -> DayEntry? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: endDay) else { return nil }
            return entry(for: date)
        }
    }

    func recent(_ count: Int = 7) -> [DayEntry] {
        entries(daysEnding: Date(), count: count)
    }

    // MARK: - 写入

    /// 倒计时完成一轮
    func addCountdown(seconds: Int, segments: [FocusSegment]) {
        mutate { stat in
            stat.countdownSessions += 1
            stat.focusSeconds += max(0, seconds)
        }
        appendRecords(segments, kind: .countdown)
    }

    /// 正计时结束：计入专注秒数，同时单独累计次数和正计时时长
    func addCountUp(seconds: Int, segments: [FocusSegment]) {
        mutate { stat in
            stat.countUpSessions += 1
            stat.countUpSeconds += max(0, seconds)
            stat.focusSeconds += max(0, seconds)
        }
        appendRecords(segments, kind: .countUp)
    }

    func addRest(seconds: Int) {
        mutate { stat in
            stat.rests += 1
            stat.restSeconds += max(0, seconds)
        }
    }

    func reset() {
        days = [:]
        records = []
        save()
        saveRecords()
    }

    private func appendRecords(_ segments: [FocusSegment], kind: FocusKind) {
        let new = segments
            .filter { $0.end > $0.start }
            .map { FocusRecord(start: $0.start, end: $0.end, kind: kind) }
        guard !new.isEmpty else { return }
        records.append(contentsOf: new)
        saveRecords()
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
        keyFormatter.timeZone = .current
        return keyFormatter.string(from: date)
    }

    // MARK: - 持久化

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        guard let decoded = try? JSONDecoder().decode([String: DayStat].self, from: data) else { return }
        days = decoded
    }

    private func loadRecords() {
        guard let data = try? Data(contentsOf: recordsURL) else { return }
        guard let decoded = try? JSONDecoder().decode([FocusRecord].self, from: data) else { return }
        records = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(days) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func saveRecords() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: recordsURL, options: .atomic)
    }
}
