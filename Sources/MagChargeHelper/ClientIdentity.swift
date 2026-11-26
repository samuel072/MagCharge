import ChargeCore
import Foundation
import Security
import SystemConfiguration

/// 验证 XPC 客户端与安装时批准的签名进程及当前控制台用户一致。
enum ClientIdentity {
    /// 获取当前活跃控制台用户的 UID，避免后台账户接管电源。
    static func consoleUser() -> uid_t? {
        var uid: uid_t = 0
        guard SCDynamicStoreCopyConsoleUser(nil, &uid, nil) != nil, uid >= 501 else { return nil }
        return uid
    }

    /// 对运行中的进程执行动态签名检查，并匹配由安装脚本写入的代码目录哈希。
    static func matches(pid: pid_t, cdHash: Data) -> Bool {
        var guest: SecCode?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess,
              let guest, SecCodeCheckValidity(guest, [], nil) == errSecSuccess else { return false }

        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopyStaticCode(guest, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
                == errSecSuccess,
              let fields = information as? [String: Any],
              fields[kSecCodeInfoIdentifier as String] as? String == ChargeHelperIdentity.app,
              let hash = fields[kSecCodeInfoUnique as String] as? Data else { return false }
        return hash == cdHash
    }

    /// 读取系统启动配置里的 20 字节代码目录哈希。
    static func expectedHash() -> Data? {
        let hex = ProcessInfo.processInfo.environment["MAGCHARGE_CLIENT_HASH"] ?? ""
        guard hex.utf8.count == 40, hex.unicodeScalars.allSatisfy({ "0123456789abcdef".unicodeScalars.contains($0) })
        else { return nil }
        let digits = Array(hex)
        return Data(stride(from: 0, to: digits.count, by: 2).compactMap {
            UInt8(String(digits[$0...$0 + 1]), radix: 16)
        })
    }
}
