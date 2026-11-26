import Foundation

/// 表示 macOS 报告的最大容量，或根据原始容量计算的估算值。
public enum BatteryHealthReading: Equatable {
    case system(Int)
    case estimate(Double)

    /// 优先使用系统口径，缺失时才回退到容量比。
    public init?(systemPercent: Int?, capacityEstimate: Double?) {
        if let systemPercent, (1...100).contains(systemPercent) {
            self = .system(systemPercent)
        } else if let capacityEstimate, capacityEstimate.isFinite, capacityEstimate > 0 {
            self = .estimate(capacityEstimate)
        } else {
            return nil
        }
    }
}

/// 从 macOS 系统信息读取电池健康页使用的最大容量百分比。
public enum SystemBatteryHealth {
    /// 运行系统自带的只读查询，超时时释放子进程并返回缺失值。
    public static func read() -> Int? {
        let process = Process()
        let output = Pipe()
        let finished = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPPowerDataType", "-json", "-timeout", "5"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return nil
        }
        if finished.wait(timeout: .now() + .seconds(6)) != .success {
            if process.isRunning { process.terminate() }
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        return maximumCapacity(from: output.fileHandleForReading.readDataToEndOfFile())
    }

    /// 只读取电池健康条目，避免把当前电量或适配器属性当作最大容量。
    public static func maximumCapacity(from data: Data) -> Int? {
        guard let payload = try? JSONDecoder().decode(PowerReport.self, from: data) else { return nil }
        return payload.items.lazy.compactMap { item -> Int? in
            guard let text = item.health?.maximumCapacity, text.hasSuffix("%"),
                  let percent = Int(text.dropLast()), (1...100).contains(percent) else { return nil }
            return percent
        }.first
    }
}

/// 映射系统信息 JSON 中与电池健康度相关的字段。
private struct PowerReport: Decodable {
    let items: [Item]

    enum CodingKeys: String, CodingKey { case items = "SPPowerDataType" }

    /// 条目仅在内置电池信息中包含健康字段。
    struct Item: Decodable {
        let health: Health?
        enum CodingKeys: String, CodingKey { case health = "sppower_battery_health_info" }
    }

    /// 保留系统工具原样输出的百分比。
    struct Health: Decodable {
        let maximumCapacity: String?
        enum CodingKeys: String, CodingKey { case maximumCapacity = "sppower_battery_health_maximum_capacity" }
    }
}
