import ChargeCore
import XCTest

/// 验证航行、热保护、校准及一键满电的关键状态转换。
final class ExtendedChargePolicyTests: XCTestCase {
    /// 航行充到上限后停充，让电量自然回落，到下限才重新充电。
    func testSailingModeAlternatesAtConfiguredBounds() {
        var policy = ChargePolicy()
        let settings = ChargeSettings(limit: 80, sailingMode: true)
        let modes = [79, 80, 79, 75, 80].map {
            policy.update(BatterySample($0), settings: settings)
        }

        XCTAssertEqual(modes, [.charging, .holding, .holding, .charging, .holding])
    }

    /// 保持充满的偏好可让一次性充满延续到手动恢复。
    func testTopUpCanBeRetainedAcrossReplug() {
        var policy = ChargePolicy()
        let settings = ChargeSettings(keepTopUpFull: true)
        policy.start(.topUp)
        XCTAssertEqual(policy.update(BatterySample(100), settings: settings), .charging)
        XCTAssertEqual(policy.update(BatterySample(100, pluggedIn: false), settings: settings), .unplugged)
        XCTAssertEqual(policy.update(BatterySample(99), settings: settings), .charging)
        XCTAssertEqual(policy.target, 100)
        policy.start(nil)
        XCTAssertEqual(policy.update(BatterySample(99), settings: settings), .holding)
    }

    /// 传感器暂时不可用时退出热暂停，保留普通充电策略。
    func testHeatProtectionRequiresAValidTemperature() {
        var policy = ChargePolicy()
        let settings = ChargeSettings(heatProtection: true)
        XCTAssertEqual(policy.update(BatterySample(40, temperatureCelsius: 36), settings: settings), .holding)
        XCTAssertTrue(policy.thermalHold)
        XCTAssertEqual(policy.update(BatterySample(40), settings: settings), .charging)
        XCTAssertFalse(policy.thermalHold)
    }

    /// 四种图标状态只由实际观测决定，与设置和策略阶段无关。
    func testPowerStateSeparatesPhysicalCableFromPowerSource() {
        XCTAssertEqual(BatterySample(50, isCharging: true).powerState, .charging)
        XCTAssertEqual(BatterySample(50).powerState, .holding)
        XCTAssertEqual(BatterySample(50, usingAdapter: false).powerState, .discharging)
        XCTAssertEqual(BatterySample(50, batteryCurrentAmps: -0.8).powerState, .discharging)
        XCTAssertEqual(BatterySample(50, batteryCurrentAmps: -0.01).powerState, .holding)
        XCTAssertEqual(BatterySample(50, pluggedIn: false, usingAdapter: false).powerState, .unplugged)
    }
}
