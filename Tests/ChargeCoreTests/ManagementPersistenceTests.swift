import ChargeCore
import XCTest

/// 验证管理配置原子保存及恢复时的临时动作边界。
final class ManagementPersistenceTests: XCTestCase {
    /// 删除状态文件后重启应保持停用，不得恢复上次启用配置。
    func testChargedSettingsCanBeSavedAndCleared() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = JSONFile<ChargeSettings>(url: directory.appending(path: "settings.json"))
        let settings = ChargeSettings(limit: 80, sailingMode: true)
        XCTAssertNil(try file.load())
        try file.save(settings)
        XCTAssertEqual(try file.load(), settings)
        try file.remove()
        try file.remove()
        XCTAssertNil(try file.load())
    }

    /// 只有进行中的校准、允许合盖的放电或尚未达到目标的常规充电持有断言。
    func testSleepRequirementFollowsOperation() {
        var status = ChargeStatus()
        status.active = true
        status.percent = 80
        status.policyState = .limited
        let settings = ChargeSettings(limit: 80, allowClamshellDischarge: true, preventIdleSleepBeforeLimit: true)
        XCTAssertNil(SleepRequirement.forStatus(status, settings: settings, pluggedIn: true))
        status.operation = .calibrate
        status.stage = .holdingFull
        XCTAssertEqual(SleepRequirement.forStatus(status, settings: settings, pluggedIn: true), .idle)
        status.stage = .completed
        XCTAssertNil(SleepRequirement.forStatus(status, settings: settings, pluggedIn: true))
        status.policyState = .discharging
        XCTAssertEqual(SleepRequirement.forStatus(status, settings: settings, pluggedIn: true), .system)
        XCTAssertNil(SleepRequirement.forStatus(status, settings: settings, pluggedIn: false))
    }
}
