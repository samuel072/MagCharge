import ChargeCore
import XCTest

/// 验证固件充电区间的参数边界与字节编码。
final class FirmwareLimitTests: XCTestCase {
    /// 普通充电目标具有独立的停充上限和续充下限。
    func test65PercentProducesTwoPointHysteresis() {
        let range = FirmwareLimit(limit: 65)
        XCTAssertEqual(range?.lower, 63)
        XCTAssertEqual(range?.upper, 65)
    }

    /// 100% 设置释放区间，由系统执行完全充电。
    func testFullChargeDisablesFirmwareLimit() {
        XCTAssertNil(FirmwareLimit(limit: 100))
    }

    /// 超范围的输入在触及硬件之前即被拒绝。
    func testInvalidPercentagesProduceNoRange() {
        XCTAssertNil(FirmwareLimit(limit: -1))
        XCTAssertNil(FirmwareLimit(limit: 101))
    }

    /// 固件限值编码为四字节小端格式。
    func testThresholdPayload() {
        XCTAssertEqual(FirmwareLimit.encode(65), [65, 0, 0, 0])
    }
}
