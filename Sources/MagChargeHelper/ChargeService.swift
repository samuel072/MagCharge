import ChargeCore
import OSLog
import Foundation
import SMCBridge

/// 在串行队列上处理策略、XPC 会话归属、睡眠通知及异常恢复。
final class ChargeService: NSObject, NSXPCListenerDelegate {
    private let queue = DispatchQueue(label: ChargeHelperIdentity.machService)
    private let clientHash: Data
    private let marker = URL(fileURLWithPath: "/var/db/MagCharge/recover")
    private let persisted = JSONFile<ChargeSettings>(url: URL(fileURLWithPath: "/var/db/MagCharge/settings.json"))
    private let sleepAssertion = SleepAssertion()
    private let logger = Logger(subsystem: ChargeHelperIdentity.machService, category: "power")
    private var controller: ChargeController?
    private var hardware: SMCHardware?
    private var settings = ChargeSettings()
    private var hardwareCapabilities: Bool?
    private var currentStatus = ChargeStatus()
    private var idleState = HelperIdleState(now: .now)
    private var owner: UUID?
    private var ownerUser: uid_t?
    private var needsRestore = true
    private var retryAfter = ContinuousClock.now
    private var sleeping = false
    private var monitoringSleep = false
    private var timer: DispatchSourceTimer?
    private var blinkTimer: DispatchSourceTimer?
    private var signals = [DispatchSourceSignal]()

    /// 使用安装时记录的客户端签名创建空闲助手，启动后检查遗留的恢复标记。
    init(clientHash: Data) {
        self.clientHash = clientHash
    }

    /// 注册睡眠通知和结束信号，并每两秒执行策略或尝试恢复。
    func start() {
        monitoringSleep = mag_observe_sleep(.main) { sleeping in
            runningService?.sleepChanged(sleeping)
        }
        queue.async {
            self.tick()
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(150))
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.activate()
        }
        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: queue)
            source.setEventHandler { [weak self] in
                guard let self else { exit(EXIT_FAILURE) }
                self.stop()
                exit(self.recoveryPending ? EXIT_FAILURE : EXIT_SUCCESS)
            }
            signals.append(source)
            source.activate()
        }
    }

    /// 只接受当前控制台用户运行的、与安装时签名匹配的客户端。
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let user = connection.effectiveUserIdentifier
        let pid = connection.processIdentifier
        guard user == ClientIdentity.consoleUser(), ClientIdentity.matches(pid: pid, cdHash: clientHash) else {
            return false
        }

        let id = UUID()
        connection.exportedInterface = NSXPCInterface(with: ChargeHelperProtocol.self)
        connection.exportedObject = ClientSession(service: self, id: id, user: user, pid: pid)
        connection.invalidationHandler = { [weak self] in self?.disconnect(id) }
        queue.sync { idleState.connect(id) }
        connection.activate()
        return true
    }

    /// 在写硬件使用的同一队列上读取状态，避免回执包含部分更新。
    func status(id: UUID, user: uid_t, withReply reply: @escaping (Data) -> Void) {
        queue.async {
            if self.owner == nil, self.controller != nil, !self.sleeping,
               self.idleState.contains(id), user == ClientIdentity.consoleUser() {
                self.owner = id
                self.ownerUser = user
                self.tick()
            }
            var status = self.currentStatus
            status.hardwareReport = self.hardware?.capabilities
            status.protocolVersion = 2
            if !status.active {
                status.supportsMagSafe = self.hardwareCapabilities ?? self.hardware?.supportsLED
                if let sample = try? BatteryObservation.read() {
                    status.percent = sample.percent
                    status.powerState = sample.powerState
                    status.usingAdapter = sample.usingAdapter
                    status.isCharging = sample.isCharging
                    status.pluggedIn = sample.pluggedIn
                }
            }
            reply(Self.encode(status))
        }
    }

    /// 验证会话仍存活且具备控制权，再打开或释放管理并返回结果。
    func configure(id: UUID, user: uid_t, pid: pid_t, settings: ChargeSettings, enabled: Bool,
                   reply: @escaping (Data) -> Void) {
        queue.async {
            guard self.idleState.contains(id), user == ClientIdentity.consoleUser(),
                  ClientIdentity.matches(pid: pid, cdHash: self.clientHash) else {
                return reply(self.rejection("当前菜单栏应用未获授权。"))
            }
            guard self.owner == nil || self.owner == id else {
                return reply(self.rejection("另一个 MagCharge 会话正在管理电池。"))
            }
            guard settings.isValid else {
                return reply(self.rejection("充电上限、航行区间或温度阈值超出允许范围。"))
            }
            if self.sleeping { return reply(self.rejection("系统正在睡眠，唤醒后再调整充电设置。")) }

            if enabled, self.currentStatus.operation == .calibrate, self.currentStatus.stage != .completed,
               settings.limit != self.settings.limit {
                return reply(self.rejection("请先结束校准，再修改充电上限。"))
            }
            if enabled {
                self.enable(id: id, user: user, settings: settings)
            } else {
                do { try self.persisted.remove() }
                catch { return reply(self.rejection(error.localizedDescription)) }
                self.needsRestore = false
                self.stop()
            }
            self.currentStatus.protocolVersion = 2
            if !enabled, self.recoveryPending {
                return reply(self.rejection(self.currentStatus.message ?? "仍在恢复系统电源控制。"))
            }
            reply(Self.encode(self.currentStatus))
        }
    }

    /// 只有正在管理电源的会话能启动或取消一次性操作，避免多个客户端修改同一流程。
    func runOperation(_ operation: ChargeOperation?, id: UUID, user: uid_t, pid: pid_t,
                      reply: @escaping (Data) -> Void) {
        queue.async {
            guard (self.owner == nil || self.owner == id), self.idleState.contains(id),
                  user == ClientIdentity.consoleUser(), ClientIdentity.matches(pid: pid, cdHash: self.clientHash),
                  let controller = self.controller else {
                return reply(self.rejection("请先在当前应用窗口启用管理。"))
            }
            guard !self.sleeping else { return reply(self.rejection("系统正在睡眠，唤醒后再操作。")) }
            if let operation, operation != .calibrate,
               self.currentStatus.operation == .calibrate, self.currentStatus.stage != .completed {
                return reply(self.rejection("请先取消正在执行的校准。"))
            }
            do { try controller.startValidated(operation) }
            catch { return reply(self.rejection(error.localizedDescription)) }
            self.owner = id
            self.ownerUser = user
            self.tick()
            if self.currentStatus.operationApplied == false {
                let message = self.currentStatus.message ?? "无法切换至电池供电。"
                self.controller?.start(nil)
                self.tick()
                return reply(self.rejection(message))
            }
            reply(Self.encode(self.currentStatus))
        }
    }

    /// 通过系统工具显式切换两个电源配置中的低电量模式。
    func setLowPowerMode(_ enabled: Bool, id: UUID, user: uid_t, pid: pid_t,
                         reply: @escaping (String?) -> Void) {
        queue.async {
            guard self.idleState.contains(id), user == ClientIdentity.consoleUser(),
                  ClientIdentity.matches(pid: pid, cdHash: self.clientHash) else {
                return reply("当前应用未获授权。")
            }
            do {
                try SystemPowerMode.setLowPower(enabled)
                reply(nil)
            } catch {
                reply(error.localizedDescription)
            }
        }
    }

    /// 客户端断开后清理一次性操作，保留基础限充。
    func disconnect(_ id: UUID) {
        queue.async {
            self.idleState.disconnect(id, now: .now)
            if self.owner == id { self.endSession() }
        }
    }

    /// 进入睡眠前执行停充和灯色处理。唤醒后立即重新采样并应用策略。
    func sleepChanged(_ value: Bool) {
        queue.sync {
            sleeping = value
            guard controller != nil else { return }
            if value {
                stopBlinkTimer()
                do {
                    try controller?.prepareForSleep(settings)
                    currentStatus.policyState = .sleepingHold
                } catch {
                    fail(error)
                    return
                }
                do { try controller?.resetLightForSleep() }
                catch { logger.error("休眠前恢复 MagSafe 灯控失败：\(error.localizedDescription, privacy: .public)") }
            } else {
                tick()
            }
        }
    }

    /// 清理遗留的临时动作，建立新的硬件控制并写入恢复标记。
    private func openController() throws {
        guard monitoringSleep else { throw ServiceError.sleepNotifications }
        if recoveryPending { try recover() }
        let hardware = try SMCHardware()
        try Data().write(to: marker, options: .atomic)
        self.hardware = hardware
        hardwareCapabilities = hardware.supportsLED
        controller = ChargeController(hardware: hardware)
    }

    /// 只有硬件确认成功后才保存启用状态，失败会清理临时控制。
    private func enable(id: UUID, user: uid_t, settings: ChargeSettings) {
        do {
            needsRestore = false
            if controller == nil { try openController() }
            let changed = settings != self.settings || owner == nil
            self.settings = settings
            owner = id
            ownerUser = user
            try applyPolicy()
            if changed { try persisted.save(settings) }
        } catch {
            fail(error)
        }
    }

    /// 退出客户端会话后取消临时操作，保留磁盘上已确认的基础限充。
    private func endSession() {
        owner = nil
        ownerUser = nil
        stopBlinkTimer()
        do {
            try sleepAssertion.apply(nil)
            controller?.start(nil)
            try applyPolicy()
            if sleeping {
                stopBlinkTimer()
                try controller?.prepareForSleep(settings)
                try controller?.resetLightForSleep()
                currentStatus.policyState = .sleepingHold
            }
        } catch {
            fail(error)
        }
    }

    /// 启动时先清理上次的临时状态，再从磁盘恢复基础策略。
    private func restoreAtStartup() throws {
        if recoveryPending { try recover() }
        if let previous = try persisted.load(), previous.isValid {
            try openController()
            settings = previous
            try applyPolicy()
        }
        needsRestore = false
    }

    /// 定时刷新硬件。应用退出后，助手继续处理基础策略。
    private func tick() {
        guard !sleeping else { return }
        do {
            if needsRestore {
                guard ContinuousClock.now >= retryAfter else { return }
                try restoreAtStartup()
            }
            guard controller != nil else {
                recoverIfNeeded()
                if idleState.shouldExit(now: .now, recoveryPending: recoveryPending) { exit(EXIT_SUCCESS) }
                return
            }
            if let ownerUser, ownerUser != ClientIdentity.consoleUser() {
                endSession()
            } else {
                try applyPolicy()
            }
        } catch {
            fail(error)
        }
    }

    /// 先配置硬件，再发布经过确认的状态和长时间操作所需的睡眠断言。
    private func applyPolicy() throws {
        guard let controller else { return }
        var effective = settings
        if owner == nil {
            effective.autoDischarge = false
            effective.magSafeControl = false
        }
        var status = try controller.update(effective)
        status.protocolVersion = 2
        let requirement = owner == nil ? nil :
            SleepRequirement.forStatus(status, settings: effective, pluggedIn: status.pluggedIn == true)
        do {
            try sleepAssertion.apply(requirement)
        } catch {
            if status.operation == .calibrate || (status.mode == .discharging && settings.allowClamshellDischarge) {
                throw error
            }
            status.message = error.localizedDescription
        }
        updateBlinkTimer(for: controller)
        status.persistedSettings = settings
        status.supportsMagSafe = hardware?.supportsLED
        status.hardwareReport = hardware?.capabilities
        if settings.magSafeControl, hardware?.supportsLED == false, status.message == nil {
            status.message = "当前固件未提供 MagSafe 灯色控制。"
        }
        currentStatus = status
    }

    /// 只有确认插着电源且切换到电池供电时才启动独立的闪灯计时器。
    private func updateBlinkTimer(for controller: ChargeController) {
        guard controller.isBlinking, hardware?.supportsLED == true else {
            stopBlinkTimer()
            return
        }
        guard blinkTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(500), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self, weak controller] in
            guard let self, let controller else { return }
            do {
                try controller.advanceBlink()
            } catch {
                let warning = "MagSafe 闪灯更新失败。\(error.localizedDescription)"
                self.currentStatus.message = warning
                self.logger.error("\(warning, privacy: .public)")
            }
            if !controller.isBlinking { self.stopBlinkTimer() }
        }
        blinkTimer = timer
        timer.activate()
    }

    /// 睡眠和归还控制前取消闪烁计时器，防止延迟回调再次接管灯色。
    private func stopBlinkTimer() {
        blinkTimer?.cancel()
        blinkTimer = nil
    }

    /// 放弃会话的电源控制权。若有恢复失败，保留标记供后续重试。
    private func stop() {
        stopBlinkTimer()
        try? sleepAssertion.apply(nil)
        owner = nil
        ownerUser = nil
        hardware = nil
        controller = nil
        currentStatus = ChargeStatus()
        recoverIfNeeded()
    }

    /// 先尝试恢复系统电源，再把原始故障和仍待恢复的状态反馈给界面。
    private func fail(_ error: Error) {
        logger.error("\(error.localizedDescription, privacy: .public)")
        stop()
        needsRestore = FileManager.default.fileExists(atPath: persisted.url.path)
        retryAfter = .now + .seconds(5)
        if let recovery = currentStatus.message {
            currentStatus.message = "\(error.localizedDescription) \(recovery)"
        } else {
            currentStatus.message = error.localizedDescription
        }
    }

    /// 表示此前写入的电源控制仍需恢复。
    private var recoveryPending: Bool {
        FileManager.default.fileExists(atPath: marker.path)
    }

    /// 按恢复标记重试电源恢复，并保留可定位到硬件操作的错误原因。
    private func recoverIfNeeded() {
        guard recoveryPending else { return }
        do {
            try recover()
            currentStatus = ChargeStatus()
        } catch {
            logger.error("Recovery failed: \(error.localizedDescription, privacy: .public)")
            currentStatus.message = "正在重试恢复系统电源控制。\(error.localizedDescription)"
        }
    }

    /// 只有所有电源恢复操作成功后才删除系统目录中的恢复标记。
    private func recover() throws {
        let hardware = try SMCHardware()
        try ChargeController(hardware: hardware).restoreSystem()
        try FileManager.default.removeItem(at: marker)
    }

    /// 返回只影响当前请求的错误，保留前端已确认的管理状态。
    private func rejection(_ message: String) -> Data {
        var status = currentStatus
        status.message = message
        status.requestRejected = true
        status.persistedSettings = nil
        return Self.encode(status)
    }

    /// 构造无法解码请求时的回执，避免暴露其他会话的状态。
    fileprivate static func error(_ message: String) -> Data {
        var status = ChargeStatus()
        status.message = message
        status.requestRejected = true
        return encode(status)
    }

    /// 将固定状态结构编码为 XPC 支持的数据值。
    private static func encode(_ status: ChargeStatus) -> Data {
        (try? JSONEncoder().encode(status)) ?? Data()
    }
}

/// 为每个 XPC 连接保存由系统提供的进程标识和用户身份。
private final class ClientSession: NSObject, ChargeHelperProtocol {
    private weak var service: ChargeService?
    private let id: UUID
    private let user: uid_t
    private let pid: pid_t

    /// 记录受信任 Mach 连接提供的身份，不使用客户端上报的进程或用户值。
    init(service: ChargeService, id: UUID, user: uid_t, pid: pid_t) {
        self.service = service
        self.id = id
        self.user = user
        self.pid = pid
    }

    /// 转发状态读取请求。服务已销毁时返回空响应。
    func status(withReply reply: @escaping (Data) -> Void) {
        guard let service else { return reply(Data()) }
        service.status(id: id, user: user, withReply: reply)
    }

    /// 仅解码固定的设置结构。助手还会复核设置范围和会话身份。
    func configure(settings data: Data, enabled: Bool, withReply reply: @escaping (Data) -> Void) {
        guard let service else { return reply(Data()) }
        guard data.count <= 4_096, let settings = try? JSONDecoder().decode(ChargeSettings.self, from: data) else {
            return reply(ChargeService.error("无法读取充电设置，请更新后台助手。"))
        }
        service.configure(id: id, user: user, pid: pid, settings: settings, enabled: enabled, reply: reply)
    }

    /// 转发经身份检查的低电量模式切换。
    func setLowPowerMode(_ enabled: Bool, withReply reply: @escaping (String?) -> Void) {
        guard let service else { return reply("后台助手不可用。") }
        service.setLowPowerMode(enabled, id: id, user: user, pid: pid, reply: reply)
    }

    /// 只接受应用定义的一键满电和校准动作。空值表示结束当前流程。
    func runOperation(_ value: String?, withReply reply: @escaping (Data) -> Void) {
        guard let service else { return reply(Data()) }
        let operation = value.flatMap(ChargeOperation.init(rawValue:))
        guard value == nil || operation != nil else { return reply(ChargeService.error("未知充电操作。")) }
        service.runOperation(operation, id: id, user: user, pid: pid, reply: reply)
    }
}

/// 描述运行环境不满足接管电源控制所需条件的错误。
private enum ServiceError: LocalizedError {
    case sleepNotifications

    /// 返回无法注册睡眠通知的原因，供菜单栏提示。
    var errorDescription: String? { "无法接收睡眠唤醒通知，电源管理未启用。" }
}
