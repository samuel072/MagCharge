import AppKit
import ChargeCore
import SwiftUI

/// 用原生 SwiftUI 视图生成可复现的模拟验收截图。
@MainActor
enum ScreenshotCapture {
    /// 验证宽窄窗口、两种主题、弹窗组件及两种充电策略。
    static func run(destination: URL) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let model = AppModel(mock: true, preview: true)
        let standard = ChargeWindow.preferredSize
        let compact = ChargeWindow.minimumSize
        model.changeMock(percent: 59, temperature: 31.2, advance: 3_600)
        model.changeMock(percent: 61, temperature: 31.8, advance: 1_800)
        model.changeMock(percent: 64, temperature: 32.4, advance: 1_800)
        var task = ChargeTask(name: "工作日 80% 限制", start: model.clock + 86_400,
                              recurrence: .weekdays, action: .setLimit)
        task.weekdays = Set(2...6)
        model.tasks = [task]

        try capture(ChargePanel(model: model, openSettings: {}), size: CGSize(width: 375, height: 375),
                    to: destination.appending(path: "popover.png"))
        for page in ChargePage.allCases {
            try capture(ChargeWindow(model: model, navigation: .init(page: page)), size: standard,
                        to: destination.appending(path: "\(page.rawValue).png"))
        }
        try capture(ChargeWindow(model: model), size: standard, appearance: .darkAqua,
                    to: destination.appending(path: "dashboard-dark.png"))
        try capture(ChargeWindow(model: model), size: compact,
                    to: destination.appending(path: "dashboard-compact.png"))
        model.options.english = true
        try capture(ChargeWindow(model: model, navigation: .init(page: .charge)), size: compact, appearance: .darkAqua,
                    to: destination.appending(path: "charge-compact-en-dark.png"))
        model.options.english = false
        model.options.popoverWidgets = [.powerFlow, .levelHistory, .temperatureHistory]
        try capture(ChargeWindow(model: model, navigation: .init(page: .popup)), size: compact,
                    to: destination.appending(path: "popup-compact.png"))
        try capture(ChargePanel(model: model, openSettings: {}), size: CGSize(width: 375, height: 565),
                    appearance: .darkAqua, to: destination.appending(path: "popover-widgets-dark.png"))
        model.runOperation(.calibrate)
        try capture(ChargeWindow(model: model, navigation: .init(page: .calibration)), size: standard,
                    to: destination.appending(path: "calibration-active.png"))
        model.runOperation(nil)
        model.settings.heatProtection = true
        model.changeMock(temperature: 36)
        try capture(ChargeWindow(model: model, navigation: .init(page: .heat)), size: standard,
                    to: destination.appending(path: "heat-active.png"))
    }

    /// 先让 AppKit 布局完整窗口，再输出内容视图的 PNG。
    private static func capture<Content: View>(_ content: Content, size: CGSize,
                                               appearance: NSAppearance.Name = .aqua, to url: URL) throws {
        let rect = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: rect, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        let hosting = NSHostingView(rootView: content.frame(maxWidth: .infinity, maxHeight: .infinity).background(.background))
        hosting.appearance = window.appearance
        window.contentView = hosting
        hosting.frame = rect
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: .now + 0.08)
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { throw CocoaError(.fileWriteUnknown) }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url, options: .atomic)
    }
}
