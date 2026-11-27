import AppKit
import ChargeCore
import Foundation
import ServiceManagement
import UserNotifications

/// 保存用户偏好并维护与已签名后台助手的连接。所有界面状态在主线程更新。
@MainActor
final class AppModel: ObservableObject {
    @Published var settings: ChargeSettings {
        didSet {
            guard settings != oldValue, settings.isValid else { return }
            saveSettings()
            if !syncingSettings {
                if isMock { updateMock() }
                else { applyPendingSettings() }
            }
        }
    }
    @Published var options: AppOptions {
        didSet { if options != oldValue { saveSettings() } }
    }
    @Published var tasks: [ChargeTask] = [] {
        didSet { if !syncingSchedule { persistSchedule() } }
    }
    @Published private(set) var taskRuns: [TaskRunRecord] = []
    @Published private(set) var history: [BatteryHistoryPoint] = []
    @Published private(set) var events: [ChargeEvent] = []
    @Published private(set) var calibrations: [Date] = []
    @Published private(set) var mockTime = Date.now
    @Published private(set) var helperProtocolVersion = 0
    @Published private(set) var status = ChargeStatus()
    @Published private(set) var battery: BatteryStatistics?
    @Published private(set) var systemHealthPercent: Int?
    @Published private(set) var loadAverages: [Double] = []
    @Published private(set) var busy = false
    @Published private(set) var helperAvailable = false
    @Published private(set) var connectionMessage: String?
    @Published private(set) var authorizingHelper = false

    let mockSource: MockBatterySource?
    var isMock: Bool { mockSource != nil }
    private let mockController: ChargeController?
    private let settingsFile: JSONFile<SavedAppSettings>
    private let historyFile: JSONFile<[BatteryHistoryPoint]>
    private let eventsFile: JSONFile<[ChargeEvent]>
    private let scheduleFile: JSONFile<ScheduleState>
    private var syncingSchedule = false
    private let preview: Bool
    private var scheduleFloor = Date.now
    private var lastScheduleTick = Date.now
    private var taskRunning = false
    private let calibrationFile: JSONFile<[Date]>
    private var syncingSettings = false
    private var observationTokens: [NSObjectProtocol] = []
    private var displaySleeping = false
    private var nextHealthRefresh = ContinuousClock.now
    private var healthRefreshInProgress = false
    private var connection: NSXPCConnection?
    private var connectionID: UUID?
    private var timer: Timer?
    private var pendingRequest: UUID?
    private var pendingResult: ((Bool) -> Void)?
    private var refreshID: UUID?
    private var appliedSettings: ChargeSettings?
    private var didRequestInitialActivation = false

    /// 读取 JSON 设置并迁移旧版偏好。模拟环境的文件与真实电池数据隔离。
    init(mock: Bool = false, preview: Bool = false) {
        self.preview = preview
        let source = mock ? MockBatterySource() : nil
        mockSource = source
        mockController = source.map { ChargeController(hardware: MockSMCWriter(source: $0)) }
        let directory = URL.applicationSupportDirectory.appending(path: mock ? "MagCharge/Mock" : "MagCharge")
        settingsFile = JSONFile(url: directory.appending(path: "settings.json"))
        historyFile = JSONFile(url: directory.appending(path: "battery-history.json"))
        eventsFile = JSONFile(url: directory.appending(path: "events.json"))
        scheduleFile = JSONFile(url: directory.appending(path: "schedule.json"))
        calibrationFile = JSONFile(url: directory.appending(path: "calibrations.json"))
        let preferences = UserDefaults.standard
        let savedLimit = mock ? 0 : preferences.integer(forKey: "limit")
        let legacy = ChargeSettings(limit: ChargeSettings.limits.contains(savedLimit) ? savedLimit : 65,
                                    autoDischarge: !mock && preferences.bool(forKey: "autoDischarge"))
        let saved = mock ? nil : preferences.data(forKey: "chargeSettings").flatMap {
            try? JSONDecoder().decode(ChargeSettings.self, from: $0)
        }
        let existing = preview ? nil : try? settingsFile.load()
        settings = existing?.charge ?? saved.flatMap { $0.isValid ? $0 : nil } ?? legacy
        options = existing?.options ?? AppOptions()
        if !preview {
            history = (try? historyFile.load()) ?? []
            events = (try? eventsFile.load()) ?? []
            calibrations = (try? calibrationFile.load()) ?? []
            if let schedule = try? scheduleFile.load() {
                tasks = schedule.tasks
                taskRuns = schedule.runs.map { run in
                    var recovered = run
                    if recovered.outcome == .pending { recovered.outcome = .unconfirmed }
                    return recovered
                }
                persistSchedule()
            }
            saveSettings()
            observeWorkspace()
            startTimer()
            refreshSystemHealth()
        }
        sampleBattery(record: !preview)
        if mock {
            helperAvailable = true
            status.active = true
            updateMock()
        }
    }

    /// 释放定时器、系统通知观察者和应用的助手连接。
    deinit {
        timer?.invalidate()
        connection?.invalidate()
        observationTokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }

    /// 保存统一的应用设置 JSON。
    private func saveSettings() {
        guard !preview else { return }
        do { try settingsFile.save(SavedAppSettings(charge: settings, options: options)) }
        catch { connectionMessage = "无法保存设置。\(error.localizedDescription)" }
    }

    /// 显示器睡眠时降低采样频率，唤醒和用户切换时重新同步。
    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                      NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            let token = center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.displaySleeping = event == NSWorkspace.screensDidSleepNotification
                    self.startTimer()
                    if !self.displaySleeping {
                        if event == NSWorkspace.sessionDidBecomeActiveNotification { self.reconnect() }
                        self.refresh()
                    }
                }
            }
            observationTokens.append(token)
        }
    }

    /// 按当前屏幕状态重新安排 UI 采样。
    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: displaySleeping ? 20 : 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer?.tolerance = displaySleeping ? 5 : 0.25
    }

    /// 设备采样为空时，保留助手最后确认的电量供菜单使用。
    var batteryPercent: Int? { battery?.sample.percent ?? status.percent }

    /// 图标使用实际供电状态，优先采用助手含物理插线判定的采样。
    var powerState: ChargeMode? { status.powerState ?? battery?.sample.powerState }

    /// 刷新只读数据，并忽略旧连接或已被写入请求取代的响应。
    func refresh() {
        if isMock {
            mockTime = max(mockTime + 2, .now)
            updateMock()
            checkSchedule()
            return
        }
        sampleBattery()
        if !displaySleeping { refreshSystemHealth() }
        checkSchedule()
        guard !busy, refreshID == nil, let connection else { return }
        let request = UUID()
        refreshID = request
        let id = connectionID
        guard let remote = proxy(connection, error: { [weak self] in self?.disconnected(id) }) else {
            return disconnected(id)
        }
        remote.status { [weak self] data in
            Task { @MainActor in
                guard let self, self.connectionID == id, self.refreshID == request else { return }
                self.refreshID = nil
                self.accept(data, adoptPersistedSettings: true)
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, self.refreshID == request else { return }
            self.disconnected(id)
        }
    }

    /// 仅建立 XPC 连接，启用管理仍需用户主动操作。
    func connect() {
        guard !isMock, connection == nil else { return }
        let id = UUID()
        let link = NSXPCConnection(machServiceName: ChargeHelperIdentity.machService, options: .privileged)
        link.remoteObjectInterface = NSXPCInterface(with: ChargeHelperProtocol.self)
        link.invalidationHandler = { [weak self] in
            Task { @MainActor in self?.disconnected(id) }
        }
        link.interruptionHandler = { [weak self] in
            Task { @MainActor in self?.disconnected(id) }
        }
        connection = link
        connectionID = id
        link.activate()
        refresh()
    }

    /// Requests the system administrator dialog to install or update the helper.
    func installHelper() {
        guard !isMock, !busy, !authorizingHelper else { return }
        launchHelperCommand("安装后台助手")
    }

    /// Installs the helper through the system administrator dialog on first launch.
    func installHelperIfNeeded() {
        let path = "/Library/PrivilegedHelperTools/\(ChargeHelperIdentity.machService)"
        guard !isMock, !FileManager.default.fileExists(atPath: path) else { return }
        installHelper()
    }

    /// Requests system administrator authorization to unregister the helper.
    func uninstallHelper() {
        guard !isMock, !busy, !authorizingHelper else { return }
        launchHelperCommand("卸载后台助手")
    }

    /// Runs the signed app-bundled helper script using macOS authorization UI.
    private func launchHelperCommand(_ name: String) {
        let scriptName = name == "安装后台助手" ? "install-helper" : "uninstall-helper"
        guard let script = Bundle.main.url(forResource: scriptName, withExtension: "sh") else {
            connectionMessage = "无法找到已签名应用包内的助手脚本。"
            return
        }
        let argument = name == "安装后台助手" ? " \(shellArgument(Bundle.main.bundleURL.path))" : ""
        let command = "/bin/bash \(shellArgument(script.path))\(argument)"
        let source = "do shell script \(appleScriptString(command)) with administrator privileges"
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        process.standardOutput = output
        process.standardError = output
        authorizingHelper = true
        connectionMessage = name == "安装后台助手" ? "请在 macOS 管理员授权对话框中允许安装助手。" :
            "请在 macOS 管理员授权对话框中允许移除助手。"
        do {
            try process.run()
        } catch {
            authorizingHelper = false
            connectionMessage = "无法打开 macOS 管理员授权对话框。\(error.localizedDescription)"
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            DispatchQueue.main.async {
                guard let self else { return }
                self.authorizingHelper = false
                guard process.terminationStatus == 0 else {
                    let response = String(decoding: result, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    self.connectionMessage = response.localizedCaseInsensitiveContains("User canceled")
                        ? "助手授权已取消，可以在通用设置中重新安装。" : "助手授权失败。\(response)"
                    return
                }
                self.connectionMessage = nil
                if name == "安装后台助手" { self.reconnect() }
                else { self.clearConnection() }
            }
        }
    }

    /// Quotes one argument for the bundled Bash helper script.
    private func shellArgument(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Encodes the shell command as an AppleScript string literal.
    private func appleScriptString(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// 丢弃当前会话并重新连接已注册的助手。
    func reconnect() {
        guard !isMock else { return }
        clearConnection()
        connect()
    }

    /// 开启管理或将控制交回 macOS。避免与同时运行的 AlDente 争用电源设置。
    func configure(_ enabled: Bool, completion: ((Bool) -> Void)? = nil) {
        if let mockController {
            if !enabled { try? mockController.restoreSystem() }
            status.active = enabled
            updateMock()
            completion?(true)
            return
        }
        let competingApps = ["com.apphousekitchen.aldente-pro", "com.davidwernhart.AlDente"]
        if enabled, competingApps.contains(where: {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        }) {
            connectionMessage = "请先退出 AlDente，再启用 MagCharge。"
            completion?(false)
            return
        }
        guard helperProtocolVersion >= 2 else { return completion?(false) ?? () }
        let snapshot = settings
        guard snapshot.isValid, let data = try? JSONEncoder().encode(snapshot) else { return completion?(false) ?? () }
        request(applied: enabled ? snapshot : nil, completion: completion) { remote, reply in
            remote.configure(settings: data, enabled: enabled, withReply: reply)
        }
    }

    /// 启动或取消一次性充电模式。模式阶段由助手维护，不写入长期偏好。
    func runOperation(_ operation: ChargeOperation?, completion: ((Bool) -> Void)? = nil) {
        guard status.active, helperProtocolVersion >= 2 || isMock else { return completion?(false) ?? () }
        if let mockController {
            do {
                try mockController.startValidated(operation)
                updateMock()
                completion?(true)
            } catch {
                connectionMessage = error.localizedDescription
                completion?(false)
            }
            return
        }
        request(applied: appliedSettings, completion: completion) { remote, reply in
            remote.runOperation(operation?.rawValue, withReply: reply)
        }
    }

    /// 如果用户在上一个请求发送后继续编辑，收到确认后会同步最新配置。
    private func applyPendingSettings() {
        if status.active, settings != appliedSettings { configure(true) }
    }

    /// 串行发送写操作。连接断开或六秒内未收到回执时释放会话，避免界面长期卡在等待状态。
    private func request(applied: ChargeSettings?, completion: ((Bool) -> Void)?,
                         send: (ChargeHelperProtocol, @escaping (Data) -> Void) -> Void) {
        guard !busy, helperAvailable, let connection else { return completion?(false) ?? () }
        let id = UUID()
        let linkID = connectionID
        guard let remote = proxy(connection, error: { [weak self] in self?.disconnected(linkID) }) else {
            disconnected(linkID)
            return completion?(false) ?? ()
        }
        busy = true
        refreshID = nil
        pendingRequest = id
        pendingResult = completion
        connectionMessage = nil
        send(remote) { [weak self] data in
            Task { @MainActor in
                guard let self, self.connectionID == linkID, self.pendingRequest == id else { return }
                self.finishRequest()
                let accepted = self.accept(data)
                let succeeded = accepted && self.status.active == (applied != nil) && self.status.requestRejected != true
                if succeeded { self.appliedSettings = applied }
                completion?(succeeded)
                if succeeded { self.applyPendingSettings() }
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, self.pendingRequest == id else { return }
            self.disconnected(linkID)
        }
    }

    /// 后台低频刷新系统健康度，避免阻塞界面或在快速采样周期内启动子进程。
    private func refreshSystemHealth() {
        guard !isMock, !preview, !healthRefreshInProgress,
              ContinuousClock.now >= nextHealthRefresh else { return }
        healthRefreshInProgress = true
        Task { [weak self] in
            let percent = await Task.detached(priority: .utility) { SystemBatteryHealth.read() }.value
            guard let self else { return }
            self.systemHealthPercent = percent
            self.healthRefreshInProgress = false
            self.nextHealthRefresh = .now + .seconds(percent == nil ? 60 : 900)
        }
    }

    /// 采样遥测并每分钟保留一个历史点，滚动保存七天。
    private func sampleBattery(record: Bool = true) {
        battery = mockSource?.statistics() ?? (try? BatteryObservation.statistics())
        loadAverages = isMock ? [] : BatteryObservation.loadAverages()
        let now = isMock ? mockTime : .now
        guard record, let sample = battery?.sample,
              history.last.map({ now.timeIntervalSince($0.time) >= 60 }) ?? true else { return }
        history.removeAll { now.timeIntervalSince($0.time) > 7 * 86_400 }
        history.append(BatteryHistoryPoint(time: now, sample: sample))
        guard !preview else { return }
        do { try historyFile.save(history) }
        catch { connectionMessage = "无法保存电池采样。\(error.localizedDescription)" }
    }

    /// 使用真实策略驱动模拟硬件，并从模拟采样读取结果。
    private func updateMock() {
        guard let mockController else { return }
        if status.active {
            do { observe(try mockController.update(settings, now: mockTime)) }
            catch { connectionMessage = error.localizedDescription }
        } else {
            status = ChargeStatus()
        }
        sampleBattery()
    }

    /// 修改模拟采样或前移模拟时钟后立即执行完整控制周期。
    func changeMock(percent: Int? = nil, temperature: Double? = nil, pluggedIn: Bool? = nil, advance: TimeInterval = 0) {
        guard let mockSource else { return }
        if let percent { mockSource.percent = percent }
        if let temperature { mockSource.temperatureCelsius = temperature }
        if let pluggedIn { mockSource.pluggedIn = pluggedIn }
        mockTime += advance
        updateMock()
    }

    /// 根据模式转换写入事件并发出通知，重复的采样不会再次通知。
    private func observe(_ next: ChargeStatus) {
        let previous = status
        status = next
        if next.operation == .calibrate, next.stage != previous.stage, let stage = next.stage {
            addEvent(stage.title)
            if stage == .completed {
                calibrations.insert(isMock ? mockTime : .now, at: 0)
                if !preview { try? calibrationFile.save(calibrations) }
            }
        }
        if next.thermalHold == true && previous.thermalHold != true { addEvent("过热保护已暂停充电") }
        if next.thermalHold != true && previous.thermalHold == true { addEvent("过热保护已恢复") }
        if next.mode == .discharging && previous.mode != .discharging { addEvent("已开始放电") }
        if previous.mode == .discharging && next.mode == .holding { addEvent("放电完成") }
        if next.policyState == .limited && previous.policyState != .limited,
           let percent = next.percent, let target = next.target, percent >= target { addEvent("已达到充电上限") }
    }

    /// 保存最近事件，按用户设置发送本机通知。
    func addEvent(_ text: String) {
        events.insert(ChargeEvent(time: isMock ? mockTime : .now, message: text), at: 0)
        if events.count > 200 { events.removeLast(events.count - 200) }
        if !preview { try? eventsFile.save(events) }
        guard options.notifications, !isMock else { return }
        let message = UNMutableNotificationContent()
        message.title = "MagCharge"
        message.body = text
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: message, trigger: nil))
    }

    /// 打开通知时请系统确认授权。
    func setNotifications(_ enabled: Bool) {
        options.notifications = enabled
        if enabled, !isMock {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
                guard !granted else { return }
                Task { @MainActor in self?.connectionMessage = "可在系统设置中允许 MagCharge 通知。" }
            }
        }
    }

    /// 在主应用登录项中登记或移除当前应用。
    func setLogin(_ enabled: Bool) {
        guard !isMock else { options.startAtLogin = enabled; return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            options.startAtLogin = enabled
        } catch { connectionMessage = error.localizedDescription }
    }

    /// 导出当前诊断与最近事件到用户选择的位置。
    func exportEvents() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MagCharge-日志.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let entries = events.map { "\($0.time.formatted())  \($0.message)" }
        let header = "MagCharge · \(isMock ? "Mock" : "助手 v\(helperProtocolVersion)") · \(powerState?.title ?? "无电池数据")"
        do { try ([header] + entries).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) }
        catch { connectionMessage = error.localizedDescription }
    }

    /// 保存任务列表和执行历史，文件替换与领取记录在同一次提交中完成。
    private func persistSchedule() {
        guard !preview else { return }
        do { try scheduleFile.save(ScheduleState(tasks: tasks, runs: taskRuns)) }
        catch { connectionMessage = "无法保存定时任务。\(error.localizedDescription)" }
    }

    /// 在应用运行时领取到期任务，每次启动可选择补跑最近一次。
    private func checkSchedule() {
        let now = clock
        if now.timeIntervalSince(lastScheduleTick) > 35 { scheduleFloor = now }
        lastScheduleTick = now
        guard !taskRunning, canOperate, !calibrating else { return }
        for index in tasks.indices {
            guard let due = tasks[index].due(at: now, notBefore: options.catchUp ? nil : scheduleFloor) else { continue }
            var claimed = tasks
            claimed[index].lastOccurrence = due
            let task = claimed[index]
            let run = TaskRunRecord(time: now, task: task, outcome: .pending)
            let records = Array(([run] + taskRuns).prefix(250))
            do {
                if !preview { try scheduleFile.save(ScheduleState(tasks: claimed, runs: records)) }
            } catch {
                connectionMessage = "无法登记定时任务。\(error.localizedDescription)"
                return
            }
            syncingSchedule = true
            tasks = claimed
            taskRuns = records
            syncingSchedule = false
            taskRunning = true
            execute(task.action, percent: task.percent) { [weak self] succeeded in
                guard let self else { return }
                self.taskRunning = false
                let outcome: TaskRunOutcome = succeeded ? .succeeded : (self.connection == nil && !self.isMock ? .unconfirmed : .failed)
                if let index = self.taskRuns.firstIndex(where: { $0.id == run.id }) {
                    self.taskRuns[index].outcome = outcome
                }
                self.persistSchedule()
                self.addEvent("\(task.name) · \(outcome.title(self))")
            }
            return
        }
    }

    /// 定时任务和快捷指令共享确认过的控制请求。
    func execute(_ action: ScheduledAction, percent: Int?, completion: @escaping (Bool) -> Void) {
        guard canOperate, !calibrating else { return completion(false) }
        switch action {
        case .setLimit:
            guard let percent, ChargeSettings.limits.contains(percent) else { return completion(false) }
            syncingSettings = true
            settings.limit = percent
            syncingSettings = false
            configure(true, completion: completion)
        case .calibrate: runOperation(.calibrate, completion: completion)
        case .topUp: runOperation(.topUp, completion: completion)
        case .pause: runOperation(.pause, completion: completion)
        case .discharge:
            if let percent {
                guard ChargeSettings.limits.contains(percent) else { return completion(false) }
                syncingSettings = true
                settings.dischargeTarget = percent
                syncingSettings = false
                configure(true) { [weak self] accepted in
                    guard accepted, let self else { return completion(false) }
                    self.runOperation(.discharge, completion: completion)
                }
            } else {
                runOperation(.discharge, completion: completion)
            }
        }
    }

    /// 将快捷指令的低电量模式交给已批准的助手。
    func setLowPowerMode(_ enabled: Bool) async -> Bool {
        guard !isMock, helperProtocolVersion >= 2, let connection else { return false }
        return await withCheckedContinuation { continuation in
            var finished = false
            @MainActor func finish(_ message: String?) {
                guard !finished else { return }
                finished = true
                if let message { connectionMessage = message }
                continuation.resume(returning: message == nil)
            }
            guard let remote = proxy(connection, error: { finish("后台助手连接失败。") }) else {
                return finish("后台助手连接失败。")
            }
            remote.setLowPowerMode(enabled) { message in
                Task { @MainActor in finish(message) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(6))
                finish("切换低电量模式超时。")
            }
        }
    }

    /// 取得受限协议的 XPC 代理，将传输错误发送回界面线程。
    private func proxy(_ connection: NSXPCConnection, error: @escaping @MainActor () -> Void) -> ChargeHelperProtocol? {
        connection.remoteObjectProxyWithErrorHandler { _ in
            Task { @MainActor in error() }
        } as? ChargeHelperProtocol
    }

    /// 接受已确认的助手状态，错误响应保留在界面上。
    @discardableResult
    private func accept(_ data: Data, adoptPersistedSettings: Bool = false) -> Bool {
        guard let update = try? JSONDecoder().decode(ChargeStatus.self, from: data) else {
            connectionMessage = "后台助手返回了无法读取的状态。"
            return false
        }
        helperAvailable = true
        if update.requestRejected == true {
            connectionMessage = update.message
            return false
        }
        if connectionMessage?.contains("助手连接失败") == true || connectionMessage?.contains("终端完成") == true {
            connectionMessage = nil
        }
        helperProtocolVersion = update.protocolVersion ?? 0
        if adoptPersistedSettings, appliedSettings == nil, !busy, let confirmed = update.persistedSettings, confirmed.isValid {
            appliedSettings = confirmed
            syncingSettings = true
            settings = confirmed
            syncingSettings = false
        }
        observe(update)
        if ManagementLaunchPolicy.shouldEnable(statusActive: update.active,
                                               protocolVersion: helperProtocolVersion,
                                               activationRequested: didRequestInitialActivation) {
            didRequestInitialActivation = true
            configure(true)
        } else if helperProtocolVersion >= 2 {
            didRequestInitialActivation = true
        }
        return true
    }

    /// 清除写请求状态，允许后续写入。
    private func finishRequest() {
        busy = false
        pendingRequest = nil
        pendingResult = nil
    }

    /// 清除旧连接的身份和状态，延迟回调不会覆盖新会话。
    private func clearConnection() {
        connectionID = nil
        connection?.invalidate()
        connection = nil
        refreshID = nil
        appliedSettings = nil
        let completion = pendingResult
        finishRequest()
        completion?(false)
        helperAvailable = false
        helperProtocolVersion = 0
        status = ChargeStatus()
    }

    /// 只有仍在使用的连接发生故障时才显示对应的安装或重试提示。
    private func disconnected(_ id: UUID?) {
        guard connectionID == id else { return }
        clearConnection()
        connectionMessage = "后台助手连接失败或超时，可重新连接或更新助手。"
    }
}

/// 仅供非特权应用使用的显示、确认和通知偏好。
struct AppOptions: Codable, Equatable {
    var confirmLowLimit = true
    var showPercentage = true
    var hardwarePercentage = false
    var notifications = false
    var startAtLogin = false
    var catchUp = true
    var english = false
    var appearance: AppearanceMode?
    var popoverWidgets: Set<PopoverWidget>?
}

/// 应用持久化入口同时保存控制策略与非特权显示设置。
private struct SavedAppSettings: Codable {
    let charge: ChargeSettings
    let options: AppOptions
}
