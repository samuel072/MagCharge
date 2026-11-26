import AppIntents
import ChargeCore
import Foundation

/// 把快捷指令派发到当前应用实例的共享控制模型。
@MainActor
enum ChargeIntentRunner {
    static weak var model: AppModel?

    /// 等待菜单栏启动和助手握手，再返回硬件确认的执行结果。
    static func perform(_ action: ScheduledAction, percent: Int? = nil) async throws {
        for _ in 0..<30 {
            if let model, !model.isMock, model.helperProtocolVersion >= 2, !model.busy {
                let succeeded = await withCheckedContinuation { continuation in
                    model.execute(action, percent: percent) { continuation.resume(returning: $0) }
                }
                guard succeeded else { throw ChargeIntentError.rejected }
                return
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw ChargeIntentError.rejected
    }
}

/// 快捷指令执行失败时返回可读的操作条件。
private enum ChargeIntentError: LocalizedError {
    case rejected

    /// 提示用户检查应用是否正在管理充电。
    var errorDescription: String? { "MagCharge could not apply the action. Check the helper, the battery, and any active calibration." }
}

/// 快捷指令可以在询问确认后更新充电上限。
struct SetChargeLimitIntent: AppIntent {
    static let title: LocalizedStringResource = "Set charge limit"
    static let openAppWhenRun = true

    @Parameter(title: "Charge limit", inclusiveRange: (20, 100))
    var percent: Int

    /// 低于 80% 时沿用应用偏好进行系统确认。
    @MainActor func perform() async throws -> some IntentResult {
        if percent < 80, ChargeIntentRunner.model?.options.confirmLowLimit != false {
            try await requestConfirmation(dialog: "Set the charge limit below 80%?")
        }
        try await ChargeIntentRunner.perform(.setLimit, percent: percent)
        return .result()
    }
}

/// 快捷指令可以放电至指定电量。
struct DischargeIntent: AppIntent {
    static let title: LocalizedStringResource = "Discharge to target"
    static let openAppWhenRun = true

    @Parameter(title: "Target", inclusiveRange: (20, 100))
    var percent: Int

    /// 以共享控制器切换放电，并等待助手回执。
    func perform() async throws -> some IntentResult {
        try await ChargeIntentRunner.perform(.discharge, percent: percent)
        return .result()
    }
}

/// 快捷指令启动一次性充满。
struct TopUpIntent: AppIntent {
    static let title: LocalizedStringResource = "Top up battery"
    static let openAppWhenRun = true

    /// 提交充满动作并检查回执。
    func perform() async throws -> some IntentResult {
        try await ChargeIntentRunner.perform(.topUp)
        return .result()
    }
}

/// 快捷指令启动完整的电池校准流程。
struct StartCalibrationIntent: AppIntent {
    static let title: LocalizedStringResource = "Start battery calibration"
    static let openAppWhenRun = true

    /// 提交校准动作，由助手二次确认电量条件。
    func perform() async throws -> some IntentResult {
        try await ChargeIntentRunner.perform(.calibrate)
        return .result()
    }
}

/// 允许快捷指令显式开启或关闭本机的低电量模式。
struct LowPowerModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Low Power Mode"
    static let openAppWhenRun = true

    @Parameter(title: "Turn on Low Power Mode")
    var enabled: Bool

    /// 等待应用连接后执行已由用户确认的系统电源设置。
    @MainActor func perform() async throws -> some IntentResult {
        try await requestConfirmation(dialog: "Change Low Power Mode for both battery and AC power?")
        for _ in 0..<30 {
            if let model = ChargeIntentRunner.model, model.helperProtocolVersion >= 2 {
                guard await model.setLowPowerMode(enabled) else { throw ChargeIntentError.rejected }
                return .result()
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw ChargeIntentError.rejected
    }
}

/// 向系统索引可直接使用的充电快捷指令。
struct ChargeShortcuts: AppShortcutsProvider {
    /// 提供无需创建个人快捷指令也能发现的入口。
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TopUpIntent(), phrases: ["Top up with \(.applicationName)"],
                    shortTitle: "Top up", systemImageName: "bolt")
        AppShortcut(intent: StartCalibrationIntent(), phrases: ["Calibrate with \(.applicationName)"],
                    shortTitle: "Calibrate", systemImageName: "arrow.clockwise")
    }
}
