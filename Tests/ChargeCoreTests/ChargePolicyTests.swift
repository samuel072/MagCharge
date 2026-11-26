import ChargeCore
import XCTest

/// 验证默认 65% 策略、阈值切换及可确认的 MagSafe 状态。
final class ChargePolicyTests: XCTestCase {
    /// 关闭主动放电时，限充仍保留两个百分点的续充回差。
    func testHoldingSurvivesOnePointOvershootUntilResumeThreshold() {
        var policy = ChargePolicy()
        let settings = ChargeSettings(limit: 65)
        let modes = [64, 65, 66, 65, 64, 63, 64].map {
            policy.update(BatterySample($0), settings: settings)
        }
        XCTAssertEqual(modes, [.charging, .holding, .holding, .holding, .holding, .charging, .charging])
    }

    /// 电量高出设定上限一个百分点即可放电，回到上限即恢复供电。
    func testDischargeAboveDeadbandFinishesAtLimit() {
        var policy = ChargePolicy()
        let settings = ChargeSettings(limit: 65, autoDischarge: true)
        let modes = [66, 67, 65, 66].map {
            policy.update(BatterySample($0), settings: settings)
        }
        XCTAssertEqual(modes, [.discharging, .discharging, .holding, .discharging])
    }

    /// 关闭主动放电时重新使用适配器，并保持既定充电上限。
    func testTurningOffDischargeReturnsToHolding() {
        var policy = ChargePolicy()
        XCTAssertEqual(policy.update(BatterySample(75), settings: ChargeSettings(autoDischarge: true)), .discharging)
        XCTAssertEqual(policy.update(BatterySample(74), settings: ChargeSettings()), .holding)
    }

    /// 拔线后策略返回电池供电状态，重新连接时按实时电量决策。
    func testUnplugRestoresThePhysicalBatteryMode() {
        var policy = ChargePolicy()
        let settings = ChargeSettings(autoDischarge: true)
        _ = policy.update(BatterySample(67), settings: settings)
        XCTAssertEqual(policy.update(BatterySample(66, pluggedIn: false, usingAdapter: false), settings: settings), .unplugged)
        XCTAssertEqual(policy.update(BatterySample(65), settings: settings), .holding)
    }

    /// 绿灯仅在使用适配器且系统确认已达到上限并停充后显示。
    func testGreenOnlyAfterStopIsConfirmedAtLimit() {
        var policy = ChargePolicy()
        let settings = ChargeSettings()
        let charging = BatterySample(65, isCharging: true)
        XCTAssertEqual(policy.update(charging, settings: settings), .holding)
        XCTAssertEqual(policy.light(for: charging, settings: settings), .orange)
        XCTAssertEqual(policy.light(for: BatterySample(65, usingAdapter: false), settings: settings), .system)
        XCTAssertEqual(policy.light(for: BatterySample(65), settings: settings), .green)
        XCTAssertEqual(policy.light(for: BatterySample(64), settings: settings), .system)
    }

    /// 设置为 100% 时允许充满，也不会触发超限放电。
    func testFullChargeSettingKeepsChargingEnabled() {
        var policy = ChargePolicy()
        let settings = ChargeSettings(limit: 100, autoDischarge: true)
        XCTAssertEqual(policy.update(BatterySample(100), settings: settings), .holding)
        XCTAssertEqual(policy.light(for: BatterySample(100), settings: settings), .green)
    }
}
