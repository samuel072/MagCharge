import ChargeCore
import SwiftUI

/// 以有方向的连接展示当前测量支持的功率流。
struct PowerFlowPanel: View {
    @ObservedObject var model: AppModel

    /// 充电和放电数据使用电池端功率，适配器铭牌另行标示。
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let observed = model.battery?.batteryWatts
            let adapter = model.text("适配器", "Adapter")
            let battery = model.text("电池", "Battery")
            let system = model.text("系统", "System")
            let usingAdapter = model.powerState == .charging || model.powerState == .holding
            let systemPower = model.battery?.systemInputWatts.flatMap { input -> Double? in
                guard usingAdapter, let observed else { return nil }
                return max(0, input - max(0, observed))
            }
            route(adapter, system, label: systemPower.map { "≈ " + watts($0) }
                  ?? (usingAdapter ? model.text("功率不可读", "Power unavailable") : "—"), active: usingAdapter)
            route(adapter, battery, label: observed.flatMap { $0 > 0 ? watts($0) : nil } ?? "—",
                  active: (observed ?? 0) > 0 && model.powerState == .charging)
            route(battery, system, label: observed.flatMap { $0 < 0 ? watts(-$0) : nil } ?? "—",
                  active: (observed ?? 0) < 0 && (model.powerState == .unplugged || model.powerState == .discharging))
            if let rating = model.battery?.adapterWatts {
                Text("\(model.text("适配器额定功率", "Adapter rating")) · \(rating) W")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// 绘制两端节点和指示方向的连接。
    private func route(_ source: String, _ target: String, label: String, active: Bool) -> some View {
        HStack(spacing: 8) {
            Text(source).frame(maxWidth: 90, alignment: .leading)
            VStack(spacing: 3) {
                Text(label).font(.caption.monospacedDigit())
                HStack(spacing: 0) {
                    Capsule().frame(height: active ? 8 : 2)
                    Image(systemName: "arrowtriangle.right.fill")
                }
                .foregroundStyle(active ? Color.mint : Color.secondary.opacity(0.3))
            }
            Text(target).frame(maxWidth: 76, alignment: .trailing)
        }
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    /// 用固定精度显示测得的电池功率。
    private func watts(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " W"
    }
}
