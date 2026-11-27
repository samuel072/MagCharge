import AppKit
import Charts
import ChargeCore
import SwiftUI

/// 七个主页面与可从主页面进入的功能详情。
enum ChargePage: String, CaseIterable, Identifiable {
    case dashboard, schedule, settings, charge, advanced, appearance, popup
    case limit, discharge, sailing, heat, calibration, statistics, powerFlow, other

    static let sidebar: [Self] = [.dashboard, .schedule, .settings, .charge, .advanced, .appearance, .popup]

    /// 使用稳定标识保存当前导航位置。
    var id: Self { self }

    /// 详情页沿用所属主页面的侧栏选中状态。
    var parent: Self {
        switch self {
        case .limit, .discharge, .sailing, .heat: .charge
        case .calibration, .other: .advanced
        case .statistics, .powerFlow: .dashboard
        default: self
        }
    }

    /// 返回侧栏或详情所用的系统图标。
    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .schedule: "calendar.badge.clock"
        case .settings: "gearshape"
        case .charge: "battery.100percent.bolt"
        case .advanced: "slider.vertical.3"
        case .appearance: "paintbrush"
        case .popup: "display"
        case .limit: "gauge.with.dots.needle.67percent"
        case .discharge: "arrow.down.circle"
        case .sailing: "waveform.path"
        case .heat: "thermometer.high"
        case .calibration: "arrow.trianglehead.clockwise"
        case .statistics: "chart.xyaxis.line"
        case .powerFlow: "point.3.connected.trianglepath.dotted"
        case .other: "list.bullet.rectangle"
        }
    }

    /// 返回当前语言中的页面名称。
    @MainActor func title(_ model: AppModel) -> String {
        switch self {
        case .dashboard: model.text("仪表板", "Dashboard")
        case .schedule: model.text("计划", "Schedule")
        case .settings: model.text("通用", "General")
        case .charge: model.text("充电", "Charging")
        case .advanced: model.text("高级设置", "Advanced")
        case .appearance: model.text("外观", "Appearance")
        case .popup: model.text("弹出窗口", "Popover")
        case .limit: model.text("充电限制", "Charge limit")
        case .discharge: model.text("放电", "Discharge")
        case .sailing: model.text("航行模式", "Sailing mode")
        case .heat: model.text("过热保护", "Heat protection")
        case .calibration: model.text("电池校准", "Calibration")
        case .statistics: model.text("统计", "Statistics")
        case .powerFlow: model.text("功率流", "Power flow")
        case .other: model.text("诊断与历史", "Diagnostics and history")
        }
    }
}
/// 让窗口内的导航和 AppKit 的设置入口共用当前页面。
@Observable
final class ChargeWindowNavigation {
    var page: ChargePage

    /// 从指定页面初始化导航，默认显示仪表板。
    init(page: ChargePage = .dashboard) {
        self.page = page
    }
}

/// 独立于菜单栏面板的设置与诊断窗口。
struct ChargeWindow: View {
    static let preferredSize = CGSize(width: 1160, height: 720)
    static let minimumSize = CGSize(width: 740, height: 530)

    @ObservedObject var model: AppModel
    var navigation = ChargeWindowNavigation()
    @FocusState private var focusedSidebarPage: ChargePage?
    @State private var hoveredPage: ChargePage?
    @State private var historyHours = 24
    @State private var resetConfirm = false
    @Environment(\.colorScheme) private var scheme

    /// 使用共享导航同步侧栏与设置快捷键。
    private var page: ChargePage {
        get { navigation.page }
        nonmutating set { navigation.page = newValue }
    }

    /// 固定导航列与独立滚动的内容区。
    var body: some View {
        let palette = PrototypePalette(scheme: scheme)
        HStack(spacing: 0) {
            sidebar
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if page != page.parent {
                        Button { page = page.parent } label: {
                            Label(page.parent.title(model), systemImage: "chevron.left")
                        }
                        .buttonStyle(PrototypeButtonStyle())
                        Text(page.title(model)).font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                    }
                    if let warning = model.warning {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .padding(.vertical, 13).padding(.horizontal, 18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(scheme == .dark ? Color.orange : Color(red: 0.54, green: 0.29, blue: 0))
                            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    }
                    content
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .id(page)
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .foregroundStyle(palette.text)
        .tint(palette.accent)
        .background(palette.window)
        .buttonStyle(PrototypeButtonStyle())
        .ignoresSafeArea(.container, edges: .top)
    }

    /// 原生窗口按钮保留在侧栏上方，两处助手入口保持可达。
    private var sidebar: some View {
        let palette = PrototypePalette(scheme: scheme)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 6) {
                ForEach(ChargePage.sidebar) { item in
                    let selected = page.parent == item
                    Button { page = item } label: {
                        HStack(spacing: 13) {
                            Image(systemName: item.symbol).font(.system(size: 18)).frame(width: 22)
                            Text(item.title(model)).font(.system(size: 15, weight: selected ? .medium : .regular))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 48)
                        .foregroundStyle(selected ? palette.accent : palette.text)
                        .background(selected || hoveredPage == item ? palette.selected : .clear,
                                    in: RoundedRectangle(cornerRadius: 14))
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .focused($focusedSidebarPage, equals: item)
                    .onHover { hovering in
                        if hovering { hoveredPage = item }
                        else if hoveredPage == item { hoveredPage = nil }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .onChange(of: page.parent) { _, selectedPage in
                if let focusedSidebarPage, focusedSidebarPage != selectedPage {
                    self.focusedSidebarPage = nil
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                let ready = model.isMock || model.helperProtocolVersion >= 2
                Button {
                    if ready { model.configure(!model.status.active) }
                    else { model.installHelper() }
                } label: {
                    Image(systemName: "power").font(.system(size: 23))
                        .frame(width: 50, height: 50)
                        .background(palette.button, in: RoundedRectangle(cornerRadius: 15, style: .circular))
                }
                .buttonStyle(.plain)
                .disabled(model.authorizingHelper || (ready && (model.busy || model.battery == nil)))
                .accessibilityLabel(ready ? model.text("切换充电管理", "Toggle charging management") :
                                     model.text("安装后台助手", "Install helper"))
                .help(ready ? (model.status.active ? model.text("停用管理", "Disable management") :
                                model.text("启用管理", "Enable management")) :
                      model.text("打开助手设置", "Open helper settings"))
                Button(model.text("诊断", "Diagnostics")) { page = .other }
                    .buttonStyle(PrototypeButtonStyle(sidebar: true))
                    .disabled(model.authorizingHelper)
            }
            .padding(.horizontal, 10)
        }
        .padding(.top, 59)
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
        .frame(width: 232)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.text("主导航", "Main navigation"))
    }

    /// 将现有功能分配到原型七个主页面及对应详情。
    @ViewBuilder private var content: some View {
        switch page {
        case .dashboard: dashboard
        case .schedule: SchedulePanel(model: model)
        case .settings: general
        case .charge: charging
        case .advanced: advanced
        case .appearance: appearance
        case .popup: PopoverSettingsPanel(model: model)
        case .limit: limits
        case .discharge: discharge
        case .sailing: sailing
        case .heat: heat
        case .calibration: calibration
        case .statistics: statistics
        case .powerFlow: card { PowerFlowPanel(model: model) }
        case .other: other
        }
    }

    /// 在仪表板卡片之后保留高频动作和最近事件。
    private var dashboard: some View {
        VStack(alignment: .leading, spacing: 16) {
            PrototypeDashboard(model: model, navigate: { page = $0 })
            card {
                Text(model.policyTitle).font(.headline)
                HStack {
                    Button(model.text("放电", "Discharge"), systemImage: "arrow.down.circle") { model.toggleDischarge() }
                    Button(model.text("一键充满", "Top up"), systemImage: "bolt") { model.toggleTopUp() }
                    if model.status.operation == .pause {
                        Button(model.text("恢复充电策略", "Resume charge policy")) { model.runOperation(nil) }
                    }
                }
                .buttonStyle(PrototypeButtonStyle())
                .disabled(!model.canOperate || model.calibrating)
                detailButton(.statistics)
            }
            if model.isMock { mockControls }
            card {
                Text(model.text("最近事件", "Recent events")).font(.headline)
                eventRows(limit: 5)
            }
        }
    }

    /// 配置主上限和低电量确认。
    private var limits: some View {
        card {
            ChargeLimitControl(model: model)
            Toggle(model.text("低于 80% 时要求确认", "Confirm limits below 80%"), isOn: $model.options.confirmLowLimit)
            Toggle(model.text("充满后保持到手动恢复", "Keep full until manually restored"), isOn: $model.settings.keepTopUpFull)
                .disabled(model.battery == nil)
            Text(model.policyTitle).foregroundStyle(.secondary)
            Text(model.text("如果系统电池设置已启用优化充电，请检查系统是否在 MagCharge 上限前暂停。",
                            "Check Battery settings if optimized charging stops below your limit."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    /// 配置自动、手动与合盖放电。
    private var discharge: some View {
        card {
            Toggle(model.text("手动放电", "Manual discharge"), isOn: Binding(
                get: { model.status.operation == .discharge && model.status.stage != .completed },
                set: { model.runOperation($0 ? .discharge : nil) }))
                .disabled(!model.canOperate)
            Toggle(model.text("超过充电上限时自动放电", "Discharge above the charge limit"), isOn: $model.settings.autoDischarge)
            Toggle(model.text("允许合盖放电", "Allow clamshell discharge"), isOn: $model.settings.allowClamshellDischarge)
            Toggle(model.text("使用独立放电目标", "Use a separate discharge target"),
                   isOn: Binding(get: { model.settings.dischargeTarget != nil },
                                 set: { model.settings.dischargeTarget = $0 ? model.settings.limit : nil }))
            if model.settings.dischargeTarget != nil {
                Stepper("\(model.text("放电目标", "Target")) · \(model.settings.dischargeTarget ?? model.settings.limit)%",
                        value: Binding(get: { model.settings.dischargeTarget ?? model.settings.limit },
                                       set: { model.settings.dischargeTarget = $0 }), in: ChargeSettings.limits)
            }
            metric(model.text("预计完成", "Estimated time"), model.estimatedDischarge.map { $0.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)) })
            Text(model.text("接着电源时可切到电池供电。到达目标后恢复适配器并暂停充电。",
                            "On AC power, run on battery until the target, then restore adapter power and pause charging."))
                .font(.callout).foregroundStyle(.secondary)
        }
        .disabled(model.battery == nil)
    }

    /// 配置航行模式并展示本次限值计算。
    private var sailing: some View {
        card {
            Toggle(model.text("启用航行", "Enable sailing mode"), isOn: $model.settings.sailingMode)
            Slider(value: Binding(get: { Double(model.settings.sailingRange) },
                                  set: { model.settings.sailingRange = Int($0) }), in: 1...20, step: 1)
                .accessibilityLabel(model.text("航行区间", "Sailing range"))
            SailingRangeBar(lower: model.settings.limit - model.settings.sailingRange, upper: model.settings.limit)
            Text(model.text("上限 \(model.settings.limit)% · 区间 \(model.settings.sailingRange)% · \(model.settings.limit - model.settings.sailingRange)% 时续充",
                            "Limit \(model.settings.limit)% · range \(model.settings.sailingRange)% · resume at \(model.settings.limit - model.settings.sailingRange)%"))
                .monospacedDigit()
            Text(model.text("充满和校准期间暂时退出航行。", "Sailing pauses during top-up and calibration."))
                .foregroundStyle(.secondary)
        }
        .disabled(model.battery == nil)
    }

    /// 展示温度、当前保护状态和准确的到期时间。
    private var heat: some View {
        card {
            if let temperature = model.battery?.sample.temperatureCelsius {
                Toggle(model.text("启用过热保护", "Enable heat protection"), isOn: $model.settings.heatProtection)
                Stepper("\(model.text("温度上限", "Temperature limit")) · \(model.settings.maximumTemperatureCelsius) °C",
                        value: $model.settings.maximumTemperatureCelsius, in: ChargeSettings.heatLimits)
                metric(model.text("当前温度", "Current temperature"), number(temperature, "°C"))
                if let deadline = model.status.thermalDeadline {
                    Text("\(model.status.thermalHold == true ? model.text("暂停充电", "Charging paused") : model.text("恢复充电窗口", "Charging window")) · \(model.seconds(until: deadline)) s")
                        .foregroundStyle(model.status.thermalHold == true ? .orange : .mint)
                        .monospacedDigit()
                } else {
                    Text(model.text("暂未触发", "Inactive")).foregroundStyle(.secondary)
                }
            } else {
                Text(model.text("电池温度不可读，当前无法使用过热保护。",
                                "Battery temperature is unavailable. Heat protection is inactive."))
                    .foregroundStyle(.secondary)
            }
            Text(model.text("校准期间暂停热保护。此固件会暂时切到电池供电以停充。",
                            "Heat protection pauses during calibration. This firmware uses battery power to pause charging."))
                .font(.callout).foregroundStyle(.secondary)
            if model.isMock { mockControls }
        }
    }

    /// 提供校准控制、实际阶段和完成历史。
    private var calibration: some View {
        card {
            HStack {
                Button(model.text("开始校准", "Start calibration"), systemImage: "play.circle") { model.runOperation(.calibrate) }
                    .disabled(!model.canOperate || model.calibrating || (model.batteryPercent ?? 0) < 15)
                if model.calibrating {
                    Button(model.text("取消", "Cancel")) { model.runOperation(nil) }.disabled(model.busy)
                }
            }
            let activeStage = model.status.operation == .calibrate ? model.status.stage : nil
            let steps: [ChargeStage] = [.discharging, .charging, .holdingFull, .returning, .completed]
            let index = steps.firstIndex { $0 == activeStage }
            ProgressView(value: Double(index.map { $0 + 1 } ?? 0), total: 5).tint(.mint)
            ForEach(Array(steps.enumerated()), id: \.offset) { item in
                Label(model.calibrationTitle(item.element), systemImage: index == item.offset ? "circle.inset.filled" : "circle")
                    .foregroundStyle(index == item.offset ? .primary : .secondary)
            }
            let remaining = model.status.calibrationDeadline.map { "\(model.seconds(until: $0) / 60) min" }
                ?? (activeStage == .discharging || activeStage == .returning
                    ? model.estimatedDischarge.map { $0.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)) } : nil)
            metric(model.text("预计阶段剩余", "Stage time remaining"), remaining)
            metric(model.text("最近一次", "Last completed"), model.calibrations.first?.formatted())
            ForEach(Array(model.calibrations.prefix(5)), id: \.self) { date in
                Text(date.formatted()).font(.caption).foregroundStyle(.secondary)
            }
            if model.isMock { mockControls }
        }
    }

    /// 显示实时字段和时间窗口内的采样图。
    private var statistics: some View {
        VStack(alignment: .leading, spacing: 16) {
            card {
                BatteryStatisticsPanel(battery: model.battery, healthValue: model.healthValue,
                                       loadAverages: model.loadAverages, english: model.options.english)
            }
            card {
                Picker(model.text("时间范围", "History window"), selection: $historyHours) {
                    Text("6 h").tag(6)
                    Text("24 h").tag(24)
                    Text("168 h").tag(168)
                }
                .pickerStyle(.segmented)
                let points = model.history.filter { $0.time >= model.clock - Double(historyHours * 3_600) }
                if points.isEmpty {
                    Text(model.text("等待电池采样", "Waiting for battery samples")).foregroundStyle(.secondary)
                } else {
                    Text(model.text("电量 %", "Battery %")).font(.caption)
                    Chart(points) { point in
                        LineMark(x: .value("Time", point.time), y: .value("Battery", point.percent)).foregroundStyle(.mint)
                        PointMark(x: .value("Time", point.time), y: .value("Battery", point.percent)).foregroundStyle(.mint)
                    }
                    .chartYScale(domain: 0...100).frame(height: 112)
                    Text(model.text("电池温度 °C", "Battery temperature °C")).font(.caption)
                    Chart(points) { point in
                        if let temperature = point.temperature {
                            LineMark(x: .value("Time", point.time), y: .value("Temperature", temperature)).foregroundStyle(.orange)
                            PointMark(x: .value("Time", point.time), y: .value("Temperature", temperature)).foregroundStyle(.orange)
                        }
                    }
                    .frame(height: 112)
                }
            }
        }
    }

    /// 通用页面集中应用运行、通知、语言和助手管理。
    private var general: some View {
        settingsCard {
            switchRow(model.text("登录时启动", "Launch at login"),
                      detail: model.text("登录 macOS 后自动打开 MagCharge。", "Open MagCharge when you sign in to macOS."),
                      isOn: Binding(get: { model.options.startAtLogin }, set: { model.setLogin($0) }))
            switchRow(model.text("系统通知", "Notifications"),
                      detail: model.text("接收充电管理与任务执行通知。", "Receive charging and scheduled task notifications."),
                      isOn: Binding(get: { model.options.notifications }, set: { model.setNotifications($0) }))
            PrototypeSettingRow(model.text("语言", "Language")) {
                PrototypePicker(label: model.text("语言", "Language"), selection: $model.options.english,
                                options: [false, true]) { english in
                    english ? "English" : "简体中文"
                }
            }
            PrototypeSettingRow(model.text("后台助手", "Helper"),
                                detail: model.text("通过助手管理充电与 MagSafe。", "Manage charging and MagSafe through the helper.")) {
                HStack {
                    HelperControls(model: model)
                    if !model.isMock && model.helperProtocolVersion >= 2 {
                        Button(model.text("重新安装", "Reinstall")) { model.installHelper() }
                            .disabled(model.busy || model.authorizingHelper)
                    }
                    Button(model.text("卸载助手", "Uninstall")) { model.uninstallHelper() }
                        .disabled(model.isMock || model.busy || model.authorizingHelper)
                }
                .buttonStyle(PrototypeButtonStyle())
            }
            PrototypeSettingRow(model.text("恢复默认设置", "Restore default settings"), divided: false) {
                Button(model.text("恢复默认", "Restore defaults"), role: .destructive) { resetConfirm = true }
                    .buttonStyle(PrototypeButtonStyle(danger: true))
            }
        }
        .confirmationDialog(model.text("恢复 MagCharge 默认设置？", "Restore MagCharge defaults?"), isPresented: $resetConfirm) {
            Button(model.text("恢复默认", "Restore defaults"), role: .destructive) { model.resetDefaults() }
        }
    }

    /// 充电页提供常用开关与策略详情，温度范围仍由应用校验。
    private var charging: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard {
                switchRow(model.text("自动放电", "Automatic discharge"),
                          detail: model.text("接入电源时放电至目标阈值。", "Discharge to the target while plugged in."),
                          isOn: $model.settings.autoDischarge, detailPage: .discharge)
                switchRow(model.text("航行模式", "Sailing mode"),
                          detail: model.text("电量达到续充阈值后再充电。", "Resume charging when the battery reaches the lower threshold."),
                          isOn: $model.settings.sailingMode, detailPage: .sailing)
                switchRow(model.text("热保护", "Heat protection"),
                          detail: model.text("电池超过温度阈值时暂停充电。", "Pause charging above the configured temperature."),
                          isOn: $model.settings.heatProtection, detailPage: .heat,
                          available: model.battery?.sample.temperatureCelsius != nil)
                switchRow(model.text("睡眠前充到上限", "Prevent idle sleep until limit"),
                          detail: model.text("达到充电上限之前阻止闲置休眠。", "Prevent idle sleep until the battery reaches the limit."),
                          isOn: $model.settings.preventIdleSleepBeforeLimit)
                switchRow(model.text("睡眠时停止充电", "Stop charging in sleep"), isOn: $model.settings.stopChargingWhileSleeping)
                switchRow(model.text("硬件电池百分比", "Hardware battery percentage"),
                          detail: model.text("有硬件读数时优先用它显示电量。", "Use the hardware reading when available."),
                          isOn: $model.options.hardwarePercentage)
                PrototypeSettingRow(model.text("热保护温度阈值", "Heat protection threshold"), divided: false) {
                    HStack {
                        Slider(value: Binding(get: { Double(model.settings.maximumTemperatureCelsius) },
                                              set: { model.settings.maximumTemperatureCelsius = Int($0) }),
                               in: Double(ChargeSettings.heatLimits.lowerBound)...Double(ChargeSettings.heatLimits.upperBound), step: 1)
                            .frame(width: 150)
                            .accessibilityLabel(model.text("热保护温度阈值", "Heat protection threshold"))
                        Text("\(model.settings.maximumTemperatureCelsius) °C").monospacedDigit()
                    }
                    .disabled(model.battery?.sample.temperatureCelsius == nil)
                }
            }
            card {
                ChargeLimitControl(model: model)
                detailButton(.limit)
            }
        }
    }

    /// 高级页面集中硬件相关设置与维护入口。
    private var advanced: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard {
                switchRow(model.text("允许合盖放电", "Allow clamshell discharge"),
                          detail: model.text("合盖模式下允许主动放电。", "Allow active discharge with the lid closed."),
                          isOn: $model.settings.allowClamshellDischarge)
                switchRow(model.text("MagSafe LED 控制", "MagSafe LED control"),
                          detail: model.text("由后台助手管理 MagSafe 指示灯。", "Manage the MagSafe LED through the helper."),
                          isOn: $model.settings.magSafeControl)
                PrototypeSettingRow(ChargePage.calibration.title(model)) { detailButton(.calibration) }
                PrototypeSettingRow(ChargePage.other.title(model), divided: false) { detailButton(.other) }
            }
            card {
                Text(model.text("关机停充 · 当前固件仅可维持已应用的充电上限。",
                                "Shutdown charging · Current firmware can retain the applied limit."))
                Text(model.text("快捷键 · ⌘, 打开设置；⌘⌥T 切换充满，⌘⌥D 切换放电（窗口内）。",
                                "Keyboard · ⌘, opens settings. In the window, ⌘⌥T toggles top-up and ⌘⌥D toggles discharge."))
            }
            .font(.callout).foregroundStyle(.secondary)
        }
    }

    /// 菜单栏显示偏好与浅、深色外观在两处入口同步生效。
    private var appearance: some View {
        settingsCard {
            switchRow(model.text("菜单栏显示电量", "Show menu bar percentage"),
                      detail: model.text("在 MagCharge 菜单栏图标旁显示当前电量。", "Display the current level next to the MagCharge menu bar icon."),
                      isOn: $model.options.showPercentage)
            PrototypeSettingRow(model.text("主题模式", "Appearance"),
                                detail: model.text("应用于设置窗口和菜单栏弹窗。", "Applies to the main window and menu bar popover."),
                                divided: false) {
                PrototypePicker(label: model.text("主题模式", "Appearance"), selection: Binding(
                    get: { model.options.appearance ?? .system }, set: { model.options.appearance = $0 }),
                    options: AppearanceMode.allCases) { $0.title(model) }
            }
        }
    }

    /// 复用设置行的原生开关和可选详情入口。
    private func switchRow(_ title: String, detail: String? = nil, isOn: Binding<Bool>,
                           detailPage: ChargePage? = nil, available: Bool = true) -> some View {
        PrototypeSettingRow(title, detail: detail) {
            HStack {
                if let detailPage { detailButton(detailPage, compact: true) }
                Toggle(title, isOn: isOn).toggleStyle(PrototypeSwitchStyle(title: title))
                    .disabled(!available)
            }
        }
    }

    /// 以可聚焦的按钮进入对应功能详情。
    private func detailButton(_ destination: ChargePage, compact: Bool = false) -> some View {
        Button { page = destination } label: {
            if compact { Image(systemName: "chevron.right") }
            else { Label(destination.title(model), systemImage: destination.symbol) }
        }
        .buttonStyle(PrototypeButtonStyle())
        .accessibilityLabel(destination.title(model))
        .help(destination.title(model))
    }

    /// 设置行自己管理垂直留白，分隔线与卡片边缘保持对齐。
    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        PrototypeCard { VStack(spacing: 0, content: content) }
    }

    /// 提供事件、任务历史、导出入口和助手状态。
    private var other: some View {
        VStack(alignment: .leading, spacing: 16) {
            card {
                Text(model.text("诊断", "Diagnostics")).font(.headline)
                metric(model.text("助手协议版本", "Helper protocol version"),
                       model.isMock ? "Mock" : (model.helperProtocolVersion > 0 ? "\(model.helperProtocolVersion)" : nil))
                metric(model.text("硬件能力", "Hardware capabilities"), model.status.hardwareReport)
                metric(model.text("电源状态回读", "Power status readback"), model.status.powerState.map { _ in model.powerTitle })
                metric(model.text("最近控制状态", "Latest controller state"), model.policyTitle)
                Button(model.text("导出日志", "Export log"), systemImage: "square.and.arrow.up") { model.exportEvents() }
            }
            card {
                Text(model.text("任务历史", "Task history")).font(.headline)
                TaskHistoryRows(model: model)
            }
            card {
                Text(model.text("事件记录", "Event log")).font(.headline)
                eventRows(limit: 24)
            }
            Text("MagCharge \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.2") · macOS")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// 提供可控输入，模拟时钟支持快速推进五分钟和一小时。
    private var mockControls: some View {
        card {
            Text("Mock · \(model.text("模拟采样", "Simulation inputs"))").font(.headline).foregroundStyle(.orange)
            Stepper("\(model.text("电量", "Battery")) · \(model.batteryPercent ?? 0)%",
                    value: Binding(get: { model.mockSource?.percent ?? 0 }, set: { model.changeMock(percent: $0) }), in: 0...100)
            Stepper("\(model.text("温度", "Temperature")) · \(number(model.mockSource?.temperatureCelsius ?? 0, "°C"))",
                    value: Binding(get: { model.mockSource?.temperatureCelsius ?? 0 },
                                   set: { model.changeMock(temperature: $0) }), in: 15...50, step: 0.5)
            Toggle(model.text("已接适配器", "Adapter connected"),
                   isOn: Binding(get: { model.mockSource?.pluggedIn == true }, set: { model.changeMock(pluggedIn: $0) }))
            HStack {
                Button("+ 5 min") { model.changeMock(advance: 300) }
                Button("+ 1 h") { model.changeMock(advance: 3_600) }
            }
        }
    }

    /// 只显示最近的指定条数。
    @ViewBuilder private func eventRows(limit: Int) -> some View {
        if model.events.isEmpty {
            Text(model.text("暂无事件", "No events")).foregroundStyle(.secondary)
        }
        ForEach(model.events.prefix(limit)) { event in
            HStack {
                Text(event.message)
                Spacer()
                Text(event.time, style: .time).foregroundStyle(.secondary)
            }
            .font(.callout)
        }
    }

    /// 构造一致的页面分组容器。
    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        PrototypeCard(content: content)
    }

    /// 将数值与标签关联并使用等宽数字。
    private func metric(_ title: String, _ value: String?) -> some View {
        LabeledContent(title, value: value ?? "—").monospacedDigit()
    }

    /// 统一遥测小数精度。
    private func number(_ value: Double, _ unit: String) -> String {
        "\(value.formatted(.number.precision(.fractionLength(1)))) \(unit)"
    }
}
