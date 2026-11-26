import ChargeCore
import XCTest

/// 验证系统电池健康度优先于实时容量估算。
final class SystemBatteryHealthTests: XCTestCase {
    /// 仅从系统信息的电池健康区读取最大容量，并使用系统报告的整数百分比。
    func testReportsSystemMaximumCapacity() {
        let json = Data(#"{"SPPowerDataType":[{"sppower_battery_charge_info":{"sppower_battery_state_of_charge":65},"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":"87%","sppower_battery_cycle_count":204}}]}"#.utf8)
        let percent = SystemBatteryHealth.maximumCapacity(from: json)
        XCTAssertEqual(percent, 87)
        XCTAssertEqual(BatteryHealthReading(systemPercent: percent, capacityEstimate: 85.3), .system(87))
    }

    /// 系统字段缺失或无效时保留当前容量估算，并标明来源。
    func testFallbackDistinguishesEstimateAndUnavailable() {
        let json = Data(#"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":"101%"}}]}"#.utf8)
        XCTAssertNil(SystemBatteryHealth.maximumCapacity(from: json))
        XCTAssertEqual(BatteryHealthReading(systemPercent: nil, capacityEstimate: 85.3), .estimate(85.3))
        XCTAssertNil(BatteryHealthReading(systemPercent: nil, capacityEstimate: nil))
    }
}
