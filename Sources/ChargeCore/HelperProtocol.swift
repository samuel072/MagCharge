import Foundation

/// 仅向经过身份验证的客户端开放读取状态、配置策略及一次性充电操作。
@objc public protocol ChargeHelperProtocol {
    /// 返回助手最近确认的状态。
    func status(withReply reply: @escaping (Data) -> Void)
    /// 接收经过助手端二次校验的充电设置。
    func configure(settings: Data, enabled: Bool, withReply reply: @escaping (Data) -> Void)
    /// 开始或取消当前一次性操作，空值表示取消。
    func runOperation(_ operation: String?, withReply reply: @escaping (Data) -> Void)
    /// 切换系统的低电量模式，失败时返回系统错误。
    func setLowPowerMode(_ enabled: Bool, withReply reply: @escaping (String?) -> Void)
}

/// App 与助手共同使用的 Mach 服务名和签名标识。
public enum ChargeHelperIdentity {
    public static let machService = "com.huang.MagCharge.helper"
    public static let app = "com.huang.MagCharge"
}

/// 临时充电操作的启动条件。
public enum ChargeOperationError: LocalizedError {
    case lowBattery

    /// 返回可直接展示给用户的启动拒绝原因。
    public var errorDescription: String? { "电量低于 15%，请先充电再开始校准。" }
}
