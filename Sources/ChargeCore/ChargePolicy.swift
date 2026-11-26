import Foundation

/// 保存由菜单栏编辑、由助手校验的充电设置。
public struct ChargeSettings: Equatable, Codable {
    public static let limits = 20...100
    public static let heatLimits = 30...45
    public static let sailingRanges = 1...20

    public var limit: Int
    public var autoDischarge: Bool
    public var heatProtection: Bool
    public var maximumTemperatureCelsius: Int
    public var sailingMode: Bool
    public var sailingRange: Int
    public var magSafeControl: Bool
    public var stopChargingWhileSleeping: Bool
    public var dischargeTarget: Int?
    public var keepTopUpFull: Bool
    public var allowClamshellDischarge: Bool
    public var preventIdleSleepBeforeLimit: Bool

    /// 构造用户设置。长期策略和临时操作的偏好使用同一份可迁移数据。
    public init(limit: Int = 65, autoDischarge: Bool = false, heatProtection: Bool = false,
                maximumTemperatureCelsius: Int = 35, sailingMode: Bool = false,
                sailingRange: Int = 5, magSafeControl: Bool = true, stopChargingWhileSleeping: Bool = false,
                dischargeTarget: Int? = nil, keepTopUpFull: Bool = false, allowClamshellDischarge: Bool = false,
                preventIdleSleepBeforeLimit: Bool = false) {
        self.limit = limit
        self.autoDischarge = autoDischarge
        self.heatProtection = heatProtection
        self.maximumTemperatureCelsius = maximumTemperatureCelsius
        self.sailingMode = sailingMode
        self.sailingRange = sailingRange
        self.magSafeControl = magSafeControl
        self.stopChargingWhileSleeping = stopChargingWhileSleeping
        self.dischargeTarget = dischargeTarget
        self.keepTopUpFull = keepTopUpFull
        self.allowClamshellDischarge = allowClamshellDischarge
        self.preventIdleSleepBeforeLimit = preventIdleSleepBeforeLimit
    }

    private enum CodingKeys: String, CodingKey {
        case limit, autoDischarge, heatProtection, maximumTemperatureCelsius, sailingMode, sailingRange
        case magSafeControl, stopChargingWhileSleeping, dischargeTarget, keepTopUpFull, allowClamshellDischarge
        case preventIdleSleepBeforeLimit
    }

    private enum LegacyKeys: String, CodingKey { case sailingMinimum, sailingMaximum }

    /// 保留旧版航行时真正生效的上限，并把独立下限转换为区间。
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        let sailing = try values.decodeIfPresent(Bool.self, forKey: .sailingMode) ?? false
        let oldLower = try legacy.decodeIfPresent(Int.self, forKey: .sailingMinimum)
        let oldUpper = try legacy.decodeIfPresent(Int.self, forKey: .sailingMaximum)
        let oldRange = oldLower.flatMap { lower in
            oldUpper.flatMap { upper in
                guard Self.limits.contains(lower), Self.limits.contains(upper) else { return nil as Int? }
                return min(20, max(1, upper - lower))
            }
        }
        let savedLimit = try values.decode(Int.self, forKey: .limit)
        let temperature = try values.decodeIfPresent(Int.self, forKey: .maximumTemperatureCelsius) ?? 35
        self.init(
            limit: sailing && oldRange != nil ? oldUpper ?? savedLimit : savedLimit,
            autoDischarge: try values.decodeIfPresent(Bool.self, forKey: .autoDischarge) ?? false,
            heatProtection: try values.decodeIfPresent(Bool.self, forKey: .heatProtection) ?? false,
            maximumTemperatureCelsius: oldRange != nil ? max(30, temperature) : temperature,
            sailingMode: sailing, sailingRange: try values.decodeIfPresent(Int.self, forKey: .sailingRange) ?? oldRange ?? 5,
            magSafeControl: try values.decodeIfPresent(Bool.self, forKey: .magSafeControl) ?? true,
            stopChargingWhileSleeping: try values.decodeIfPresent(Bool.self, forKey: .stopChargingWhileSleeping) ?? false,
            dischargeTarget: try values.decodeIfPresent(Int.self, forKey: .dischargeTarget),
            keepTopUpFull: try values.decodeIfPresent(Bool.self, forKey: .keepTopUpFull) ?? false,
            allowClamshellDischarge: try values.decodeIfPresent(Bool.self, forKey: .allowClamshellDischarge) ?? false,
            preventIdleSleepBeforeLimit: try values.decodeIfPresent(Bool.self, forKey: .preventIdleSleepBeforeLimit) ?? false
        )
    }

    /// 校验将要交给固件的充电上限、航行区间和热保护阈值。
    public var isValid: Bool {
        Self.limits.contains(limit) && Self.heatLimits.contains(maximumTemperatureCelsius)
            && Self.sailingRanges.contains(sailingRange) && (dischargeTarget.map(Self.limits.contains) ?? true)
    }

    /// 航行和普通限充使用统一上限。
    public var target: Int { limit }

    /// 航行使用配置区间，普通限充使用两个百分点回差。
    public var resumeAt: Int { limit - (sailingMode ? sailingRange : 2) }
}

/// 一次电池采样，区分物理插线、实际供电和充电三个不同事实。
public struct BatterySample: Equatable {
    public let percent: Int
    public let pluggedIn: Bool
    public let usingAdapter: Bool
    public let isCharging: Bool
    public let temperatureCelsius: Double?
    public let batteryCurrentAmps: Double?

    /// 记录同一次采样的电量、插线状态、供电来源、充电状态及可选温度。
    public init(_ percent: Int, pluggedIn: Bool = true, usingAdapter: Bool = true,
                isCharging: Bool = false, temperatureCelsius: Double? = nil, batteryCurrentAmps: Double? = nil) {
        self.percent = percent
        self.pluggedIn = pluggedIn
        self.usingAdapter = usingAdapter
        self.isCharging = isCharging
        self.temperatureCelsius = temperatureCelsius
        self.batteryCurrentAmps = batteryCurrentAmps
    }

    /// 按实际插线和供电状态计算四态图标，避免把请求中的操作显示为已执行。
    public var powerState: ChargeMode {
        if !pluggedIn { return .unplugged }
        if isCharging { return .charging }
        // macOS 可能仍显示外接电源。明显的电池净输出也应显示为插电放电，忽略接近零的小幅波动。
        if let batteryCurrentAmps, batteryCurrentAmps <= -0.1 { return .discharging }
        return usingAdapter ? .holding : .discharging
    }
}

/// 充电策略给控制器的当前动作。
public enum ChargeMode: String, Codable, Equatable {
    case unplugged, charging, holding, discharging
}

/// 用户或调度触发的临时充电动作。
public enum ChargeOperation: String, Codable {
    case topUp, calibrate, discharge, pause
}

/// 临时动作的可观察阶段。
public enum ChargeStage: String, Codable {
    case discharging, charging, holdingFull, returning, completed
}

/// 菜单栏和诊断共用的策略状态。
public enum ChargingPolicyState: String, Codable {
    case idle, charging, limited, sailing, discharging, heatPaused, calibrating, toppingUp, sleepingHold
}

/// 经硬件状态确认后显示的 MagSafe 灯色及交还系统控制的值。
public enum MagSafeLight: UInt8, Codable, Equatable {
    case system = 0
    case off = 1
    case green = 3
    case orange = 4
}

/// 以同一套采样推进限充与临时操作，测试可以用固定时间推动计时阶段。
public struct ChargePolicy {
    public private(set) var mode: ChargeMode = .unplugged
    public private(set) var state: ChargingPolicyState = .idle
    public private(set) var stage: ChargeStage?
    public private(set) var thermalHold = false
    public private(set) var thermalDeadline: Date?
    public private(set) var calibrationDeadline: Date?
    public private(set) var target = 65
    public private(set) var operation: ChargeOperation?
    public private(set) var manualHoldTarget: Int?
    private var holding = false
    private var previousSettings: ChargeSettings?

    /// 从无临时动作、无计时器的状态开始。
    public init() {}

    /// 开始、替换或取消一次性流程。
    public mutating func start(_ operation: ChargeOperation?) {
        self.operation = operation
        calibrationDeadline = nil
        manualHoldTarget = nil
        switch operation {
        case .calibrate, .discharge: stage = .discharging
        case .topUp: stage = .charging
        case .pause, nil: stage = nil
        }
        holding = false
    }

    /// 推进当前阶段，随后按动作优先级计算状态及硬件目标。
    public mutating func update(_ sample: BatterySample, settings: ChargeSettings, now: Date = .now) -> ChargeMode {
        if previousSettings?.target != settings.target || previousSettings?.resumeAt != settings.resumeAt {
            holding = false
            manualHoldTarget = nil
        }
        previousSettings = settings
        if let manualHoldTarget, sample.percent <= manualHoldTarget - 2 { self.manualHoldTarget = nil }
        target = manualHoldTarget ?? settings.target

        if operation == .calibrate { advanceCalibration(sample, now: now) }
        guard sample.pluggedIn else {
            updateThermalHold(sample, settings: settings, now: now)
            if !settings.sailingMode { holding = false }
            return set(.unplugged, state: .idle)
        }

        if operation == .calibrate && stage != .completed {
            resetThermal()
            switch stage {
            case .discharging: target = 15
            case .charging, .holdingFull: target = 100
            default: break
            }
            return set(stage == .charging || stage == .holdingFull ? .charging : .discharging, state: .calibrating)
        }

        updateThermalHold(sample, settings: settings, now: now)
        if operation == .topUp {
            if sample.percent >= 100 { stage = .completed }
            if stage != .completed || settings.keepTopUpFull {
                target = 100
                return set(thermalHold ? .holding : .charging, state: thermalHold ? .heatPaused : .toppingUp)
            }
        }

        if operation == .discharge && stage != .completed {
            target = settings.dischargeTarget ?? settings.target
            if sample.percent > target { return set(.discharging, state: .discharging) }
            stage = .completed
            manualHoldTarget = target
            holding = true
        }

        if operation == .pause { return set(.holding, state: .limited) }
        if settings.autoDischarge && sample.percent > target {
            holding = true
            return set(.discharging, state: .discharging)
        }
        if thermalHold { return set(.holding, state: .heatPaused) }

        let resumeAt = manualHoldTarget.map { $0 - 2 } ?? settings.resumeAt
        holding = sample.percent >= target || (holding && sample.percent > resumeAt)
        let sailing = manualHoldTarget == nil && settings.sailingMode && sample.percent < target
        return set(holding ? .holding : .charging, state: holding ? (sailing ? .sailing : .limited) : .charging)
    }

    /// 电量跌离满电、断开适配器或休眠时重新开始满电计时。
    public mutating func interruptCalibrationHold() {
        guard operation == .calibrate, stage == .holdingFull else { return }
        stage = .charging
        calibrationDeadline = nil
    }

    /// 只在保持满电且由适配器供电满一小时后进入返回阶段。
    private mutating func advanceCalibration(_ sample: BatterySample, now: Date) {
        if stage == .holdingFull && (!sample.pluggedIn || !sample.usingAdapter || sample.percent < 100) {
            interruptCalibrationHold()
        }
        guard sample.pluggedIn else { return }
        switch stage {
        case .discharging where sample.percent <= 15: stage = .charging
        case .charging where sample.percent >= 100 && sample.usingAdapter:
            stage = .holdingFull
            calibrationDeadline = now + 3_600
        case .holdingFull where calibrationDeadline.map({ now >= $0 }) == true:
            calibrationDeadline = nil
            stage = sample.percent > target ? .returning : .completed
        case .returning where sample.percent <= target: stage = .completed
        default: break
        }
    }

    /// 超温停充五分钟。恢复后的前五分钟不重复触发热暂停。
    private mutating func updateThermalHold(_ sample: BatterySample, settings: ChargeSettings, now: Date) {
        guard settings.heatProtection, sample.pluggedIn, let temperature = sample.temperatureCelsius,
              temperature.isFinite else {
            resetThermal()
            return
        }
        if let thermalDeadline, now < thermalDeadline { return }
        let overheated = temperature >= Double(settings.maximumTemperatureCelsius)
        if overheated || thermalHold {
            thermalHold = overheated
            thermalDeadline = now + 300
        } else {
            thermalDeadline = nil
        }
    }

    /// 离开热保护适用条件时清除两个计时窗口。
    private mutating func resetThermal() {
        thermalHold = false
        thermalDeadline = nil
    }

    /// 同步保存面向硬件的动作和界面可见状态。
    private mutating func set(_ mode: ChargeMode, state: ChargingPolicyState) -> ChargeMode {
        self.mode = mode
        self.state = state
        return mode
    }

    /// 仅在硬件确认已停充且达到目标时将 MagSafe 切为绿灯。
    public func light(for sample: BatterySample, settings: ChargeSettings) -> MagSafeLight {
        guard sample.pluggedIn, sample.usingAdapter, mode != .discharging else { return .system }
        if sample.isCharging { return .orange }
        return mode == .holding && sample.percent >= target && !thermalHold ? .green : .system
    }
}
