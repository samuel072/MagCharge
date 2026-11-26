import ChargeCore
import Foundation
import IOKit.pwr_mgt

/// 通过 IOKit 持有进程级断言，进程终止时由系统回收。
final class SleepAssertion {
    private var id: IOPMAssertionID = 0
    private var requirement: SleepRequirement?

    /// 类型不变时复用现有断言，切换或取消时释放旧断言。
    func apply(_ next: SleepRequirement?) throws {
        guard next != requirement else { return }
        if id != 0 {
            let result = IOPMAssertionRelease(id)
            guard result == kIOReturnSuccess else { throw AssertionError.failed(result) }
            id = 0
        }
        requirement = nil
        guard let next else { return }
        let type = next == .system ? kIOPMAssertionTypePreventSystemSleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "MagCharge charging operation" as CFString, &id)
        guard result == kIOReturnSuccess else { throw AssertionError.failed(result) }
        requirement = next
    }

    /// 在服务释放对象时再次清理仍然持有的断言。
    deinit { if id != 0 { IOPMAssertionRelease(id) } }
}

/// 保留 IOKit 错误码供助手日志与页面显示。
private enum AssertionError: LocalizedError {
    case failed(IOReturn)

    /// 返回创建或释放断言的错误。
    var errorDescription: String? {
        switch self {
        case .failed(let result): "无法更新睡眠断言（\(String(format: "0x%08x", UInt32(bitPattern: result)))）。"
        }
    }
}
