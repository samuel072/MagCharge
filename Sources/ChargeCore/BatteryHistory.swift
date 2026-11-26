import Foundation

/// 保存在统计图中的一条带时间戳的采样。
public struct BatteryHistoryPoint: Codable, Identifiable {
    public let time: Date
    public let percent: Int
    public let temperature: Double?
    public var id: Date { time }

    /// 从同一时刻的实际或模拟电池采样提取绘图字段。
    public init(time: Date, sample: BatterySample) {
        self.time = time
        percent = sample.percent
        temperature = sample.temperatureCelsius
    }
}

/// 展示一次策略转换或自动化结果，按时间逆序显示。
public struct ChargeEvent: Codable, Identifiable {
    public let id: UUID
    public let time: Date
    public let message: String

    /// 记录事件发生时刻和面向用户的说明。
    public init(time: Date = .now, message: String) {
        id = UUID()
        self.time = time
        self.message = message
    }
}
