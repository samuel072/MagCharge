import Charts
import ChargeCore
import SwiftUI

/// 主窗口的侧栏入口，按照日常操作顺序排列。
enum ChargePage: String, CaseIterable, Identifiable {
    case dashboard, limit, discharge, sailing, heat, calibration, statistics, powerFlow, schedule, settings, other
    var id: Self { self }

    /// 返回侧栏图标。
    var symbol: String {
        switch self {
        case .dashboard: "rectangle.grid.2x2"
        case .limit: "gauge.with.dots.needle.67percent"
        case .discharge: "arrow.down.circle"
        case .sailing: "waveform.path"
        case .heat: "thermometer.high"
        case .calibration: "arrow.trianglehead.clockwise"
        case .statistics: "chart.xyaxis.line"
        case .powerFlow: "point.3.connected.trianglepath.dotted"
        case .schedule: "calendar.badge.clock"
        case .settings: "gearshape"
        case .other: "list.bullet.rectangle"
        }
    }

    /// 返回当前语言中的页面名称。
    @MainActor func title(_ model: AppModel) -> String {
        switch self {
        case .dashboard: model.text("仪表盘", "Dashboard")
        case .limit: model.text("充电限制", "Charge limit")
        case .discharge: model.text("放电", "Discharge")
        case .sailing: model.text("航行模式", "Sailing mode")
        case .heat: model.text("过热保护", "Heat protection")
        case .calibration: model.text("电池校准", "Calibration")
        case .statistics: model.text("统计", "Statistics")
        case .powerFlow: model.text("功率流", "Power flow")
        case .schedule: model.text("定时任务", "Schedule")
        case .settings: model.text("设置", "Settings")
        case .other: model.text("其他", "Other")
        }
    }
}

/// 独立于菜单栏面板的设置与诊断窗口。
struct ChargeWindow: View {
    @ObservedObject var model: AppModel
    @State var page: ChargePage? = .dashboard
    @State private var historyHours = 24
    @State private var resetConfirm = false

    /// 侧栏保持可读，内容区独立滚动。
    var body: some View {
        NavigationSplitView {
            List(ChargePage.allCases, selection: $page) { item in
                Label(item.title(model), systemImage: item.symbol).tag(item)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 178, ideal: 192)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    Divider()
                    Text("MagCharge").font(.headline)
                    Text(model.isMock ? "Mock · \(model.text("模拟模式", "Simulation"))" : model.powerTitle)
                        .font(.caption).foregroundStyle(model.isMock ? .orange : .secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .bottom], 14)
            }
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text((page ?? .dashboard).title(model)).font(.system(size: 30, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if let warning = model.warning {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).font(.callout)
                    }
                    content(page ?? .dashboard)
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(26)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(.background)
        }
        .frame(minWidth: 740, minHeight: 570)
    }

    /// 选择当前页面并为每种操作展示独立状态。
    @ViewBuilder private func content(_ page: ChargePage) -> some View {
        switch page {
        case .dashboard: dashboard
        case .limit: limits
        case .discharge: discharge
        case .sailing: sailing
        case .heat: heat
        case .calibration: calibration
        case .statistics: statistics
        case .powerFlow: PowerFlowPanel(model: model)
        case .schedule: SchedulePanel(model: model)
        case .settings: settings
        case .other: other
        }
    }

    /// 展示主状态、关键指标和事件。
    private var dashboard: some View {
        VStack(alignment: .leading, spacing: 16) {
            card {
                HStack(spacing: 20) {
                    Image(systemName: model.powerState?.symbol ?? "battery.50percent")
                        .font(.system(size: 43)).foregroundStyle(.mint)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.displayPercent.map { "\($0)%" } ?? "—")
                            .font(.system(size: 54, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text(model.powerTitle).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .leading, spacing: 8) {
                        metric(model.text("温度", "Temperature"), model.battery?.sample.temperatureCelsius.map { number($0, "°C") })
                        metric(model.text("健康度", "Health"), model.healthValue)
                        metric(model.text("循环数", "Cycles"), model.battery?.cycleCount.map(String.init))
                    }
                    .frame(width: 152)
                }
                ProgressView(value: Double(model.displayPercent ?? 0), total: 100).tint(.mint)
                Text(model.policyTitle).font(.callout)
            }
            HStack {
                Button(model.text("放电", "Discharge"), systemImage: "arrow.down.circle") { model.toggleDischarge() }
                    .disabled(model.calibrating)
                Button(model.text("一键充满", "Top up"), systemImage: "bolt") { model.toggleTopUp() }
                    .disabled(model.calibrating)
                Button(model.text("电池校准", "Calibration"), systemImage: "arrow.clockwise") {
                    page = .calibration
                    if (model.batteryPercent ?? 0) >= 15, !model.calibrating { model.runOperation(.calibrate) }
                }
                if model.status.operation == .pause {
                    Button(model.text("恢复充电策略", "Resume charge policy")) { model.runOperation(nil) }
                }
            }
            .disabled(!model.canOperate)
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

    /// 汇总运行、菜单栏、语言和助手选项。
    private var settings: some View {
        VStack(alignment: .leading, spacing: 16) {
            card {
                Toggle(model.text("登录时启动", "Launch at login"),
                       isOn: Binding(get: { model.options.startAtLogin }, set: { model.setLogin($0) }))
                Toggle(model.text("睡眠时停止充电", "Stop charging in sleep"), isOn: $model.settings.stopChargingWhileSleeping)
                Toggle(model.text("到达充电上限前禁止闲置休眠", "Prevent idle sleep until limit"),
                       isOn: $model.settings.preventIdleSleepBeforeLimit)
                Toggle(model.text("显示硬件电池百分比", "Show hardware battery percentage"), isOn: $model.options.hardwarePercentage)
                Toggle(model.text("菜单栏显示电量", "Show menu bar percentage"), isOn: $model.options.showPercentage)
                Toggle(model.text("MagSafe 灯色管理", "Manage MagSafe LED"), isOn: $model.settings.magSafeControl)
                Toggle(model.text("系统通知", "Notifications"),
                       isOn: Binding(get: { model.options.notifications }, set: { model.setNotifications($0) }))
                Picker(model.text("语言", "Language"), selection: $model.options.english) {
                    Text("简体中文").tag(false)
                    Text("English").tag(true)
                }
                .pickerStyle(.segmented)
            }
            card {
                Text(model.text("关机停充 · 当前固件仅可维持已应用的充电上限。",
                                "Shutdown charging · Current firmware can retain the applied limit."))
                    .foregroundStyle(.secondary)
                Text(model.text("快捷键 · ⌘⌥T 切换充满，⌘⌥D 切换放电（窗口内）。",
                                "Keyboard · ⌘⌥T toggles top-up, ⌘⌥D toggles discharge in the window."))
                    .foregroundStyle(.secondary)
                HStack {
                    HelperControls(model: model)
                    Button(model.text("卸载助手", "Uninstall helper")) { model.uninstallHelper() }.disabled(model.isMock)
                    Button(model.text("恢复默认", "Restore defaults")) { resetConfirm = true }
                }
                Text(model.text("检查更新 · 本地开发版", "Updates · Local development build"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog(model.text("恢复 MagCharge 默认设置？", "Restore MagCharge defaults?"), isPresented: $resetConfirm) {
            Button(model.text("恢复默认", "Restore defaults"), role: .destructive) { model.resetDefaults() }
        }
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
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.quaternary.opacity(0.48), in: RoundedRectangle(cornerRadius: 12))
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
