import AppKit
import ChargeCore
import SwiftUI

/// 用原生 SwiftUI 视图生成可复现的模拟验收截图。
@MainActor
enum ScreenshotCapture {
    /// 依次采集菜单栏面板、侧栏各页和两个运行中的策略状态。
    static func run(destination: URL) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let model = AppModel(mock: true, preview: true)
        try capture(ChargePanel(model: model, openWindow: {}, quit: {}), size: CGSize(width: 375, height: 305),
                    to: destination.appending(path: "popover.png"))
        for page in ChargePage.allCases {
            try capture(ChargeWindow(model: model, page: page), size: CGSize(width: 900, height: 670),
                        to: destination.appending(path: "\(page.rawValue).png"))
        }
        model.runOperation(.calibrate)
        try capture(ChargeWindow(model: model, page: .calibration), size: CGSize(width: 900, height: 670),
                    to: destination.appending(path: "calibration-active.png"))
        model.runOperation(nil)
        model.settings.heatProtection = true
        model.changeMock(temperature: 36)
        try capture(ChargeWindow(model: model, page: .heat), size: CGSize(width: 900, height: 670),
                    to: destination.appending(path: "heat-active.png"))
    }

    /// 先让 AppKit 布局完整窗口，再输出内容视图的 PNG。
    private static func capture<Content: View>(_ content: Content, size: CGSize, to url: URL) throws {
        let rect = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: rect, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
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
