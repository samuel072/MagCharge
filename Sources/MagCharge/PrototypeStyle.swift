import AppKit
import SwiftUI

/// 原型中供设置窗口和菜单栏复用的浅色及深色外观。
enum AppearanceMode: String, CaseIterable, Identifiable, Codable {
    case system, light, dark

    /// 用稳定值标识选择项。
    var id: Self { self }

    /// 返回当前语言的主题名称。
    @MainActor func title(_ model: AppModel) -> String {
        switch self {
        case .system: model.text("跟随系统", "System")
        case .light: model.text("浅色", "Light")
        case .dark: model.text("深色", "Dark")
        }
    }
}

/// 将参考窗口的色值映射到原生视图。
struct PrototypePalette {
    let scheme: ColorScheme

    /// 根据当前主题解析两套色值。
    private func color(_ light: UInt32, _ dark: UInt32) -> Color {
        let rgb = scheme == .dark ? dark : light
        return Color(red: Double((rgb >> 16) & 255) / 255,
                     green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }

    var text: Color { color(0x1D1D1F, 0xF2F2F4) }
    var secondary: Color { color(0x8A8A8E, 0x9A9AA0) }
    var card: Color { color(0xEEEAE9, 0x2F2F2F) }
    var soft: Color { color(0xF1EBEB, 0x3A3A3A) }
    var selected: Color { color(0xCBC6CC, 0x4B4F52) }
    var button: Color { color(0xDDD9CF, 0x3A3D43) }
    var track: Color { color(0xD8D5D2, 0x484A50) }
    var accent: Color { color(0x007AFF, 0x0A84FF) }
    var danger: Color { color(0xFF3B30, 0xFF3B30) }
    var green: Color { color(0x4CBF73, 0x4CBF73) }
    var divider: Color { scheme == .dark ? .white.opacity(0.09) : .black.opacity(0.07) }

    /// 复用原型壁纸透过窗口底色后的浅、深色渐变。
    var window: LinearGradient {
        LinearGradient(colors: [color(0xECDFD1, 0x292D38), color(0xE5DCE3, 0x272D33),
                                color(0xDCE3EB, 0x2C293B), color(0xD9E2EB, 0x282935)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 功率卡片采用原型的蓝紫渐变。
    var power: LinearGradient {
        LinearGradient(colors: [color(0xE3E6F5, 0x3A3D45), color(0xD9D4EE, 0x4A4460)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// 设置卡片可容纳独立表单，也可在等高网格中填充整行。
struct PrototypeCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let content: Content

    /// 接收卡片内容并保留其布局和无障碍语义。
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    /// 使用统一的卡面、边距和圆角。
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.vertical, 16)
            .padding(.horizontal, 22)
            .background(PrototypePalette(scheme: scheme).card, in: RoundedRectangle(cornerRadius: 22))
    }
}

/// 设置行在左侧描述功能，在右侧放置原生控件。
struct PrototypeSettingRow<Control: View>: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let detail: String?
    let divided: Bool
    private let control: Control

    /// 构造有标题、可选说明和可选分隔线的设置行。
    init(_ title: String, detail: String? = nil, divided: Bool = true, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.divided = divided
        self.control = control()
    }

    /// 保留控件标签的无障碍名称，并允许文案按可用宽度换行。
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .medium))
                if let detail {
                    Text(detail).font(.system(size: 13, weight: .regular))
                        .foregroundStyle(PrototypePalette(scheme: scheme).secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            control
        }
        .padding(.vertical, 13)
        .overlay(alignment: .bottom) {
            if divided { Rectangle().fill(PrototypePalette(scheme: scheme).divider).frame(height: 1) }
        }
    }
}

/// 原型中的普通、主要与危险按钮保留 SwiftUI 的原生按键语义。
struct PrototypeButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    var prominent = false
    var danger = false
    var sidebar = false

    /// 统一按钮高度和按压反馈。
    func makeBody(configuration: Configuration) -> some View {
        let palette = PrototypePalette(scheme: scheme)
        return configuration.label
            .font(.system(size: sidebar ? 15 : 14, weight: .regular))
            .lineLimit(1)
            .padding(.horizontal, sidebar ? 12 : 16)
            .frame(minWidth: sidebar ? 90 : nil, minHeight: sidebar ? 50 : 36)
            .background(prominent ? palette.accent : (danger ? .clear : palette.button),
                        in: RoundedRectangle(cornerRadius: sidebar ? 15 : 10, style: .circular))
            .foregroundStyle(prominent ? Color.white : (danger ? palette.danger : palette.text))
            .overlay {
                if danger { RoundedRectangle(cornerRadius: 10, style: .circular).strokeBorder(palette.danger) }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
    }
}

/// 绘制固定尺寸的胶囊开关，沿用原生开关的无障碍操作。
struct PrototypeSwitchStyle: ToggleStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String

    /// 将同一绑定用于点击、键盘操作和无障碍状态。
    func makeBody(configuration: Configuration) -> some View {
        let palette = PrototypePalette(scheme: scheme)
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { configuration.isOn.toggle() }
        } label: {
            Capsule()
                .fill(configuration.isOn ? palette.accent : palette.track)
                .frame(width: 46, height: 28)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(.white)
                        .frame(width: 24, height: 24)
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .padding(.horizontal, 2)
                }
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(title, isOn: configuration.$isOn)
                .toggleStyle(.switch)
                .accessibilityLabel(title)
        }
    }
}

/// 按最长选项确定下拉框宽度，选择时沿用原生菜单。
struct PrototypePicker<Selection: Hashable>: View {
    @Environment(\.colorScheme) private var scheme
    let label: String
    @Binding var selection: Selection
    let options: [Selection]
    let title: (Selection) -> String

    /// 在语言切换时重新计算触发器宽度，并保留当前选项的勾选状态。
    var body: some View {
        let palette = PrototypePalette(scheme: scheme)
        HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                ForEach(options, id: \.self) { option in Text(title(option)).hidden() }
                Text(title(selection))
            }
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
        }
        .font(.system(size: 14))
        .padding(.horizontal, 12)
        .frame(height: 36)
        .foregroundStyle(palette.text)
        .background(palette.button, in: RoundedRectangle(cornerRadius: 10, style: .circular))
        .accessibilityHidden(true)
        .overlay {
            PrototypePopupButton(label: label, selection: $selection, options: options, titles: options.map(title))
        }
        .fixedSize()
    }
}

/// 让原生下拉菜单覆盖整块自绘外观并接收操作。
private struct PrototypePopupButton<Selection: Hashable>: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let label: String
    @Binding var selection: Selection
    let options: [Selection]
    let titles: [String]

    /// 在原生菜单选择变化时写回 SwiftUI 绑定。
    final class Coordinator: NSObject {
        var picker: PrototypePopupButton

        /// 保存当前绑定以及选项顺序。
        init(_ picker: PrototypePopupButton) { self.picker = picker }

        /// 将原生选中索引映射回绑定值。
        @objc func choose(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            if picker.options.indices.contains(index) { picker.selection = picker.options[index] }
        }
    }

    /// 创建供 AppKit 跟踪键盘、鼠标和无障碍操作的对象。
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// 创建只负责交互的原生下拉框。
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.isTransparent = true
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        return button
    }

    /// 同步语言、选项和选中值，保持菜单打开时的选项稳定。
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.picker = self
        if button.itemTitles != titles {
            button.removeAllItems()
            button.addItems(withTitles: titles)
        }
        if let index = options.firstIndex(of: selection), index != button.indexOfSelectedItem {
            button.selectItem(at: index)
        }
        button.setAccessibilityLabel(label)
        button.isEnabled = isEnabled
    }
}

/// 按参考比例等高排列仪表板卡片，在窗口变窄时依次堆叠。
struct PrototypeDashboardRow: Layout {
    let widths: [CGFloat]
    var minimumColumnWidth: CGFloat = 212
    private let spacing: CGFloat = 16

    /// 计算每张卡片用对应列宽排版后的高度。
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 880
        let columns = columnWidths(width, count: subviews.count)
        let heights = zip(subviews, columns).map {
            $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height
        }
        let height = isStacked(width, count: subviews.count)
            ? heights.reduce(0, +) + spacing * CGFloat(max(0, subviews.count - 1))
            : heights.max() ?? 0
        return CGSize(width: width, height: height)
    }

    /// 将卡片放在其列或堆叠位置，横向排列时填满该行高度。
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let stacked = isStacked(bounds.width, count: subviews.count)
        let columns = columnWidths(bounds.width, count: subviews.count)
        var position = bounds.origin
        for (subview, width) in zip(subviews, columns) {
            let height = stacked ? subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height : bounds.height
            subview.place(at: position, anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            if stacked { position.y += height + spacing }
            else { position.x += width + spacing }
        }
    }

    /// 判断每列是否能容纳最小宽度。
    private func isStacked(_ width: CGFloat, count: Int) -> Bool {
        width < CGFloat(count) * minimumColumnWidth + CGFloat(max(0, count - 1)) * spacing
    }

    /// 根据参考稿列比或堆叠布局计算每列宽度。
    private func columnWidths(_ width: CGFloat, count: Int) -> [CGFloat] {
        if isStacked(width, count: count) { return Array(repeating: width, count: count) }
        let available = max(0, width - spacing * CGFloat(max(0, count - 1)))
        let total = widths.reduce(0, +)
        return widths.map { available * $0 / total }
    }
}
