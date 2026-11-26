import Foundation
/// 充电控制器只依赖这些固定硬件操作，测试通过相同接口验证写入次序。
public protocol ChargeHardware {
    /// 表示充电阈值由固件执行，直接写入停充指令的路径由此区分。
    var managesFirmwareLimit: Bool { get }

    /// 向固件应用充电上下限，空值表示由系统恢复管理。
    func setFirmwareLimit(_ limit: FirmwareLimit?) throws

    /// 读取电量、物理插线、实际供电来源和温度状态。
    func sample() throws -> BatterySample
    /// 在提供独立停充指令的固件上允许或暂停充电。
    func setCharging(_ enabled: Bool) throws
    /// 启用或切断适配器供电路径，电源线本身仍可保持连接。
    func setAdapter(_ enabled: Bool) throws
    /// 设置或归还 MagSafe 灯色控制。
    func setLight(_ light: MagSafeLight) throws
}

public extension ChargeHardware {
    var managesFirmwareLimit: Bool { false }

    /// 旧式直接控制硬件由助手比较电量阈值，无需下发固件限值。
    func setFirmwareLimit(_ limit: FirmwareLimit?) throws {}
}

/// 助手返回给菜单栏的策略状态与真实供电观测结果。
public struct ChargeStatus: Codable, Equatable {
    public var active = false
    public var percent: Int?
    public var mode: ChargeMode?
    public var isCharging = false
    public var powerState: ChargeMode?
    public var operation: ChargeOperation?
    public var stage: ChargeStage?
    public var thermalHold: Bool?
    public var policyState: ChargingPolicyState?
    public var target: Int?
    public var thermalDeadline: Date?
    public var calibrationDeadline: Date?
    public var pluggedIn: Bool?
    public var persistedSettings: ChargeSettings?
    public var requestRejected: Bool?
    public var operationApplied: Bool?
    public var protocolVersion: Int?
    public var hardwareReport: String?
    public var supportsMagSafe: Bool?
    public var usingAdapter = false
    public var firmwareManaged = false
    public var message: String?

    /// 构造尚未启用管理的初始状态，供握手和退出管理使用。
    public init() {}
}

/// 把充电策略转换为有序的硬件操作，并复查真实供电和灯色状态。
public final class ChargeController {
    private let hardware: ChargeHardware
    private var policy = ChargePolicy()
    private var lastMode: ChargeMode?
    private var lightNeedsReset = false
    private var adapterPaused = false
    public private(set) var isBlinking = false
    private var blinkLight: MagSafeLight = .orange

    /// 在保持插线且已经切换到电池时推进橙灯闪烁，否则归还灯控。
    public func advanceBlink() throws {
        guard isBlinking else { return }
        let sample = try hardware.sample()
        guard sample.pluggedIn, !sample.usingAdapter, !sample.isCharging else {
            isBlinking = false
            try applyLight(.system)
            return
        }
        blinkLight = blinkLight == .orange ? .off : .orange
        try applyLight(blinkLight)
    }

    /// 暂停闪烁状态。助手负责取消对应的计时器。
    public func suspendBlink() {
        isBlinking = false
    }

    /// 记录灯色是否已接管。写入失败时仍保留标记，方便下次尝试恢复。
    private func applyLight(_ light: MagSafeLight) throws {
        if light != .system { lightNeedsReset = true }
        try hardware.setLight(light)
        lightNeedsReset = light != .system
    }

    /// 注入实际硬件或测试替身，两者使用同一套充电控制逻辑。
    public init(hardware: ChargeHardware) { self.hardware = hardware }

    /// 开始或取消一次性流程。电量条件仍由下一次采样决定。
    public func start(_ operation: ChargeOperation?) {
        policy.start(operation)
    }

    /// 使用当前采样验证可启动的临时动作，避免复用过期界面电量。
    public func startValidated(_ operation: ChargeOperation?) throws {
        if operation == .calibrate, try hardware.sample().percent < 15 {
            throw ChargeOperationError.lowBattery
        }
        start(operation)
    }

    /// 在系统确认睡眠前停止闪灯，并按设置暂停充电。关闭该选项时，
    /// 固件继续执行限值。旧式机型休眠期间无法重新采样，常规限充时提前停充。
    public func prepareForSleep(_ settings: ChargeSettings) throws {
        suspendBlink()
        policy.interruptCalibrationHold()
        let legacyLimitNeedsMonitoring = !hardware.managesFirmwareLimit && policy.target < 100
        if settings.stopChargingWhileSleeping || policy.thermalHold || legacyLimitNeedsMonitoring {
            try pauseCharging()
        } else if lastMode == .discharging {
            try hardware.setAdapter(true)
        }
    }

    /// 睡眠前如曾接管灯色，将控制权交回固件。
    public func resetLightForSleep() throws {
        if lightNeedsReset { try applyLight(.system) }
    }

    /// 固件限充机型缺少独立停充指令时，断开适配器供电以暂停充电。
    /// 记录本次覆盖，保护解除或唤醒后按当前策略恢复供电。
    private func pauseCharging() throws {
        if hardware.managesFirmwareLimit {
            try hardware.setAdapter(false)
            adapterPaused = true
        } else {
            try hardware.setCharging(false)
            try hardware.setAdapter(true)
        }
    }

    /// 执行本次充电决策，再用实际电量与供电状态确认结果。
    public func update(_ settings: ChargeSettings, now: Date = .now) throws -> ChargeStatus {
        let initial = try hardware.sample()
        let mode = policy.update(initial, settings: settings, now: now)
        var adapterError: Error?
        let sample: BatterySample
        var light: MagSafeLight?
        if hardware.managesFirmwareLimit {
            if (policy.state == .heatPaused || policy.operation == .pause) && mode == .holding {
                // 保护停充时保留原有固件限值，避免满电请求先解除限值再断开供电。
                if !adapterPaused || initial.usingAdapter || initial.isCharging { try pauseCharging() }
            } else {
                try hardware.setFirmwareLimit(firmwareLimit(settings))
            }
            if mode == .discharging {
                if initial.usingAdapter || initial.isCharging {
                    do { try hardware.setAdapter(false) }
                    catch { adapterError = error }
                }
            } else if !((policy.state == .heatPaused || policy.operation == .pause) && mode == .holding), adapterPaused || lastMode == .discharging {
                try hardware.setAdapter(true)
                adapterPaused = false
            }
            sample = mode == .unplugged ? initial : try hardware.sample()
            if sample.usingAdapter {
                light = mode == .discharging && sample.isCharging
                    ? .orange : policy.light(for: sample, settings: settings)
            } else if lightNeedsReset {
                light = MagSafeLight.system
            }
        } else if mode == .unplugged {
            if let lastMode, lastMode != .unplugged {
                try hardware.setAdapter(true)
                try hardware.setCharging(true)
            }
            if lightNeedsReset || (lastMode != nil && lastMode != .unplugged) { light = MagSafeLight.system }
            sample = initial
        } else {
            switch mode {
            case .holding:
                let keepingFull = policy.operation == .pause
                try hardware.setCharging(policy.target == 100 && !policy.thermalHold && !keepingFull)
                try hardware.setAdapter(true)
            case .discharging:
                try hardware.setCharging(false)
                try hardware.setAdapter(false)
            case .charging:
                try hardware.setAdapter(true)
                try hardware.setCharging(true)
            case .unplugged:
                break
            }
            sample = try hardware.sample()
            light = policy.light(for: sample, settings: settings)
        }
        let shouldBlink = settings.magSafeControl && mode == .discharging && sample.pluggedIn && !sample.usingAdapter && !sample.isCharging
        if shouldBlink {
            if !isBlinking {
                blinkLight = .orange
                light = .orange
            } else {
                light = nil
            }
        } else if isBlinking && light == nil {
            light = MagSafeLight.system
        }
        if !settings.magSafeControl { light = lightNeedsReset ? MagSafeLight.system : nil }
        isBlinking = shouldBlink
        lastMode = mode
        var status = ChargeStatus()
        status.active = true
        status.percent = sample.percent
        status.pluggedIn = sample.pluggedIn
        status.mode = adapterError != nil && sample.usingAdapter ? .holding : mode
        if let adapterError, sample.usingAdapter {
            status.operationApplied = false
            status.message = "无法切换到电池供电，限充仍在运行。\(adapterError.localizedDescription)"
        }
        if policy.state == .heatPaused && sample.pluggedIn && sample.isCharging && status.message == nil {
            status.message = "电池温度过高，正在等待硬件停充。"
        }
        status.powerState = sample.powerState
        status.operation = policy.operation
        status.stage = policy.stage
        status.policyState = policy.state
        status.target = policy.target
        status.thermalDeadline = policy.thermalDeadline
        status.calibrationDeadline = policy.calibrationDeadline
        if settings.heatProtection, sample.temperatureCelsius == nil, status.message == nil {
            status.message = "无法读取电池温度，过热保护暂不可用。"
        }
        status.thermalHold = policy.thermalHold
        status.isCharging = sample.isCharging
        status.usingAdapter = sample.usingAdapter
        status.firmwareManaged = hardware.managesFirmwareLimit
        if let light {
            do {
                try applyLight(light)
            } catch {
                let warning = "MagSafe 灯色更新失败。\(error.localizedDescription)"
                status.message = status.message.map { $0 + " " + warning } ?? warning
            }
        }
        return status
    }

    /// 正常限充与航行模式下将上下限交给固件，临时充满时解除上限。
    private func firmwareLimit(_ settings: ChargeSettings) -> FirmwareLimit? {
        if policy.state == .toppingUp || policy.stage == .holdingFull
            || (policy.operation == .calibrate && policy.stage == .charging) { return nil }
        if let target = policy.manualHoldTarget { return FirmwareLimit(limit: target) }
        if settings.sailingMode {
            return FirmwareLimit(lower: settings.resumeAt, upper: settings.target)
        }
        return FirmwareLimit(limit: settings.target)
    }

    /// 退出管理或发生故障时恢复适配器、充电和 LED，即使某一步失败也尝试其余步骤。
    public func restoreSystem() throws {
        suspendBlink()
        policy = ChargePolicy()
        lastMode = nil
        adapterPaused = false
        var firstError: Error?
        let operations: [() throws -> Void] = [
            { try self.hardware.setAdapter(true) },
            {
                if self.hardware.managesFirmwareLimit {
                    try self.hardware.setFirmwareLimit(nil)
                } else {
                    try self.hardware.setCharging(true)
                }
            },
            { try self.hardware.setLight(.system) }
        ]
        for operation in operations {
            do { try operation() }
            catch { if firstError == nil { firstError = error } }
        }
        if let firstError { throw firstError }
        lightNeedsReset = false
    }
}
