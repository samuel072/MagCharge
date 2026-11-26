/// 固件执行的上下限区间。达到上限停充，降到下限时才重新充电。
public struct FirmwareLimit: Equatable {
    public let lower: UInt8
    public let upper: UInt8

    /// 普通限充使用两个百分点的回差。选择 100% 时释放固件阈值。
    public init?(limit: Int) {
        guard ChargeSettings.limits.contains(limit), limit < 100 else { return nil }
        self.init(lower: limit - 2, upper: limit)
    }

    /// 校验固件要求的 0–100% 有序区间，供航行模式使用。
    public init?(lower: Int, upper: Int) {
        guard lower >= 0, upper <= 100, lower < upper else { return nil }
        self.lower = UInt8(lower)
        self.upper = UInt8(upper)
    }

    /// 按照固件约定把百分比编码为四字节小端格式。
    public static func encode(_ percent: UInt8) -> [UInt8] { [percent, 0, 0, 0] }
}
