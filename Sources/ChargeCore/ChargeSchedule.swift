import Foundation

/// 定时任务可触发的固定动作。
public enum ScheduledAction: String, CaseIterable, Codable {
    case setLimit, calibrate, topUp, pause, discharge
}

/// 以开始日和本地日历为基准的重复方式。
public enum TaskRecurrence: String, CaseIterable, Codable {
    case daily, weekdays, weekly, biweekly, monthly, once
}

/// 可在应用重启后恢复的定时配置和最近一次触发时刻。
public struct ChargeTask: Codable, Identifiable {
    public var id = UUID()
    public var name: String
    public var start: Date
    public var recurrence: TaskRecurrence
    public var action: ScheduledAction
    public var percent: Int = 80
    public var weekdays: Set<Int> = []
    public var enabled = true
    public var lastOccurrence: Date?

    /// 建立指定起点的任务，由表单继续设置百分比和星期。
    public init(name: String, start: Date, recurrence: TaskRecurrence, action: ScheduledAction) {
        self.name = name
        self.start = start
        self.recurrence = recurrence
        self.action = action
    }

    /// 找到最近一个到期且尚未登记的时刻，每次恢复最多补跑一次。
    public func due(at now: Date, notBefore: Date?, calendar: Calendar = .current) -> Date? {
        guard enabled, start <= now else { return nil }
        let floor = max(start, notBefore ?? start)
        if recurrence == .once { return floor <= start && lastOccurrence == nil ? start : nil }

        let first = calendar.startOfDay(for: start)
        let today = calendar.startOfDay(for: now)
        let time = calendar.dateComponents([.hour, .minute, .second], from: start)
        for offset in 0...62 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today), day >= first,
                  let candidate = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                                second: time.second ?? 0, of: day),
                  calendar.isDate(candidate, inSameDayAs: day) else { continue }
            if candidate < floor || candidate <= (lastOccurrence ?? .distantPast) { return nil }
            guard candidate <= now else { continue }
            let days = calendar.dateComponents([.day], from: first, to: day).day ?? 0
            if matches(day, days: days, calendar: calendar) { return candidate }
        }
        return nil
    }

    /// 判断这一天是否落在开始日期约束的重复规则内。
    private func matches(_ day: Date, days: Int, calendar: Calendar) -> Bool {
        switch recurrence {
        case .daily: true
        case .weekdays: weekdays.contains(calendar.component(.weekday, from: day))
        case .weekly: days.isMultiple(of: 7)
        case .biweekly: days.isMultiple(of: 14)
        case .monthly: calendar.component(.day, from: day) == calendar.component(.day, from: start)
        case .once: false
        }
    }
}

/// 助手未回执时保留可见的未知结果，避免重启后重复执行一次性动作。
public enum TaskRunOutcome: String, Codable {
    case pending, succeeded, failed, unconfirmed
}

/// 一次调度执行的结果。
public struct TaskRunRecord: Codable, Identifiable {
    public let id: UUID
    public let time: Date
    public let name: String
    public let action: ScheduledAction
    public var outcome: TaskRunOutcome

    /// 领取任务时先写入待确认记录，再发送控制请求。
    public init(time: Date, task: ChargeTask, outcome: TaskRunOutcome) {
        id = UUID()
        self.time = time
        name = task.name
        action = task.action
        self.outcome = outcome
    }
}

/// 在同一个原子文件中保存领取记录和任务配置。
public struct ScheduleState: Codable {
    public let tasks: [ChargeTask]
    public let runs: [TaskRunRecord]

    /// 将列表和历史作为一个提交单元保存。
    public init(tasks: [ChargeTask], runs: [TaskRunRecord]) {
        self.tasks = tasks
        self.runs = runs
    }
}
