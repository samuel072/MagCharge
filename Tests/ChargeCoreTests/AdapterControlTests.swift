import ChargeCore
import XCTest

/// 核对不同 Apple Silicon 固件代际的适配器控制选择。
final class AdapterControlTests: XCTestCase {
    /// 新版固件即使能读到旧键，也使用新版键及其专用命令值。
    func testModernFirmwareSelectsCHIEWhenLegacyAliasIsReadable() {
        let command = AdapterControl.select(firmwareLimit: true) { ["CH0J", "CHIE"].contains($0) }
        XCTAssertEqual(command?.key, "CHIE")
        XCTAssertEqual(command?.value(enabled: false), 8)
        XCTAssertEqual(command?.value(enabled: true), 0)
    }

    /// 旧式机型保持原有适配器控制键和停用值。
    func testLegacyFirmwareRetainsLegacyAdapterCommand() {
        let command = AdapterControl.select(firmwareLimit: false) { ["CH0J", "CHIE"].contains($0) }
        XCTAssertEqual(command?.key, "CH0J")
        XCTAssertEqual(command?.value(enabled: false), 1)
    }
}
