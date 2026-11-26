import ChargeCore
import Foundation
import IOKit
import SMCBridge

/// 将已知 Apple Silicon SMC 键适配为充电控制器的固定硬件操作。
final class SMCHardware: ChargeHardware {
    private let connection: io_connect_t
    private let keys: Keys

    /// 保存当前固件识别出的充电、适配器与灯色控制能力。
    private struct Keys {
        let charge: [String]
        let adapter: AdapterControl
        let led: Bool
    }

    /// 打开 SMC 并只读检查能力。探测失败时关闭连接，不继续尝试写入。
    init() throws {
        var handle: io_connect_t = 0
        let result = mag_smc_open(&handle)
        guard result == KERN_SUCCESS else { throw HardwareError.smc("AppleSMC", result) }
        do {
            keys = try Self.detectKeys(handle)
        } catch {
            IOServiceClose(handle)
            throw error
        }
        connection = handle
    }

    /// 对象释放时关闭与 AppleSMC 的连接，避免遗留未使用的内核句柄。
    deinit { IOServiceClose(connection) }

    /// 输出已匹配的硬件控制能力，不改变当前充电状态。
    var capabilities: String {
        let mode = managesFirmwareLimit ? "firmware (bfF0, bfD0, bfE0)" : keys.charge.joined(separator: ", ")
        return "Charge: \(mode); adapter: \(keys.adapter.key); MagSafe LED control: \(keys.led ? "available" : "unavailable")"
    }

    /// 以三个固件限充键均可用作为采用固件区间控制的条件。
    var managesFirmwareLimit: Bool { keys.charge.isEmpty }

    /// 修改上下限前先停用旧区间，两个限值写入成功后重新启用，并核对读回值。
    func setFirmwareLimit(_ limit: FirmwareLimit?) throws {
        guard managesFirmwareLimit else { throw HardwareError.unsupported("固件限充") }
        let active = try Self.read(connection, "bfF0", size: 1)
        guard let limit else {
            try write("bfF0", [0])
            return
        }
        let upper = FirmwareLimit.encode(limit.upper)
        let lower = FirmwareLimit.encode(limit.lower)
        let currentUpper = try Self.read(connection, "bfD0", size: 4)
        let currentLower = try Self.read(connection, "bfE0", size: 4)
        if active == [2], currentUpper == upper, currentLower == lower { return }

        try write("bfF0", [0])
        try write("bfD0", upper)
        try write("bfE0", lower)
        try write("bfF0", [2])
    }

    /// 表示固件是否提供 MagSafe 灯色控制键。
    var supportsLED: Bool { keys.led }

    /// 合并 SMC 检出的物理插线与 macOS 检出的实际供电、充电和温度。
    func sample() throws -> BatterySample {
        let external = try Self.read(connection, "AC-W", size: 1)[0]
        let current = try BatteryObservation.read()
        // 系统可能继续报告电源线已连接。以适配器控制键的读回值确认供电路径是否已断开。
        let adapterValue = try? Self.read(connection, keys.adapter.key, size: 1).first
        let adapterDisabled = adapterValue == keys.adapter.value(enabled: false)
        return BatterySample(
            current.percent, pluggedIn: Int8(bitPattern: external) > 0 || current.pluggedIn,
            usingAdapter: current.usingAdapter && !adapterDisabled, isCharging: current.isCharging,
            temperatureCelsius: current.temperatureCelsius, batteryCurrentAmps: current.batteryCurrentAmps
        )
    }

    /// 对旧式控制路径写入并核对停充键。双键路径即使一个写入失败也尝试另一个。
    func setCharging(_ enabled: Bool) throws {
        if keys.charge == ["CHTE"] {
            try write("CHTE", [enabled ? 0 : 1, 0, 0, 0])
        } else {
            var firstError: Error?
            for key in keys.charge {
                do { try write(key, [enabled ? 0 : 2]) }
                catch { if firstError == nil { firstError = error } }
            }
            if let firstError { throw firstError }
        }
    }

    /// 设置适配器供电路径。允许读回值在短时间内逐步更新。
    func setAdapter(_ enabled: Bool) throws {
        try write(keys.adapter.key, [keys.adapter.value(enabled: enabled)], readbackAttempts: 8)
    }

    /// 按确认的状态选择灯色，或把灯色交还固件。
    func setLight(_ light: MagSafeLight) throws {
        guard supportsLED else { return }
        try write("ACLC", [light.rawValue], verify: false)
    }

    /// 优先识别固件区间控制，再检查旧式直接停充键及兼容的适配器控制键。
    private static func detectKeys(_ connection: io_connect_t) throws -> Keys {
        _ = try read(connection, "AC-W", size: 1)
        let charge: [String]
        if canRead(connection, "bfF0", size: 1),
           canRead(connection, "bfD0", size: 4), canRead(connection, "bfE0", size: 4) {
            charge = []
        } else if canRead(connection, "CH0B", size: 1), canRead(connection, "CH0C", size: 1) {
            charge = ["CH0B", "CH0C"]
        } else if canRead(connection, "CHTE", size: 4) {
            charge = ["CHTE"]
        } else {
            throw HardwareError.unsupported("充电限制")
        }
        guard let adapter = AdapterControl.select(firmwareLimit: charge.isEmpty, canRead: { canRead(connection, $0, size: 1) }) else {
            throw HardwareError.unsupported("主动放电")
        }
        return Keys(charge: charge, adapter: adapter, led: canRead(connection, "ACLC", size: 1))
    }

    /// 试读指定宽度的键。宽度错误或系统拒绝访问视为不支持。
    private static func canRead(_ connection: io_connect_t, _ key: String, size: Int) -> Bool {
        (try? read(connection, key, size: size)) != nil
    }

    /// 按固定宽度读取已知 SMC 键并检查内核返回状态。
    private static func read(_ connection: io_connect_t, _ key: String, size: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: size)
        let status = mag_smc_read(connection, number(key), &bytes, UInt32(size))
        guard status == KERN_SUCCESS else { throw HardwareError.smc(key, status) }
        return bytes
    }

    /// 跳过已经符合目标的值。电源写入通过读回确认，灯色允许使用异步反馈。
    private func write(_ key: String, _ bytes: [UInt8], verify: Bool = true, readbackAttempts: Int = 1) throws {
        let current = try Self.read(connection, key, size: bytes.count)
        if current == bytes || (key == "ACLC" && bytes == [3] && current == [2]) { return }
        let status = mag_smc_write(connection, Self.number(key), bytes, UInt32(bytes.count))
        guard status == KERN_SUCCESS else { throw HardwareError.smc(key, status) }
        guard verify else { return }
        for attempt in 0..<readbackAttempts {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.025) }
            if try Self.read(connection, key, size: bytes.count) == bytes { return }
        }
        throw HardwareError.readback(key)
    }

    /// 把四字符 SMC 键转换为内核接口使用的数值标识。
    private static func number(_ key: String) -> UInt32 {
        key.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}

/// 描述固件能力缺失、访问拒绝或写入结果无法读回。
private enum HardwareError: LocalizedError {
    case smc(String, kern_return_t)
    case readback(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case let .smc(key, status):
            "SMC \(key) 访问失败（\(String(format: "0x%08x", UInt32(bitPattern: status)))）。"
        case let .readback(key):
            "SMC \(key) 的写入未通过回读。"
        case let .unsupported(feature):
            "当前固件不支持\(feature)所需的 SMC 键。"
        }
    }
}
