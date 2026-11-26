import Darwin
import Foundation
import IOKit.ps

/// 同一次 IORegistry 采样得到的电池数据。未提供的传感器字段保留为空。
public struct BatteryStatistics {
    public let sample: BatterySample
    public let maximumCapacity: Int?
    public let designCapacity: Int?
    public let cycleCount: Int?
    public let voltage: Double?
    public let current: Double?
    public let adapterWatts: Int?
    public let adapterFirmware: String?
    public let hardwarePercent: Int?
    public let systemInputWatts: Double?

    /// 将当前估算的最大容量与额定设计容量比较，保留大于 100% 的测量结果。
    public var estimatedHealthPercent: Double? {
        guard let maximumCapacity, let designCapacity else { return nil }
        return 100 * Double(maximumCapacity) / Double(designCapacity)
    }

    /// 用有符号电池电流和电压估算电池端功率，负值代表从电池取电。
    public var batteryWatts: Double? {
        guard let voltage, let current else { return nil }
        return voltage * current
    }
}

/// 读取系统电源信息，不写入 SMC 或修改系统设置。
public enum BatteryObservation {
    /// 读取充电策略使用的电量、供电来源和温度。
    public static func read() throws -> BatterySample {
        try statistics().sample
    }

    /// 从一份 AppleSmartBattery 属性字典读取电池芯片提供的遥测数据。
    public static func statistics() throws -> BatteryStatistics {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard entry != IO_OBJECT_NULL else { throw BatteryReadError.unavailable }
        defer { IOObjectRelease(entry) }

        var properties: Unmanaged<CFMutableDictionary>?
        let result = IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0)
        guard result == KERN_SUCCESS,
              let fields = properties?.takeRetainedValue() as? [String: Any],
              let currentCapacity = fields["CurrentCapacity"] as? Int,
              let reportedMaximum = positive(fields["MaxCapacity"]),
              (0...reportedMaximum).contains(currentCapacity),
              let external = fields["ExternalConnected"] as? Bool,
              let charging = fields["IsCharging"] as? Bool else { throw BatteryReadError.unavailable }

        // ExternalConnected 仅表明物理连接。系统可能已切换到电池，需独立读取实际供电来源。
        let powerInfo = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let source = powerInfo.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
        let adapter = source.map { $0 == kIOPSACPowerValue } ?? external
        let percent = Int((100 * Double(currentCapacity) / Double(reportedMaximum)).rounded())
        let temperature = (fields["Temperature"] as? Int).flatMap { (1...10_000).contains($0) ? Double($0) / 100 : nil }
        let current = (fields["InstantAmperage"] ?? fields["Amperage"]) as? NSNumber
        let currentAmps = current.map { Double($0.int64Value) / 1_000 }
        let sample = BatterySample(percent, pluggedIn: external || adapter || charging, usingAdapter: adapter,
                                   isCharging: charging, temperatureCelsius: temperature, batteryCurrentAmps: currentAmps)
        let capacity = positive(fields["AppleRawMaxCapacity"]) ?? positive(fields["NominalChargeCapacity"])
        let rawPercent = positive(fields["AppleRawMaxCapacity"]).flatMap { maximum in
            (fields["AppleRawCurrentCapacity"] as? Int).map { Int((100 * Double($0) / Double(maximum)).rounded()) }
        }
        let adapterDetails = fields["AdapterDetails"] as? [String: Any]
        let telemetry = fields["PowerTelemetryData"] as? [String: Any]
        // SystemPowerIn 为 mW，与输入端电压 mV 乘电流 mA 的换算相符。
        let inputWatts = positive(telemetry?["SystemPowerIn"]).map { Double($0) / 1_000 }
        return BatteryStatistics(sample: sample, maximumCapacity: capacity, designCapacity: positive(fields["DesignCapacity"]),
                                 cycleCount: fields["CycleCount"] as? Int,
                                 voltage: positive(fields["Voltage"]).map { Double($0) / 1_000 },
                                 current: currentAmps,
                                 adapterWatts: positive(adapterDetails?["Watts"]),
                                 adapterFirmware: (adapterDetails?["FwVersion"] ?? adapterDetails?["FirmwareVersion"]).map { String(describing: $0) },
                                 hardwarePercent: rawPercent.map { min(100, max(0, $0)) },
                                 systemInputWatts: inputWatts)
    }

    /// 返回系统 1、5、15 分钟的平均负载。系统未给齐三个值时不在页面填入估算。
    public static func loadAverages() -> [Double] {
        var values = [Double](repeating: 0, count: 3)
        return getloadavg(&values, Int32(values.count)) == 3 ? values : []
    }

    /// 容量、额定功率等标量必须为正，避免在健康百分比中使用无效分母。
    private static func positive(_ value: Any?) -> Int? {
        guard let number = value as? Int, number > 0 else { return nil }
        return number
    }
}

/// 表示系统缺少可用于充电控制的电池采样。
public enum BatteryReadError: LocalizedError {
    case unavailable

    /// 给菜单栏提供可读的采样失败说明。
    public var errorDescription: String? { "无法读取电池和适配器状态。" }
}
