import Foundation
import Combine

/// 所有偏好设置，直接绑定到 UserDefaults，改完立即落盘。
final class Settings: ObservableObject {
    static let shared = Settings()

    private let defaults = UserDefaults.standard
    private var isLoading = true

    @Published var workMinutes: Int = 45 {
        didSet { persist(workMinutes, "workMinutes", 1...180) }
    }
    @Published var restMinutes: Int = 10 {
        didSet { persist(restMinutes, "restMinutes", 1...120) }
    }
    /// 正计时每圈时长（分钟）
    @Published var countUpLapMinutes: Int = 60 {
        didSet { persist(countUpLapMinutes, "countUpLapMinutes", 1...1440) }
    }
    @Published var showMenuBarText: Bool = true {
        didSet { defaults.set(showMenuBarText, forKey: "showMenuBarText") }
    }
    @Published var soundEnabled: Bool = true {
        didSet { defaults.set(soundEnabled, forKey: "soundEnabled") }
    }
    /// 休息结束后回到空闲，而不是直接开始下一轮
    @Published var stopAfterRest: Bool = true {
        didSet { defaults.set(stopAfterRest, forKey: "stopAfterRest") }
    }
    /// 计时方式：false = 倒计时，true = 正计时
    @Published var countUpMode: Bool = false {
        didSet { defaults.set(countUpMode, forKey: "countUpMode") }
    }
    @Published var notificationsEnabled: Bool = true {
        didSet { defaults.set(notificationsEnabled, forKey: "notificationsEnabled") }
    }

    private init() {
        let d = defaults
        // 从旧版本迁移设置（旧 bundle id 的偏好域）
        let legacy = UserDefaults(suiteName: "local.tomatoring")

        workMinutes = Self.readInt(d, legacy, key: "workMinutes", legacyKey: "workMinutes", fallback: 45)
        restMinutes = Self.readInt(d, legacy, key: "restMinutes", legacyKey: "shortRestMinutes", fallback: 10)
        countUpLapMinutes = Self.readInt(d, legacy, key: "countUpLapMinutes", legacyKey: "countUpLapMinutes", fallback: 60)
        showMenuBarText = Self.readBool(d, legacy, key: "showMenuBarText", fallback: true)
        soundEnabled = Self.readBool(d, legacy, key: "soundEnabled", fallback: true)
        stopAfterRest = Self.readBool(d, legacy, key: "stopAfterRest", fallback: true)
        countUpMode = Self.readBool(d, legacy, key: "countUpMode", fallback: false)
        notificationsEnabled = Self.readBool(d, legacy, key: "notificationsEnabled", fallback: true)
        isLoading = false
        // 把迁移后的值写进新域，避免旧域被清理后丢设置
        d.set(workMinutes, forKey: "workMinutes")
        d.set(restMinutes, forKey: "restMinutes")
        d.set(countUpLapMinutes, forKey: "countUpLapMinutes")
        d.set(showMenuBarText, forKey: "showMenuBarText")
        d.set(soundEnabled, forKey: "soundEnabled")
        d.set(stopAfterRest, forKey: "stopAfterRest")
        d.set(countUpMode, forKey: "countUpMode")
        d.set(notificationsEnabled, forKey: "notificationsEnabled")
    }

    private static func readInt(_ d: UserDefaults, _ legacy: UserDefaults?, key: String, legacyKey: String, fallback: Int) -> Int {
        if let value = d.object(forKey: key) as? Int, value > 0 { return value }
        if let value = legacy?.object(forKey: legacyKey) as? Int, value > 0 { return value }
        return fallback
    }

    private static func readBool(_ d: UserDefaults, _ legacy: UserDefaults?, key: String, fallback: Bool) -> Bool {
        if let value = d.object(forKey: key) as? Bool { return value }
        if let value = legacy?.object(forKey: key) as? Bool { return value }
        return fallback
    }

    private func persist(_ value: Int, _ key: String, _ range: ClosedRange<Int>) {
        guard !isLoading else { return }
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        defaults.set(clamped, forKey: key)
        guard clamped != value else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch key {
            case "workMinutes": self.workMinutes = clamped
            case "restMinutes": self.restMinutes = clamped
            case "countUpLapMinutes": self.countUpLapMinutes = clamped
            default: break
            }
        }
    }
}
