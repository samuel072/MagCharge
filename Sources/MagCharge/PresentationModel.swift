import ChargeCore
import Foundation

extension AppModel {
    /// 每处标签可根据用户设置选择中英文。
    func text(_ chinese: String, _ english: String) -> String { options.english ? english : chinese }

    /// 显示设置选择的百分比，控制策略仍使用系统标准电量。
    var displayPercent: Int? {
        options.hardwarePercentage ? battery?.hardwarePercent ?? batteryPercent : batteryPercent
    }

    /// 仪表盘和统计页使用同一健康度口径，估算值带有来源说明。
    var healthValue: String? {
        guard let health = BatteryHealthReading(systemPercent: systemHealthPercent,
                                                capacityEstimate: battery?.estimatedHealthPercent) else { return nil }
        switch health {
        case .system(let percent): return "\(percent)%"
        case .estimate(let percent):
            let value = percent.formatted(.number.precision(.fractionLength(1)))
            return text("\(value)%（容量估算）", "\(value)% (estimate)")
        }
    }

    /// 控制临时动作前需要存在电池并确认新版助手正在管理。
    var canOperate: Bool { !busy && battery != nil && status.active && (isMock || helperProtocolVersion >= 2) }

    /// 显示错误、旧助手和硬件不可用信息。
    var warning: String? {
        if battery == nil { return text("此设备无法读取可管理的电池。", "No controllable battery was detected.") }
        if let connectionMessage { return connectionMessage }
        if let message = status.message { return message }
        if helperAvailable && !isMock && helperProtocolVersion < 2 {
            return text("请更新后台助手以启用充电控制。", "Update the helper to enable charge controls.")
        }
        if status.active, status.policyState == .charging, status.powerState == .holding,
           let percent = status.percent, percent >= 80, let target = status.target, percent < target {
            return text("实际电量低于目标且系统已停充。请检查 macOS 优化电池充电设置。",
                        "macOS has paused charging below the requested limit. Check Optimized Battery Charging.")
        }
        return nil
    }

    /// 通过同一份观测数据翻译四种供电状态。
    var powerTitle: String {
        switch powerState {
        case .charging: text("已接电源 · 充电中", "On AC · Charging")
        case .holding: text("已接电源 · 暂停充电", "On AC · Not charging")
        case .discharging: text("已接电源 · 电池放电", "Plugged in · Discharging")
        case .unplugged: text("未接电源 · 电池供电", "On battery")
        case nil: text("等待电池状态", "Waiting for battery")
        }
    }

    /// 显示当前策略以及助手回读的目标电量。
    var policyTitle: String {
        let limit = status.target ?? settings.limit
        guard status.active else { return text("充电由 macOS 管理", "Charging managed by macOS") }
        switch status.policyState {
        case .charging: return text("充电至 \(limit)%", "Charging to \(limit)%")
        case .limited: return text("已暂停充电 · 上限 \(limit)%", "Charging paused · Limit \(limit)%")
        case .sailing: return text("航行中 · \(settings.resumeAt)% 时续充", "Sailing · Resumes at \(settings.resumeAt)%")
        case .discharging: return text("正在放电 · 目标 \(limit)%", "Discharging · Target \(limit)%")
        case .heatPaused: return text("过热保护 · 已暂停充电", "Heat protection · Charging paused")
        case .calibrating: return status.stage.map(calibrationTitle) ?? text("正在校准", "Calibrating")
        case .toppingUp: return text("一键充满 · 目标 100%", "Top-up · Target 100%")
        case .sleepingHold: return text("睡眠停充", "Sleep hold")
        default: return text("限制为 \(limit)% · 等待电源", "Limit \(limit)% · Awaiting power")
        }
    }

    /// 将校准阶段的技术标识转换为界面名称。
    func calibrationTitle(_ stage: ChargeStage) -> String {
        switch stage {
        case .discharging: text("放电至 15%", "Discharge to 15%")
        case .charging: text("充至 100%", "Charge to 100%")
        case .holdingFull: text("保持满电 1 小时", "Stay full for one hour")
        case .returning: text("回到原充电上限", "Return to the original limit")
        case .completed: text("完成", "Complete")
        }
    }

    /// 在真实或模拟时钟上计算剩余时间。
    var clock: Date { isMock ? mockTime : .now }

    /// 向上取整到下一秒。
    func seconds(until deadline: Date) -> Int { max(0, Int(ceil(deadline.timeIntervalSince(clock)))) }

    /// 用当前电流估算主动放电剩余时间，遥测不足时隐藏估计。
    var estimatedDischarge: Duration? {
        guard status.mode == .discharging, let battery, let current = battery.current, current < -0.1,
              let capacity = battery.maximumCapacity, let target = status.target else { return nil }
        let difference = max(0, battery.sample.percent - target)
        return .seconds(Double(difference * capacity) * 0.036 / -current)
    }

    /// 判断是否仍在执行校准。
    var calibrating: Bool { status.operation == .calibrate && status.stage != .completed }

    /// 在当前上限和充满间切换，跳过正在执行的校准。
    func toggleTopUp() {
        guard canOperate, !calibrating else { return }
        let full = status.operation == .topUp && (status.stage != .completed || settings.keepTopUpFull)
        runOperation(full ? nil : .topUp)
    }

    /// 开始或取消手动放电。
    func toggleDischarge() {
        guard canOperate, !calibrating else { return }
        runOperation(status.operation == .discharge && status.stage != .completed ? nil : .discharge)
    }

    /// 重置偏好前先移除用户启用的登录项。
    func resetDefaults() {
        if options.startAtLogin { setLogin(false) }
        let login = options.startAtLogin
        options = AppOptions()
        options.startAtLogin = login
        settings = ChargeSettings()
    }
}
