/// 定义已验证的 Apple Silicon 适配器控制键及其命令值。
public struct AdapterControl {
    public let key: String

    /// 根据固件控制类型和键的可读性选择适配器控制方案。
    public static func select(firmwareLimit: Bool, canRead: (String) -> Bool) -> Self? {
        let candidates = firmwareLimit ? ["CHIE", "CH0I", "CH0J"] : ["CH0I", "CH0J", "CHIE"]
        return candidates.first(where: canRead).map { Self(key: $0) }
    }

    /// 返回连接或断开适配器供电路径所需的控制字节。
    public func value(enabled: Bool) -> UInt8 {
        enabled ? 0 : (key == "CHIE" ? 8 : 1)
    }
}
