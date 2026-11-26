/// 供交互测试和界面预览使用的独立电池模型。
public final class MockBatterySource {
    public var percent: Int
    public var temperatureCelsius: Double?
    public var pluggedIn = true
    fileprivate var adapterEnabled = true
    fileprivate var chargeEnabled = true
    fileprivate var range: FirmwareLimit?
    private var holding = false

    /// 设置启动时可由用户编辑的模拟采样。
    public init(percent: Int = 64, temperatureCelsius: Double? = 32.4) {
        self.percent = percent
        self.temperatureCelsius = temperatureCelsius
    }

    /// 根据模拟硬件实际收到的命令生成电池状态和统计字段。
    public func statistics() -> BatteryStatistics {
        let adapter = pluggedIn && adapterEnabled
        if let range {
            holding = percent >= Int(range.upper) || (holding && percent > Int(range.lower))
        } else {
            holding = false
        }
        let charging = adapter && chargeEnabled && !holding && percent < 100
        let current = charging ? 1.2 : (adapter ? 0 : -0.85)
        let sample = BatterySample(percent, pluggedIn: pluggedIn, usingAdapter: adapter, isCharging: charging,
                                   temperatureCelsius: temperatureCelsius, batteryCurrentAmps: current)
        return BatteryStatistics(sample: sample, maximumCapacity: 8_012, designCapacity: 8_698, cycleCount: 112,
                                 voltage: 12.4, current: current, adapterWatts: pluggedIn ? 96 : nil,
                                 adapterFirmware: nil, hardwarePercent: percent,
                                 systemInputWatts: adapter ? 18 + 12.4 * max(0, current) : nil)
    }
}

/// 执行真实控制协议的内存替身，不访问系统电源或 SMC。
public final class MockSMCWriter: ChargeHardware {
    private let source: MockBatterySource
    public let managesFirmwareLimit = true
    public private(set) var light: MagSafeLight = .system

    /// 将后续写入应用到指定模拟电池。
    public init(source: MockBatterySource) { self.source = source }
    /// 释放或应用模拟固件区间。
    public func setFirmwareLimit(_ limit: FirmwareLimit?) { source.range = limit }
    /// 读取受上次模拟写入影响的采样。
    public func sample() throws -> BatterySample { source.statistics().sample }
    /// 设置模拟独立停充开关。
    public func setCharging(_ enabled: Bool) { source.chargeEnabled = enabled }
    /// 切换模拟适配器供电。
    public func setAdapter(_ enabled: Bool) { source.adapterEnabled = enabled }
    /// 保存模拟灯色。
    public func setLight(_ light: MagSafeLight) { self.light = light }
}
