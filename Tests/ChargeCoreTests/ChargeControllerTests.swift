import ChargeCore
import XCTest

/// 使用内存硬件替身执行生产控制器，验证操作次序和观测确认。
final class ChargeControllerTests: XCTestCase {
    /// 硬件仍报告在充电时显示橙灯，确认停充后才显示绿灯。
    func testGreenRequiresPostCommandObservation() throws {
        let hardware = Hardware([BatterySample(65, isCharging: true), BatterySample(65, isCharging: true),
                                 BatterySample(65), BatterySample(65)])
        let controller = ChargeController(hardware: hardware)
        XCTAssertEqual(try controller.update(ChargeSettings()).isCharging, true)
        XCTAssertEqual(hardware.actions, ["charge:false", "adapter:true", "led:orange"])
        XCTAssertEqual(try controller.update(ChargeSettings()).isCharging, false)
        XCTAssertEqual(hardware.actions.last, "led:green")
    }

    /// 放电到达上限时，先写停充再接回适配器，避免短时重新充电。
    func testDischargeEndsByRestoringAdapterWithoutCharging() throws {
        let hardware = Hardware([BatterySample(68), BatterySample(67, usingAdapter: false),
                                 BatterySample(65, usingAdapter: false), BatterySample(65)])
        let controller = ChargeController(hardware: hardware)
        let settings = ChargeSettings(autoDischarge: true)
        XCTAssertEqual(try controller.update(settings).mode, .discharging)
        XCTAssertEqual(try controller.update(settings).mode, .holding)
        XCTAssertEqual(hardware.actions, ["charge:false", "adapter:false", "led:orange",
                                           "charge:false", "adapter:true", "led:green"])
    }

    /// 未插电时仍下发固件区间，以便下次接电后自动应用。
    func testFirmwareLimitPersistsWhileUnplugged() throws {
        let hardware = Hardware([BatterySample(64, pluggedIn: false, usingAdapter: false)])
        hardware.managesFirmwareLimit = true
        let controller = ChargeController(hardware: hardware)
        XCTAssertEqual(try controller.update(ChargeSettings()).mode, .unplugged)
        XCTAssertEqual(hardware.actions, ["limit:63-65"])
    }

    /// 关闭主动放电时，将固件的供电决策交给固件本身。
    func testFirmwareHoldingWithoutAutoDischargeDoesNotToggleAdapter() throws {
        let hardware = Hardware([BatterySample(67), BatterySample(67, usingAdapter: false)])
        hardware.managesFirmwareLimit = true
        let controller = ChargeController(hardware: hardware)
        let status = try controller.update(ChargeSettings())
        XCTAssertEqual(status.mode, .holding)
        XCTAssertTrue(status.firmwareManaged)
        XCTAssertEqual(hardware.actions, ["limit:63-65"])
    }

    /// 固件机型达到放电目标后必须释放此前的适配器断开指令。
    func testFirmwareDischargeRestoresAdapterAtLimit() throws {
        let hardware = Hardware([BatterySample(67), BatterySample(67, usingAdapter: false),
                                 BatterySample(65, usingAdapter: false), BatterySample(65)])
        hardware.managesFirmwareLimit = true
        let controller = ChargeController(hardware: hardware)
        let settings = ChargeSettings(autoDischarge: true)
        XCTAssertEqual(try controller.update(settings).mode, .discharging)
        XCTAssertEqual(try controller.update(settings).mode, .holding)
        XCTAssertEqual(hardware.actions, ["limit:63-65", "adapter:false", "led:orange",
                                           "limit:63-65", "adapter:true", "led:green"])
    }

    /// 只有电源线还在且确实切换到电池时才闪烁橙灯。
    func testBlinkFollowsConfirmedPluggedInDischarge() throws {
        let discharging = BatterySample(67, usingAdapter: false)
        let unplugged = BatterySample(67, pluggedIn: false, usingAdapter: false)
        let hardware = Hardware([BatterySample(67), discharging, discharging, discharging, unplugged])
        hardware.managesFirmwareLimit = true
        let controller = ChargeController(hardware: hardware)

        XCTAssertFalse(controller.isBlinking)
        _ = try controller.update(ChargeSettings(autoDischarge: true))
        XCTAssertTrue(controller.isBlinking)
        try controller.advanceBlink()
        try controller.advanceBlink()
        try controller.advanceBlink()

        XCTAssertEqual(Array(hardware.actions.suffix(4)), ["led:orange", "led:off", "led:orange", "led:system"])
        XCTAssertFalse(controller.isBlinking)
    }

    /// 适配器仍在供电时，发出放电命令也不会提前闪灯。
    func testBlinkStaysOffWhileAdapterStillSuppliesPower() throws {
        let hardware = Hardware([BatterySample(67), BatterySample(67)])
        hardware.managesFirmwareLimit = true
        let controller = ChargeController(hardware: hardware)
        _ = try controller.update(ChargeSettings(autoDischarge: true))
        XCTAssertFalse(controller.isBlinking)
    }

    /// 主动放电写入失败时仍保持固件限充，并返回错误。
    func testFirmwareAdapterFailureKeepsLimitManaged() throws {
        let hardware = Hardware([BatterySample(67, isCharging: true), BatterySample(67, isCharging: true)])
        hardware.managesFirmwareLimit = true
        hardware.failsAdapter = true
        let status = try ChargeController(hardware: hardware).update(ChargeSettings(autoDischarge: true))
        XCTAssertTrue(status.active)
        XCTAssertEqual(status.mode, .holding)
        XCTAssertNotNil(status.message)
        XCTAssertEqual(hardware.actions, ["limit:63-65", "adapter:false", "led:orange"])
    }

    /// 写灯失败只影响灯控，原有充电策略仍能执行。
    func testLightFailureDoesNotDisableChargingPolicy() throws {
        let hardware = Hardware([BatterySample(65), BatterySample(65)])
        hardware.failsLight = true
        let status = try ChargeController(hardware: hardware).update(ChargeSettings())
        XCTAssertTrue(status.active)
        XCTAssertEqual(status.mode, .holding)
        XCTAssertNotNil(status.message)
    }

    /// 旧式硬件拔线后，即使恢复灯色失败也要恢复供电控制。
    func testLegacyUnplugKeepsManagingWhenLightResetFails() throws {
        let hardware = Hardware([BatterySample(65), BatterySample(65),
                                 BatterySample(65, pluggedIn: false, usingAdapter: false)])
        let controller = ChargeController(hardware: hardware)
        _ = try controller.update(ChargeSettings())
        hardware.failsLight = true
        let status = try controller.update(ChargeSettings())
        XCTAssertTrue(status.active)
        XCTAssertEqual(status.mode, .unplugged)
        XCTAssertEqual(Array(hardware.actions.suffix(3)), ["adapter:true", "charge:true", "led:system"])
    }

    /// 固件机型拔线后撤销已应用的绿灯覆盖。
    func testFirmwareUnplugClearsLightOverride() throws {
        let hardware = Hardware([BatterySample(65), BatterySample(65),
                                 BatterySample(65, pluggedIn: false, usingAdapter: false)])
        hardware.managesFirmwareLimit = true
        let controller = ChargeController(hardware: hardware)
        _ = try controller.update(ChargeSettings())
        _ = try controller.update(ChargeSettings())
        XCTAssertEqual(hardware.actions.last, "led:system")
    }

    /// 恢复适配器失败后仍尝试恢复充电和灯色。
    func testRestorationAttemptsEveryOperationOnHardwareFailure() {
        let hardware = Hardware([])
        hardware.failsAdapter = true
        let controller = ChargeController(hardware: hardware)
        XCTAssertThrowsError(try controller.restoreSystem())
        XCTAssertEqual(hardware.actions, ["adapter:true", "charge:true", "led:system"])
    }

    /// 主动放电中途拔线时清除适配器覆盖，为下次连接做好准备。
    func testUnpluggingRestoresControls() throws {
        let hardware = Hardware([BatterySample(67), BatterySample(67, usingAdapter: false),
                                 BatterySample(66, pluggedIn: false, usingAdapter: false)])
        let controller = ChargeController(hardware: hardware)
        let settings = ChargeSettings(autoDischarge: true)
        _ = try controller.update(settings)
        XCTAssertEqual(try controller.update(settings).mode, .unplugged)
        XCTAssertEqual(Array(hardware.actions.suffix(3)), ["adapter:true", "charge:true", "led:system"])
    }
    /// 旧式固件无法在睡眠时执行限值，休眠前停止充电，唤醒后按电量重新决策。
    func testLegacySleepPreservesChargeLimit() throws {
        let hardware = Hardware([BatterySample(54), BatterySample(54), BatterySample(54), BatterySample(54)])
        let controller = ChargeController(hardware: hardware)
        let settings = ChargeSettings()

        _ = try controller.update(settings)
        try controller.prepareForSleep(settings)
        XCTAssertEqual(Array(hardware.actions.suffix(2)), ["charge:false", "adapter:true"])
        _ = try controller.update(settings)
        XCTAssertEqual(Array(hardware.actions.suffix(3)), ["adapter:true", "charge:true", "led:system"])
    }

    /// 固件缺少独立停充指令时使用适配器路径暂停；唤醒后恢复供电并保留航行区间。
    func testFirmwareSleepRestoresAdapterAndSailingRangeOnWake() throws {
        let hardware = Hardware([BatterySample(70), BatterySample(70), BatterySample(70, usingAdapter: false),
                                 BatterySample(70)])
        hardware.managesFirmwareLimit = true
        let controller = ChargeController(hardware: hardware)
        let settings = ChargeSettings(limit: 80, sailingMode: true,
                                      stopChargingWhileSleeping: true)

        _ = try controller.update(settings)
        try controller.prepareForSleep(settings)
        XCTAssertEqual(hardware.actions.last, "adapter:false")
        _ = try controller.update(settings)
        XCTAssertEqual(Array(hardware.actions.suffix(3)), ["limit:75-80", "adapter:true", "led:system"])
    }

    /// 热保护先切断固件机型的适配器路径，再于温度回落后恢复供电。
    func testFirmwareHeatProtectionRestoresAdapterAfterCooling() throws {
        let hot = BatterySample(54, isCharging: true, temperatureCelsius: 36)
        let paused = BatterySample(54, usingAdapter: false, temperatureCelsius: 36)
        let cool = BatterySample(54, usingAdapter: false, temperatureCelsius: 33)
        let hardware = Hardware([hot, paused, cool, BatterySample(54, isCharging: true, temperatureCelsius: 33)])
        hardware.managesFirmwareLimit = true
        let controller = ChargeController(hardware: hardware)
        let settings = ChargeSettings(heatProtection: true)

        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(try controller.update(settings, now: now).powerState, .discharging)
        XCTAssertEqual(try controller.update(settings, now: now + 300).powerState, .charging)
        XCTAssertEqual(hardware.actions.filter { $0.hasPrefix("adapter:") }, ["adapter:false", "adapter:true"])
    }

    /// 在过热状态申请满电时保留原限值，直到温度恢复。
    func testHeatProtectionDefersFirmwareFullChargeOverride() throws {
        let hot = BatterySample(54, isCharging: true, temperatureCelsius: 36)
        let paused = BatterySample(54, usingAdapter: false, temperatureCelsius: 36)
        let hardware = Hardware([hot, paused])
        hardware.managesFirmwareLimit = true
        let controller = ChargeController(hardware: hardware)
        controller.start(.topUp)

        _ = try controller.update(ChargeSettings(heatProtection: true))

        XCTAssertEqual(hardware.actions, ["adapter:false"])
    }

    /// 关闭 MagSafe 灯控时只恢复一次接管的灯色，后续刷新不再写灯。
    func testDisablingMagSafeRestoresSystemLightOnce() throws {
        let hardware = Hardware(Array(repeating: BatterySample(65), count: 6))
        let controller = ChargeController(hardware: hardware)

        _ = try controller.update(ChargeSettings())
        _ = try controller.update(ChargeSettings(magSafeControl: false))
        _ = try controller.update(ChargeSettings(magSafeControl: false))

        XCTAssertEqual(hardware.actions.filter { $0.hasPrefix("led:") }, ["led:green", "led:system"])
    }

}

/// 按顺序提供模拟采样，并记录生产控制器调用的固定硬件操作。
private final class Hardware: ChargeHardware {
    var actions = [String]()
    var failsAdapter = false
    var failsLight = false
    var managesFirmwareLimit = false
    private var samples: [BatterySample]

    /// 使用有时间顺序的采样初始化模拟硬件。
    init(_ samples: [BatterySample]) { self.samples = samples }

    /// 返回下一份固定电池采样。
    func sample() throws -> BatterySample { samples.removeFirst() }

    /// 记录控制器是否允许为电池充电。
    func setCharging(_ enabled: Bool) throws { actions.append("charge:\(enabled)") }

    /// 记录适配器供电请求，并在测试要求时模拟写入失败。
    func setAdapter(_ enabled: Bool) throws {
        actions.append("adapter:\(enabled)")
        if failsAdapter { throw CocoaError(.fileWriteUnknown) }
    }

    /// 记录灯色请求，并在测试要求时模拟灯色硬件故障。
    func setLight(_ light: MagSafeLight) throws {
        actions.append("led:\(light)")
        if failsLight { throw CocoaError(.fileWriteUnknown) }
    }

    /// 记录固件上下限或解除指令，不访问实际硬件。
    func setFirmwareLimit(_ limit: FirmwareLimit?) throws {
        if let limit {
            actions.append("limit:\(limit.lower)-\(limit.upper)")
        } else {
            actions.append("limit:off")
        }
    }
}
