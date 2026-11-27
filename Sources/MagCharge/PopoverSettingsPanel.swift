import SwiftUI

/// 菜单栏可选组件的显示顺序及持久化标识。
enum PopoverWidget: String, CaseIterable, Codable, Identifiable {
    case batterySpecifications, powerFlow, levelHistory, temperatureHistory

    /// 使用稳定标识关联配置与实际渲染。
    var id: Self { self }

    /// 提供复选框和组件标题。
    @MainActor func title(_ model: AppModel) -> String {
        switch self {
        case .batterySpecifications: model.text("电池规格卡片", "Battery specifications")
        case .powerFlow: model.text("功率流组件", "Power flow")
        case .levelHistory: model.text("电量曲线图", "Battery level chart")
        case .temperatureHistory: model.text("温度曲线图", "Temperature chart")
        }
    }
}

/// 左侧配置实际菜单栏组件，右侧预览相同的遥测内容。
struct PopoverSettingsPanel: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme

    /// 并排展示配置和预览，小窗口自动堆叠。
    var body: some View {
        PrototypeDashboardRow(widths: [1, 1], minimumColumnWidth: 272) {
            PrototypeCard {
                Text(model.text("弹窗组件配置", "Popover widgets")).font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(PopoverWidget.allCases) { widget in
                        Toggle(widget.title(model), isOn: Binding(
                            get: { model.options.popoverWidgets?.contains(widget) ?? false },
                            set: { enabled in
                                var selected = model.options.popoverWidgets ?? []
                                if enabled { selected.insert(widget) }
                                else { selected.remove(widget) }
                                model.options.popoverWidgets = selected
                            }))
                        .toggleStyle(.checkbox)
                    }
                }
            }
            PrototypeCard {
                Text(model.text("弹窗预览", "Popover preview")).font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 12) {
                    PopoverSummary(model: model)
                    PopoverWidgets(model: model)
                }
                .padding(14)
                .overlay {
                    RoundedRectangle(cornerRadius: 18).strokeBorder(PrototypePalette(scheme: scheme).divider)
                }
            }
        }
    }
}

/// 预览和实际弹窗使用同一电源策略、电量及遥测卡片。
struct PopoverSummary: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme

    /// 显示真实状态与现有遥测，缺失值用占位符。
    var body: some View {
        let palette = PrototypePalette(scheme: scheme)
        let battery = model.battery
        let power = battery?.sample.usingAdapter == true ? battery?.systemInputWatts : battery?.batteryWatts
        VStack(alignment: .leading, spacing: 10) {
            Text(model.policyTitle).font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.secondary)
            if let level = model.displayPercent {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.divider)
                        Capsule().fill(palette.green)
                            .frame(width: geometry.size.width * Double(min(100, max(0, level))) / 100)
                    }
                }
                .frame(height: 8)
                .accessibilityElement()
                .accessibilityLabel(model.text("当前电量", "Battery level"))
                .accessibilityValue("\(level)%")
            }
            HStack(spacing: 10) {
                metric(model.text("功率", "Power"),
                       value: power.map { format($0, unit: "W") })
                metric(model.text("温度", "Temperature"),
                       value: model.battery?.sample.temperatureCelsius.map { format($0, unit: "°C") })
            }
        }
    }

    /// 渲染一条预览遥测指标。
    private func metric(_ title: String, value: String?) -> some View {
        let palette = PrototypePalette(scheme: scheme)
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13)).foregroundStyle(palette.secondary)
            Text(value ?? "—").font(.system(size: 15, weight: .semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(palette.soft, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    /// 使用与原型一致的数字格式和单位间距。
    private func format(_ value: Double, unit: String) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + " " + unit
    }
}

/// 两处菜单栏内容共用已经读取的统计、功率流和历史视图。
struct PopoverWidgets: View {
    @ObservedObject var model: AppModel

    /// 预览和弹窗的组件都通过同样的固定高度视口滚动。
    var body: some View {
        let selected = PopoverWidget.allCases.filter { model.options.popoverWidgets?.contains($0) == true }
        if !selected.isEmpty {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(selected) { widget in widgetContent(widget) }
                }
                .padding(.trailing, 5)
            }
            .frame(height: 190)
        }
    }

    /// 按选择显示同一份原生遥测组件。
    @ViewBuilder private func widgetContent(_ widget: PopoverWidget) -> some View {
        switch widget {
        case .batterySpecifications:
            PrototypeCard {
                Text(widget.title(model)).font(.headline)
                BatteryStatisticsPanel(battery: model.battery, healthValue: model.healthValue,
                                       loadAverages: model.loadAverages, english: model.options.english)
            }
        case .powerFlow:
            PrototypeCard {
                Text(widget.title(model)).font(.headline)
                PowerFlowPanel(model: model)
            }
        case .levelHistory:
            BatteryTrendCard(model: model, metric: .level, chartHeight: 90)
        case .temperatureHistory:
            BatteryTrendCard(model: model, metric: .temperature, chartHeight: 90)
        }
    }
}
