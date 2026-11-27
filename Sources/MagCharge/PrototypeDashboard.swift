import Charts
import ChargeCore
import SwiftUI

/// 将已有电池数据排入参考原型的仪表板卡片。
struct PrototypeDashboard: View {
    @ObservedObject var model: AppModel
    let navigate: (ChargePage) -> Void
    @Environment(\.colorScheme) private var scheme

    /// 三组网格依次展示规格、趋势、功率及容量指标。
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PrototypeDashboardRow(widths: [1.12, 1.30, 1.12]) {
                batterySpecs
                healthSpecs
                adapterSpecs
            }
            PrototypeDashboardRow(widths: [1, 1, 0.95]) {
                BatteryTrendCard(model: model, metric: .level)
                BatteryTrendCard(model: model, metric: .temperature)
                flowAndCalibration
            }
            PrototypeDashboardRow(widths: [1, 1]) {
                snapshot(model.text("电池循环", "Battery cycles"), icon: "arrow.trianglehead.clockwise",
                         value: model.battery?.cycleCount.map { model.text("\($0) 次", "\($0) cycles") }) {
                    Text(model.text("累计充放电循环次数", "Lifetime charge cycles"))
                }
                snapshot(model.text("最大容量", "Maximum capacity"), icon: "heart.fill", value: model.healthValue) {
                    if let estimate = model.systemHealthPercent.map(Double.init) ?? model.battery?.estimatedHealthPercent {
                        ProgressView(value: min(100, max(0, estimate)), total: 100).tint(.orange)
                    }
                }
            }
        }
    }

    /// 展示当前采样的电池电流、端电压、消耗和系统状态。
    private var batterySpecs: some View {
        specs(model.text("电池规格", "Battery specifications"), icon: "bolt") {
            spec(model.text("电流", "Current"), value(model.battery?.current, unit: "A"))
            spec(model.text("电压", "Voltage"), value(model.battery?.voltage, unit: "V"))
            spec(model.text("电池功率", "Battery power"), value(model.battery?.batteryWatts, unit: "W"))
            let load = model.loadAverages.first
            spec(model.text("系统负载 · 1 分钟", "System load · 1 min"),
                 load?.formatted(.number.precision(.fractionLength(2))))
            spec(model.text("低电量模式", "Low Power Mode"), model.isMock ? nil :
                 (ProcessInfo.processInfo.isLowPowerModeEnabled ? model.text("开启", "On") : model.text("关闭", "Off")))
        }
    }

    /// 同时保留容量估算与 macOS 报告值的来源差异。
    private var healthSpecs: some View {
        specs(model.text("电池健康", "Battery health"), icon: "heart.fill") {
            spec(model.text("设计容量", "Design capacity"), model.battery?.designCapacity.map { "\($0) mAh" })
            spec(model.text("实测最大容量", "Measured capacity"), model.battery?.maximumCapacity.map { "\($0) mAh" })
            spec(model.text("容量估算", "Capacity estimate"), value(model.battery?.estimatedHealthPercent, unit: "%"))
            spec(model.text("macOS 报告", "macOS reading"), model.systemHealthPercent.map { "\($0)%" })
            spec(model.text("循环次数", "Cycle count"), model.battery?.cycleCount.map(String.init))
        }
    }

    /// 只显示已有的适配器遥测和铭牌字段。
    private var adapterSpecs: some View {
        specs(model.text("电源适配器规格", "Power adapter"), icon: "powerplug") {
            spec(model.text("采样输入功率", "Observed input"), value(model.battery?.systemInputWatts, unit: "W"))
            spec(model.text("额定功率", "Rated power"), model.battery?.adapterWatts.map { "\($0) W" })
            spec(model.text("固件", "Firmware"), model.battery?.adapterFirmware)
            spec(model.text("物理连接", "Connection"), model.battery.map {
                $0.sample.pluggedIn ? model.text("已连接", "Connected") : model.text("未连接", "Disconnected")
            })
        }
    }

    /// 功率、当前供电和校准入口沿用原型右列的布局。
    private var flowAndCalibration: some View {
        let palette = PrototypePalette(scheme: scheme)
        return VStack(alignment: .leading, spacing: 16) {
            Text(model.text("功率流", "Power flow")).font(.system(size: 13)).foregroundStyle(palette.secondary)
            Button { navigate(.powerFlow) } label: {
                HStack(spacing: 8) {
                    Image(systemName: model.battery?.sample.usingAdapter == true ? "powerplug" : "battery.50percent")
                        .frame(width: 43)
                        .frame(maxHeight: .infinity)
                        .background(palette.soft, in: RoundedRectangle(cornerRadius: 18))
                    Text(flowWatts ?? "—").font(.system(size: 19, weight: .bold)).monospacedDigit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(palette.power, in: RoundedRectangle(cornerRadius: 18))
                    Image(systemName: "display").foregroundStyle(palette.accent)
                        .frame(width: 43)
                        .frame(maxHeight: .infinity)
                        .background(palette.soft, in: RoundedRectangle(cornerRadius: 18))
                }
                .frame(height: 78)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.text("功率流", "Power flow"))
            .accessibilityValue(flowWatts ?? "—")
            Text(model.text("当前供电", "Power source")).font(.system(size: 13)).foregroundStyle(palette.secondary)
            Label(model.powerTitle, systemImage: model.powerState?.symbol ?? "battery.50percent")
                .font(.system(size: 14, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .frame(minHeight: 58)
                .background(palette.soft, in: RoundedRectangle(cornerRadius: 18))
            HStack(spacing: 8) {
                Button { navigate(.calibration) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        let lastRun = model.calibrations.first?.formatted(date: .abbreviated, time: .omitted) ?? "—"
                        Text("\(model.text("最近校准", "Last calibration")) · \(lastRun)")
                            .font(.system(size: 13)).foregroundStyle(palette.secondary)
                        Text(model.calibrating ? model.text("查看校准进度", "Calibration progress") :
                             model.text("校准详情", "Calibration details"))
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                Button {
                    navigate(.calibration)
                    model.runOperation(.calibrate)
                } label: {
                    Image(systemName: "play.fill")
                        .frame(width: 38, height: 38)
                        .background(palette.card, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!model.canOperate || model.calibrating || (model.batteryPercent ?? 0) < 15)
                .accessibilityLabel(model.text("开始校准", "Start calibration"))
                .help(model.text("开始校准", "Start calibration"))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 78)
            .background(palette.soft, in: RoundedRectangle(cornerRadius: 18))
        }
    }

    /// 从已有实测数据选择当前供电路径对应的瓦数。
    private var flowWatts: String? {
        guard let battery = model.battery else { return nil }
        let watts = battery.sample.usingAdapter ? battery.systemInputWatts : battery.batteryWatts.map(abs)
        return value(watts, unit: "W")
    }

    /// 统一规格卡的标题字号和留白。
    private func specs<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        PrototypeCard {
            Label(title, systemImage: icon).font(.system(size: 16, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: content)
        }
    }

    /// 对齐一条规格的标签和数值。
    private func spec(_ title: String, _ value: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).foregroundStyle(PrototypePalette(scheme: scheme).secondary)
            Spacer(minLength: 0)
            Text(value ?? "—").fontWeight(.medium).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .font(.system(size: 14))
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
    }

    /// 显示没有历史采样的累计指标。
    private func snapshot<Content: View>(_ title: String, icon: String, value: String?,
                                         @ViewBuilder content: () -> Content) -> some View {
        PrototypeCard {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13)).foregroundStyle(PrototypePalette(scheme: scheme).secondary)
                    Text(value ?? "—").font(.system(size: 25, weight: .bold)).monospacedDigit()
                }
                Spacer()
                Image(systemName: icon).foregroundStyle(PrototypePalette(scheme: scheme).secondary)
            }
            content().font(.caption).foregroundStyle(PrototypePalette(scheme: scheme).secondary)
        }
    }

    /// 按系统区域格式显示遥测小数和单位。
    private func value(_ measurement: Double?, unit: String) -> String? {
        measurement.map { $0.formatted(.number.precision(.fractionLength(0...2))) + " " + unit }
    }
}

/// 仪表板和菜单栏共享电量及温度图的真实采样和样式。
struct BatteryTrendCard: View {
    /// 选择对应的带时间戳的电池字段。
    enum Metric { case level, temperature }

    @ObservedObject var model: AppModel
    let metric: Metric
    var chartHeight: CGFloat = 216
    @Environment(\.colorScheme) private var scheme

    /// 显示当前值与最近 24 小时的实际记录。
    var body: some View {
        let palette = PrototypePalette(scheme: scheme)
        let tint = metric == .level ? palette.green : palette.accent
        let points = model.history.filter {
            $0.time >= model.clock - 86_400 && (metric == .level || $0.temperature != nil)
        }
        let minimum = lowerBound(points)
        let maximum = upperBound(points)
        PrototypeCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13)).foregroundStyle(palette.secondary)
                    Text(current ?? "—").font(.system(size: 25, weight: .bold)).monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    Image(systemName: metric == .level ? "battery.75percent" : "thermometer.medium")
                    if metric == .level && model.options.hardwarePercentage && model.battery?.hardwarePercent != nil {
                        Text(model.text("历史 · macOS", "History · macOS")).font(.caption)
                    }
                }
                .foregroundStyle(palette.secondary)
            }
            if points.isEmpty {
                Text(model.text("等待历史采样", "Waiting for history"))
                    .font(.caption).foregroundStyle(palette.secondary)
                    .frame(maxWidth: .infinity, minHeight: chartHeight, alignment: .center)
            } else {
                Chart(points) { point in
                    let reading = metric == .level ? Double(point.percent) : (point.temperature ?? 0)
                    AreaMark(x: .value("Time", point.time), yStart: .value("Minimum", minimum),
                             yEnd: .value("Reading", reading))
                        .foregroundStyle(.linearGradient(colors: [tint.opacity(0.36), tint.opacity(0.05)],
                                                          startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Time", point.time), y: .value("Reading", reading))
                        .foregroundStyle(tint).lineStyle(StrokeStyle(lineWidth: 2))
                    if points.count == 1 {
                        PointMark(x: .value("Time", point.time), y: .value("Reading", reading))
                            .foregroundStyle(tint)
                    }
                }
                .chartLegend(.hidden)
                .chartYScale(domain: minimum...maximum)
                .chartXAxis(.hidden)
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisGridLine() } }
                .frame(height: chartHeight)
                .accessibilityLabel(title)
            }
        }
    }

    /// 返回该图对应的中英文标签。
    private var title: String {
        metric == .level ? model.text("电池电量", "Battery level") : model.text("电池温度", "Battery temperature")
    }

    /// 用当前读取值作为卡片主指标。
    private var current: String? {
        switch metric {
        case .level: model.displayPercent.map { "\($0)%" }
        case .temperature:
            model.battery?.sample.temperatureCelsius.map {
                $0.formatted(.number.precision(.fractionLength(1))) + " °C"
            }
        }
    }

    /// 温度图使用实际读数下界，电量图从零开始。
    private func lowerBound(_ points: [BatteryHistoryPoint]) -> Double {
        metric == .level ? 0 : floor((points.compactMap(\.temperature).min() ?? 0) - 2)
    }

    /// 即使只有一个温度样本也保留可读的纵轴跨度。
    private func upperBound(_ points: [BatteryHistoryPoint]) -> Double {
        metric == .level ? 100 : ceil((points.compactMap(\.temperature).max() ?? 0) + 2)
    }
}
