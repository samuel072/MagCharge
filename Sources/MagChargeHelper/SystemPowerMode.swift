import Foundation

/// 通过本机 pmset 的固定命令切换低电量模式。
enum SystemPowerMode {
    /// 修改电池和适配器的省电设置，耗时超过四秒时终止命令。
    static func setLowPower(_ enabled: Bool) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-a", "lowpowermode", enabled ? "1" : "0"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let complete = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in complete.signal() }
        try process.run()
        guard complete.wait(timeout: .now() + 4) == .success else {
            process.terminate()
            throw PowerModeError.failed
        }
        guard process.terminationStatus == 0 else { throw PowerModeError.failed }
    }
}

/// 表示系统拒绝或未应用低电量模式。
private enum PowerModeError: LocalizedError {
    case failed

    /// 返回可用于界面或快捷指令的说明。
    var errorDescription: String? { "系统未能切换低电量模式。请在「系统设置 → 电池」检查当前选项。" }
}
