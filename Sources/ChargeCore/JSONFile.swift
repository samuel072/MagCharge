import Foundation

/// 保存单一拥有者管理的本地 JSON，并使用原子替换避免留下部分写入。
public struct JSONFile<Value: Codable> {
    public let url: URL

    /// 指定数据文件路径，首次保存时建立父目录。
    public init(url: URL) { self.url = url }

    /// 在文件不存在时返回空值，权限和解码错误交给调用方处理。
    public func load() throws -> Value? {
        do {
            return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    /// 先编码完整数据，再原子替换目标文件。
    public func save(_ value: Value) throws {
        let data = try JSONEncoder().encode(value)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// 幂等清除已保存的状态。
    public func remove() throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }
}

/// 当前充电操作需要持有的进程级睡眠断言。
public enum SleepRequirement: Equatable {
    case idle, system

    /// 校准维持防休眠，显式允许合盖放电时使用更强的系统断言。
    public static func forStatus(_ status: ChargeStatus, settings: ChargeSettings, pluggedIn: Bool) -> Self? {
        guard status.active, pluggedIn else { return nil }
        if (status.policyState == .discharging || status.mode == .discharging), settings.allowClamshellDischarge {
            return .system
        }
        if status.operation == .calibrate && status.stage != .completed { return .idle }
        if settings.preventIdleSleepBeforeLimit, status.policyState == .charging,
           let percent = status.percent, percent < settings.target { return .idle }
        return nil
    }
}
