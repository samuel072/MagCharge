import ChargeCore
import SwiftUI

/// 菜单栏快捷面板，复用独立窗口中的限充输入。
struct ChargePanel: View {
    @ObservedObject var model: AppModel
    let openSettings: () -> Void
    @Environment(\.colorScheme) private var scheme

    /// 展示实时电源状态、上限和高频操作。
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: model.powerState?.symbol ?? "battery.50percent")
                    .font(.system(size: 25)).foregroundStyle(PrototypePalette(scheme: scheme).accent)
                VStack(alignment: .leading) {
                    Text("MagCharge").font(.headline)
                    Text(model.powerTitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(model.displayPercent.map { "\($0)%" } ?? "—")
                    .font(.title.bold()).monospacedDigit()
            }
            if model.isMock { Text("Mock · \(model.text("模拟模式", "Simulation"))").font(.caption).foregroundStyle(.orange) }
            PopoverSummary(model: model)
            PopoverWidgets(model: model)
            ChargeLimitControl(model: model)
            HStack {
                Button(model.status.operation == .discharge && model.status.stage != .completed
                       ? model.text("停止放电", "Stop discharge") : model.text("放电", "Discharge"),
                       systemImage: "arrow.down.circle") { model.toggleDischarge() }
                Button(model.status.operation == .topUp && model.status.policyState == .toppingUp
                       ? model.text("恢复限充", "Restore limit") : model.text("一键充满", "Top up"),
                       systemImage: "bolt") { model.toggleTopUp() }
            }
            .buttonStyle(PrototypeButtonStyle())
            .disabled(!model.canOperate || model.calibrating)
            if model.status.operation == .pause {
                Button(model.text("恢复充电策略", "Resume charge policy")) { model.runOperation(nil) }
            }
            if let warning = model.warning {
                Label(warning, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                HelperControls(model: model)
                Spacer()
                Button(action: openSettings) { Image(systemName: "gearshape") }
                    .accessibilityLabel(model.text("打开设置", "Open settings"))
                    .help(model.text("打开设置（⌘,）", "Open settings (⌘,)"))
            }
        }
        .padding(18)
        .frame(width: 375)
        .background(PrototypePalette(scheme: scheme).window)
        .foregroundStyle(PrototypePalette(scheme: scheme).text)
        .tint(PrototypePalette(scheme: scheme).accent)
        .buttonStyle(PrototypeButtonStyle())
    }
}

/// 同一输入组件用于菜单栏与限充设置，提交时统一校验和确认。
struct ChargeLimitControl: View {
    @ObservedObject var model: AppModel
    @State private var draft: Double?
    @State private var field = ""
    @State private var requested: Int?

    /// 拖动滑块即预览值，释放或输入回车时提交。
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.text("充电上限", "Charge limit")).font(.callout.weight(.medium))
                Spacer()
                TextField(String(model.settings.limit), text: $field)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                    .frame(width: 56).accessibilityLabel(model.text("充电上限", "Charge limit"))
                    .onSubmit { submit(Int(field)); draft = nil }
                Text("%").foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { draft ?? Double(model.settings.limit) },
                                  set: { draft = $0; field = String(Int($0)) }),
                   in: 20...100, step: 1,
                   onEditingChanged: { editing in
                       if !editing { submit(draft.map(Int.init)); draft = nil }
                   })
            .accessibilityLabel(model.text("充电上限", "Charge limit"))
            if model.settings.sailingMode {
                SailingRangeBar(lower: model.settings.resumeAt, upper: model.settings.limit)
                Text("\(model.settings.resumeAt)% – \(model.settings.limit)%")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(model.battery == nil || model.calibrating)
        .onAppear { field = String(model.settings.limit) }
        .onChange(of: model.settings.limit) { _, limit in field = String(limit) }
        .alert(model.text("确认低于 80% 的上限", "Confirm a limit below 80%"),
               isPresented: Binding(get: { requested != nil }, set: { if !$0 { requested = nil } })) {
            Button(model.text("应用", "Apply")) {
                if let requested { model.settings.limit = requested }
                self.requested = nil
            }
            Button(model.text("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(model.text("将充电上限设为 \(requested ?? model.settings.limit)%。",
                            "Set the charge limit to \(requested ?? model.settings.limit)%."))
        }
    }

    /// 保持数字框与真实设置同步，只有有效提交才更改状态。
    private func submit(_ value: Int?) {
        field = String(model.settings.limit)
        guard let value, ChargeSettings.limits.contains(value), value != model.settings.limit else { return }
        if value < 80, model.options.confirmLowLimit { requested = value }
        else { model.settings.limit = value }
    }
}

/// 在从零到满电的刻度上着色航行区间。
struct SailingRangeBar: View {
    let lower: Int
    let upper: Int

    /// 将区间映射到电量刻度上的实际位置。
    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(.secondary.opacity(0.15))
            Capsule().fill(.mint)
                .frame(width: geometry.size.width * Double(upper - lower) / 100)
                .offset(x: geometry.size.width * Double(lower) / 100)
        }
        .frame(height: 5)
        .accessibilityLabel("\(lower)% – \(upper)%")
    }
}

/// 在各页面复用启停、升级和重连入口。
struct HelperControls: View {
    @ObservedObject var model: AppModel

    /// 旧协议助手只能提供读取状态，升级后开放写操作。
    var body: some View {
        if model.isMock || model.helperProtocolVersion >= 2 {
            Button(model.status.active ? model.text("停用管理", "Disable") : model.text("启用管理", "Enable")) {
                model.configure(!model.status.active)
            }
            .disabled(model.busy || model.battery == nil)
        } else {
            Button(model.text("安装或更新助手", "Install helper")) { model.installHelper() }
                .disabled(model.authorizingHelper)
            Button(model.text("重新连接", "Reconnect")) { model.reconnect() }
                .disabled(model.authorizingHelper)
        }
    }
}

extension ChargeMode {
    /// 根据实际供电状态选择不同的菜单栏符号。
    var symbol: String {
        switch self {
        case .charging: "battery.100percent.bolt"
        case .holding: "powerplug.fill"
        case .discharging: "arrow.down.circle.fill"
        case .unplugged: "battery.50percent"
        }
    }

    /// 日志中的供电状态名称。
    var title: String {
        switch self {
        case .charging: "已接电源 · 充电中"
        case .holding: "已接电源 · 暂停充电"
        case .discharging: "已接电源 · 电池放电"
        case .unplugged: "未接电源 · 电池供电"
        }
    }
}

extension ChargeStage {
    /// 校准日志使用的阶段名称。
    var title: String {
        switch self {
        case .discharging: "校准 · 放电至 15%"
        case .charging: "校准 · 回充至 100%"
        case .holdingFull: "校准 · 保持满电 1 小时"
        case .returning: "校准 · 回到原充电上限"
        case .completed: "校准完成"
        }
    }
}
