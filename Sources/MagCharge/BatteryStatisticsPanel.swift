import ChargeCore
import SwiftUI

/// 显示可读的实时电池与供电遥测，将缺失字段呈现为破折号。
struct BatteryStatisticsPanel: View {
    let battery: BatteryStatistics?
    let healthValue: String?
    let loadAverages: [Double]
    let english: Bool

    /// 容量、健康状况和供电数据分两组，平均负载标出时间窗口。
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            metric((english ? "Full charge capacity" : "最大电池容量"), battery?.maximumCapacity.map { "\($0) mAh" })
            metric((english ? "Design capacity" : "设计容量"), battery?.designCapacity.map { "\($0) mAh" })
            metric((english ? "Battery health" : "电池健康"), healthValue)
            metric((english ? "Cycles" : "循环次数"), battery?.cycleCount.map(String.init))
            metric((english ? "Temperature" : "电池温度"), battery?.sample.temperatureCelsius.map { format($0, unit: " °C", precision: 1) })
            Divider()
            metric((english ? "Voltage" : "电池电压"), battery?.voltage.map { format($0, unit: " V", precision: 2) })
            metric((english ? "Current" : "电池电流"), battery?.current.map { format($0, unit: " A", precision: 2) })
            metric((english ? "Battery power" : "电池功率"), battery?.batteryWatts.map { format($0, unit: " W", precision: 1) })
            metric((english ? "Adapter rating" : "适配器额定功率"), battery?.adapterWatts.map { "\($0) W" })
            metric(english ? "Adapter firmware" : "适配器固件", battery?.adapterFirmware)
            metric((english ? "System load · 1/5/15 min" : "系统负载 · 1/5/15 分钟"), systemLoad)
        }
        .font(.callout)
    }

    /// 每一行将指标名称与其显示值关联，辅助技术可整行读出。
    private func metric(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value ?? "—")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    /// 以当前区域设置格式化小数，并固定精度以避免宽度跳动。
    private func format(_ value: Double, unit: String, precision: Int) -> String {
        value.formatted(.number.precision(.fractionLength(precision))) + unit
    }

    /// 三个观测窗口均有效时才显示，保留由短到长的顺序。
    private var systemLoad: String? {
        guard loadAverages.count == 3 else { return nil }
        return loadAverages.map { format($0, unit: "", precision: 2) }.joined(separator: " / ")
    }
}
