import AppKit
import Combine
import Foundation

/// 专注环核心：idle → work → rest → (work | idle) 的状态机 + 基于结束时刻的计时。
final class TimerEngine: ObservableObject {
    static let shared = TimerEngine()

    enum Phase: Equatable {
        case idle
        case work
        case rest

        var isRest: Bool { self == .rest }

        var title: String {
            switch self {
            case .idle: return "待开始"
            case .work: return "专注"
            case .rest: return "休息"
            }
        }

        var accent: NSColor {
            switch self {
            case .work, .idle: return .ringGreen
            case .rest: return .ringBlue
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var paused = false
    @Published private(set) var remaining: Double = 0
    @Published private(set) var total: Double = 0

    /// 0…1，已过去的比例（圆环填充量）
    var progress: Double {
        guard total > 0 else { return 0 }
        if isCountUp {
            let lapElapsed = remaining.truncatingRemainder(dividingBy: countUpLapSeconds)
            return min(max(lapElapsed / countUpLapSeconds, 0), 1)
        }
        return min(max(1 - remaining / total, 0), 1)
    }

    var isActive: Bool { phase != .idle }
    var isRunning: Bool { isActive && !paused }
    var isCountUp: Bool { settings.countUpMode }

    var timeText: String {
        if phase == .idle {
            if isCountUp { return formatDuration(0) }
            return formatDuration(Double(max(1, settings.workMinutes) * 60))
        }
        return formatDuration(remaining)
    }

    /// 每次 tick 或状态变化后通知外部刷新菜单栏
    var onUpdate: (() -> Void)?

    private let settings = Settings.shared
    private let stats = StatsStore.shared
    private var endsAt: Date?
    private var timer: DispatchSourceTimer?
    private var countUpStart: Date?
    private var countUpAccumulated: Double = 0
    /// 正计时一圈的长度（来自设置）
    private var countUpLapSeconds: Double {
        Double(max(1, settings.countUpLapMinutes)) * 60
    }

    /// 当前专注会话的有效时间段（暂停不计入）
    private var focusSegments: [FocusSegment] = []
    private var segmentStart: Date?

    private init() {}

    // MARK: - 控制

    func toggle() {
        Notifier.shared.requestAuthorizationIfNeeded()
        switch phase {
        case .idle:
            if isCountUp { startCountUp() } else { startWork() }
        default:
            if isCountUp {
                paused ? resumeCountUp() : pauseCountUp()
            } else {
                paused ? resume() : pause()
            }
        }
    }

    /// 休息中 → 直接进入下一轮专注；专注中 → 放弃本轮
    func skip() {
        switch phase {
        case .rest:
            startWork()
        case .work:
            abandon()
        case .idle:
            break
        }
    }

    func reset() {
        abandon()
    }

    // MARK: - 时间段记录

    private func openSegment() {
        guard segmentStart == nil else { return }
        segmentStart = Date()
    }

    private func closeSegment(at end: Date = Date()) {
        if let start = segmentStart, end > start {
            focusSegments.append(FocusSegment(start: start, end: end))
        }
        segmentStart = nil
    }

    private func resetSegments() {
        focusSegments = []
        segmentStart = nil
    }

    // MARK: - 状态迁移

    private func startWork() {
        phase = .work
        resetSegments()
        openSegment()
        begin(seconds: Double(max(1, settings.workMinutes)) * 60)
    }

    // MARK: - 正计时

    private func startCountUp() {
        phase = .work
        total = countUpLapSeconds
        countUpAccumulated = 0
        countUpStart = Date()
        remaining = 0
        paused = false
        resetSegments()
        openSegment()
        startTimer()
        notifyUpdate()
    }

    private var countUpElapsed: Double {
        countUpAccumulated + (countUpStart.map { Date().timeIntervalSince($0) } ?? 0)
    }

    private func pauseCountUp() {
        closeSegment()
        countUpAccumulated = countUpElapsed
        countUpStart = nil
        paused = true
        remaining = countUpAccumulated
        stopTimer()
        notifyUpdate()
    }

    private func resumeCountUp() {
        countUpStart = Date()
        paused = false
        openSegment()
        startTimer()
        notifyUpdate()
    }

    /// 结束正计时并记入统计（按秒记录，不足一分钟的短会话也保留）
    func finishCountUp() {
        guard isCountUp, isActive else { return }
        let elapsed = countUpElapsed
        closeSegment(at: Date())
        stopTimer()
        remaining = elapsed
        let seconds = Int(elapsed.rounded())
        if seconds > 0 {
            stats.addCountUp(seconds: seconds, segments: focusSegments)
            let body = seconds >= 60
                ? "已专注 \(Int((Double(seconds) / 60).rounded())) 分钟"
                : "已专注 \(seconds) 秒"
            Notifier.shared.post(title: "正计时结束", body: body)
        }
        Sound.play()
        abandon()
    }

    private func startRest() {
        phase = .rest
        let seconds = Double(max(1, settings.restMinutes)) * 60
        let restText = "休息 \(settings.restMinutes) 分钟"
        begin(seconds: seconds)
        AppDelegate.shared?.yieldFrontmostForNotification()
        Notifier.shared.post(
            title: "专注完成",
            body: restText,
            category: Notifier.restCategory
        )
    }

    private func abandon() {
        stopTimer()
        phase = .idle
        paused = false
        remaining = 0
        total = 0
        endsAt = nil
        countUpStart = nil
        countUpAccumulated = 0
        resetSegments()
        notifyUpdate()
    }

    private func begin(seconds: Double) {
        total = seconds
        remaining = seconds
        endsAt = Date().addingTimeInterval(seconds)
        paused = false
        startTimer()
        notifyUpdate()
    }

    private func pause() {
        if phase == .work { closeSegment() }
        remaining = liveRemaining
        endsAt = nil
        paused = true
        stopTimer()
        notifyUpdate()
    }

    private func resume() {
        guard remaining > 0 else { return }
        if phase == .work { openSegment() }
        endsAt = Date().addingTimeInterval(remaining)
        paused = false
        startTimer()
        notifyUpdate()
    }

    // MARK: - 计时

    private var liveRemaining: Double {
        guard let endsAt else { return remaining }
        return max(0, endsAt.timeIntervalSinceNow)
    }

    private func startTimer() {
        stopTimer()
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now(), repeating: .milliseconds(200), leeway: .milliseconds(40))
        source.setEventHandler { [weak self] in self?.tick() }
        source.resume()
        timer = source
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        if isCountUp {
            guard phase == .work, countUpStart != nil else { return }
            remaining = countUpElapsed
            notifyUpdate()
            return
        }
        guard endsAt != nil else { return }
        remaining = liveRemaining
        if remaining <= 0 {
            finishPhase(overshoot: -remaining)
        } else {
            notifyUpdate()
        }
    }

    private func finishPhase(overshoot: Double) {
        stopTimer()
        let finished = phase
        // 睡眠/休眠导致大幅超时：这轮仍计入统计，但不再连续推进
        let sleptThrough = overshoot > 180

        switch finished {
        case .work:
            let finishDate = endsAt ?? Date()
            closeSegment(at: finishDate)
            let segments = focusSegments
            resetSegments()
            stats.addCountdown(seconds: max(1, Int(total.rounded())), segments: segments)
            if sleptThrough {
                abandon()
                return
            }
            Sound.play()
            startRest()
        case .rest:
            stats.addRest(seconds: max(1, Int(total.rounded())))
            if sleptThrough {
                abandon()
                return
            }
            Sound.play()
            AppDelegate.shared?.yieldFrontmostForNotification()
            Notifier.shared.post(
                title: "休息结束",
                body: "专注 \(settings.workMinutes) 分钟",
                category: Notifier.restFinishedCategory
            )
            if settings.stopAfterRest {
                abandon()
            } else {
                startWork()
            }
        case .idle:
            break
        }
    }

    private func notifyUpdate() {
        onUpdate?()
    }

    // MARK: - 展示

    var phaseLabel: String {
        if paused { return "暂停" }
        if isCountUp && phase == .work { return "正计时" }
        return phase.title
    }

    /// 正计时已完成的圈数（每满一圈显示一次）
    var countUpHours: Int {
        guard isCountUp else { return 0 }
        return max(0, Int(remaining / countUpLapSeconds))
    }

    var sessionText: String {
        if isCountUp {
            return "每 \(settings.countUpLapMinutes) 分钟一圈"
        }
        return "专注 \(settings.workMinutes) 分钟 · 休息 \(settings.restMinutes) 分钟"
    }

    var primaryActionTitle: String {
        if phase == .idle { return "开始" }
        return paused ? "继续" : "暂停"
    }

    var secondaryActionTitle: String {
        phase.isRest ? "跳过休息" : "放弃"
    }
}
