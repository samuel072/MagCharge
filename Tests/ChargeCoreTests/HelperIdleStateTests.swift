import ChargeCore
import Foundation
import XCTest

/// 用显式单调时钟检验助手的空闲退出行为。
final class HelperIdleStateTests: XCTestCase {
    /// 无连接的助手达到空闲期限后可以退出。
    func testIdleHelperExitsAfterDelay() {
        let start = ContinuousClock.now
        let state = HelperIdleState(now: start)

        XCTAssertFalse(state.shouldExit(now: start + .seconds(9), recoveryPending: false))
        XCTAssertTrue(state.shouldExit(now: start + .seconds(10), recoveryPending: false))
    }

    /// 最后一个客户端断开前不得开始空闲退出倒计时。
    func testIdleDelayStartsAfterLastClientDisconnects() {
        let start = ContinuousClock.now
        let first = UUID()
        let second = UUID()
        var state = HelperIdleState(now: start)
        state.connect(first)
        state.connect(second)
        state.disconnect(first, now: start + .seconds(1))

        XCTAssertFalse(state.shouldExit(now: start + .seconds(20), recoveryPending: false))

        state.disconnect(second, now: start + .seconds(20))

        XCTAssertFalse(state.shouldExit(now: start + .seconds(29), recoveryPending: false))
        XCTAssertTrue(state.shouldExit(now: start + .seconds(30), recoveryPending: false))
    }

    /// 空闲窗口内重新连接会阻止已经到点的退出。
    func testNewConnectionCancelsIdleExit() {
        let start = ContinuousClock.now
        let first = UUID()
        var state = HelperIdleState(now: start)
        state.connect(first)
        state.disconnect(first, now: start + .seconds(1))
        state.connect(UUID())

        XCTAssertFalse(state.shouldExit(now: start + .seconds(11), recoveryPending: false))
    }

    /// 仍有未完成的恢复操作时，让助手继续运行以重试。
    func testPendingRecoveryPreventsIdleExit() {
        let start = ContinuousClock.now
        let state = HelperIdleState(now: start)

        XCTAssertFalse(state.shouldExit(now: start + .seconds(20), recoveryPending: true))
        XCTAssertTrue(state.shouldExit(now: start + .seconds(20), recoveryPending: false))
    }
}
