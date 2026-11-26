import ChargeCore
import XCTest

/// 在固定时间与采样序列上验证本机验收策略。
final class LocalAcceptanceTests: XCTestCase {
    /// 温度到达阈值后按五分钟暂停，恢复后保持一个完整窗口。
    func testThermalWindows() {
        var policy = ChargePolicy()
        let settings = ChargeSettings(heatProtection: true)
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(policy.update(BatterySample(40, temperatureCelsius: 36), settings: settings, now: now), .holding)
        XCTAssertEqual(policy.update(BatterySample(40, temperatureCelsius: 34), settings: settings, now: now + 299), .holding)
        XCTAssertEqual(policy.update(BatterySample(40, temperatureCelsius: 36), settings: settings, now: now + 300), .holding)
        XCTAssertEqual(policy.update(BatterySample(40, temperatureCelsius: 34), settings: settings, now: now + 600), .charging)
        XCTAssertEqual(policy.update(BatterySample(40, temperatureCelsius: 36), settings: settings, now: now + 899), .charging)
        XCTAssertEqual(policy.update(BatterySample(40, temperatureCelsius: 36), settings: settings, now: now + 900), .holding)
    }

    /// 校准保持满电一小时后回到原限充百分比。
    func testCalibrationHoldsFullThenReturns() {
        var policy = ChargePolicy()
        let settings = ChargeSettings(heatProtection: true)
        let now = Date(timeIntervalSince1970: 1_000)
        policy.start(.calibrate)
        XCTAssertEqual(policy.update(BatterySample(15, temperatureCelsius: 40), settings: settings, now: now), .charging)
        _ = policy.update(BatterySample(100), settings: settings, now: now + 1)
        XCTAssertEqual(policy.stage, .holdingFull)
        _ = policy.update(BatterySample(100), settings: settings, now: now + 3_600)
        XCTAssertEqual(policy.stage, .holdingFull)
        XCTAssertEqual(policy.update(BatterySample(100), settings: settings, now: now + 3_601), .discharging)
        XCTAssertEqual(policy.stage, .returning)
        XCTAssertEqual(policy.update(BatterySample(65), settings: settings, now: now + 3_602), .holding)
        XCTAssertEqual(policy.stage, .completed)
    }

    /// 默认充满自动回到原上限，自定义放电完成时保留两点回差。
    func testTopUpAndManualDischarge() {
        var policy = ChargePolicy()
        let settings = ChargeSettings(limit: 80, dischargeTarget: 75)
        policy.start(.topUp)
        XCTAssertEqual(policy.update(BatterySample(99), settings: settings), .charging)
        XCTAssertEqual(policy.update(BatterySample(100), settings: settings), .holding)
        XCTAssertEqual(policy.target, 80)
        policy.start(.discharge)
        XCTAssertEqual(policy.update(BatterySample(80), settings: settings), .discharging)
        XCTAssertEqual(policy.update(BatterySample(75), settings: settings), .holding)
        XCTAssertEqual(policy.target, 75)
        XCTAssertEqual(policy.update(BatterySample(74), settings: settings), .holding)
        XCTAssertEqual(policy.update(BatterySample(73), settings: settings), .charging)
        XCTAssertEqual(policy.target, 80)
    }

    /// 旧版航行设置以实际生效的上限作为迁移后的统一上限。
    func testMigratesLegacySailingLimit() throws {
        let json = #"{"limit":60,"autoDischarge":false,"heatProtection":true,"maximumTemperatureCelsius":25,"sailingMode":true,"sailingMinimum":63,"sailingMaximum":65,"magSafeControl":true,"stopChargingWhileSleeping":false}"#
        let settings = try JSONDecoder().decode(ChargeSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.limit, 65)
        XCTAssertEqual(settings.sailingRange, 2)
        XCTAssertEqual(settings.resumeAt, 63)
        XCTAssertEqual(settings.maximumTemperatureCelsius, 30)
        XCTAssertTrue(ChargeSettings(limit: 20, sailingMode: true, sailingRange: 20).isValid)
    }
}

extension LocalAcceptanceTests {
    /// 模拟器从同一控制器得到限充、离电与恢复的实际采样结果。
    func testSimulationReflectsControllerActions() throws {
        let source = MockBatterySource(percent: 80)
        let hardware = MockSMCWriter(source: source)
        let controller = ChargeController(hardware: hardware)
        let settings = ChargeSettings(limit: 80)
        XCTAssertEqual(try controller.update(settings).powerState, .holding)
        source.percent = 81
        try controller.startValidated(.discharge)
        XCTAssertEqual(try controller.update(settings).powerState, .discharging)
        source.percent = 80
        XCTAssertEqual(try controller.update(settings).powerState, .holding)
        source.percent = 14
        XCTAssertThrowsError(try controller.startValidated(.calibrate))
    }
}

extension LocalAcceptanceTests {
    /// 电量跌离 100% 后，校准必须重新累计一个小时。
    func testCalibrationRestartsHoldAfterFullChargeIsLost() {
        var policy = ChargePolicy()
        let now = Date(timeIntervalSince1970: 1_000)
        let settings = ChargeSettings()
        policy.start(.calibrate)
        _ = policy.update(BatterySample(15), settings: settings, now: now)
        _ = policy.update(BatterySample(100), settings: settings, now: now + 1)
        _ = policy.update(BatterySample(98), settings: settings, now: now + 3_500)
        XCTAssertEqual(policy.stage, .charging)
        _ = policy.update(BatterySample(100), settings: settings, now: now + 3_600)
        _ = policy.update(BatterySample(100), settings: settings, now: now + 3_602)
        XCTAssertEqual(policy.stage, .holdingFull)
    }
}
