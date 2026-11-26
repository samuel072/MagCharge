import ChargeCore
import XCTest

/// 验证重复任务、错过补跑以及重复轮询。
final class ChargeScheduleTests: XCTestCase {
    /// 同一到期时刻在成功或失败后都不得再次执行。
    func testLatestDailyOccurrenceIsOnlyClaimedOnce() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = Date(timeIntervalSince1970: 0)
        let now = start + 2 * 86_400 + 100
        var task = ChargeTask(name: "Charge", start: start, recurrence: .daily, action: .setLimit)
        XCTAssertNil(task.due(at: now, notBefore: now - 2, calendar: calendar))
        let due = task.due(at: now, notBefore: nil, calendar: calendar)
        XCTAssertEqual(due, start + 2 * 86_400)
        task.lastOccurrence = due
        XCTAssertNil(task.due(at: now + 1, notBefore: nil, calendar: calendar))
    }

    /// 每两周以任务开始日期为锚点。
    func testBiweeklyRecurrenceUsesStartAsAnchor() {
        let calendar = Calendar(identifier: .gregorian)
        let start = Date(timeIntervalSince1970: 0)
        let task = ChargeTask(name: "Top Up", start: start, recurrence: .biweekly, action: .topUp)
        let due = calendar.date(byAdding: .day, value: 14, to: start)!
        XCTAssertEqual(task.due(at: due + 60, notBefore: nil, calendar: calendar), due)
    }
}
