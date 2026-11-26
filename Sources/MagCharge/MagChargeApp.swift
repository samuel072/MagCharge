import AppKit
import ChargeCore
import Combine
import SwiftUI

/// 独立管理窗口与菜单栏入口，共用同一个应用模型。
@main
enum MagChargeApp {
    /// 根据参数执行诊断、生成预览或进入非特权菜单栏事件循环。
    @MainActor static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            if arguments == ["--battery-check"] || arguments == ["--statistics-check"] {
                let data = try BatteryObservation.statistics()
                print("Battery: \(data.sample.percent)%; adapter: \(data.sample.usingAdapter); charging: \(data.sample.isCharging)")
                if arguments == ["--statistics-check"] {
                    if let systemHealth = SystemBatteryHealth.read() {
                        print("Battery health: \(systemHealth)% (macOS)")
                    } else if let estimate = data.estimatedHealthPercent {
                        print("Battery health: \(estimate.formatted(.number.precision(.fractionLength(1))))% (capacity estimate)")
                    }
                    print("Temperature:", data.sample.temperatureCelsius as Any, "maximum:", data.maximumCapacity as Any,
                          "design:", data.designCapacity as Any, "cycles:", data.cycleCount as Any,
                          "voltage:", data.voltage as Any, "current:", data.current as Any)
                }
                return
            }
            if arguments == ["--identity-check"] {
                print(ProcessInfo.processInfo.processIdentifier)
                fflush(stdout)
                Thread.sleep(forTimeInterval: 8)
                return
            }
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            if arguments.count == 2, arguments[0] == "--capture-mock" {
                try ScreenshotCapture.run(destination: URL(fileURLWithPath: arguments[1]))
                return
            }
            let delegate = MenuBarDelegate(mock: arguments.contains("--mock"), openWindow: arguments.contains("--window"))
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}

/// 用 AppKit 区分左右键并管理窗口生命周期，页面本身由 SwiftUI 绘制。
@MainActor
final class MenuBarDelegate: NSObject, NSApplicationDelegate {
    private let mock: Bool
    private let openAtStart: Bool
    private(set) var model: AppModel?
    private let popover = NSPopover()
    private var item: NSStatusItem?
    private var window: NSWindow?
    private var shortcutMonitor: Any?
    private var observations = Set<AnyCancellable>()

    /// 记录启动模式，系统启动完成后创建界面和连接。
    init(mock: Bool, openWindow: Bool) {
        self.mock = mock
        openAtStart = openWindow
    }

    /// 初始化状态按钮及认证后的助手连接。
    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel(mock: mock)
        self.model = model
        if !model.isMock { ChargeIntentRunner.model = model }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.button?.target = self
        item.button?.action = #selector(statusClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: ChargePanel(model: model, openWindow: { [weak self] in
            self?.showWindow()
        }, quit: { NSApp.terminate(nil) }))
        model.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.updateButton() }
        }.store(in: &observations)
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command, .option] else { return event }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "t": self.model?.toggleTopUp()
            case "d": self.model?.toggleDischarge()
            default: return event
            }
            return nil
        }
        updateButton()
        model.connect()
        if openAtStart { showWindow() }
    }

    /// 退出前移除窗口内键盘监听。
    func applicationWillTerminate(_ notification: Notification) {
        if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
    }

    /// 左键打开快捷面板，右键切换充满。
    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            model?.toggleTopUp()
            return
        }
        guard let button = item?.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
    }

    /// 更新电源图标和用户选择的电量标签。
    private func updateButton() {
        guard let model, let button = item?.button else { return }
        button.image = NSImage(systemSymbolName: model.powerState?.symbol ?? "battery.50percent",
                               accessibilityDescription: model.powerTitle)
        button.imagePosition = .imageLeading
        button.title = (model.isMock ? "Mock " : "") +
            (model.options.showPercentage ? model.displayPercent.map { "\($0)%" } ?? "" : "")
        button.toolTip = model.powerTitle
    }

    /// 激活独立窗口，关闭后可从齿轮重新打开。
    private func showWindow() {
        guard let model else { return }
        popover.performClose(nil)
        if window == nil {
            let view = ChargeWindow(model: model)
            let newWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 670),
                                     styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                     backing: .buffered, defer: false)
            newWindow.title = "MagCharge"
            newWindow.contentViewController = NSHostingController(rootView: view)
            newWindow.isReleasedWhenClosed = false
            newWindow.center()
            window = newWindow
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
