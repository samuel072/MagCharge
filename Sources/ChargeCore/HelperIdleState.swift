import Foundation

/// 记录已通过认证的客户端和空闲退出期限。
public struct HelperIdleState {
    private static let idleDelay: Duration = .seconds(10)
    private var clients = Set<UUID>()
    private var idleSince: ContinuousClock.Instant

    /// 以服务启动的单调时钟读数作为最初的空闲起点。
    public init(now: ContinuousClock.Instant) {
        idleSince = now
    }

    /// 登记认证成功的客户端，连接存续期间保持助手运行。
    public mutating func connect(_ id: UUID) {
        clients.insert(id)
    }

    /// 最后一个已登记客户端断开后重新起算空闲时间。
    public mutating func disconnect(_ id: UUID, now: ContinuousClock.Instant) {
        if clients.remove(id) != nil, clients.isEmpty { idleSince = now }
    }

    /// 校验发起写入请求的连接仍然有效，防止在断开后继续接管电源。
    public func contains(_ id: UUID) -> Bool { clients.contains(id) }

    /// 仅在无客户端、无恢复标记且已达到空闲期限时允许正常退出。
    public func shouldExit(now: ContinuousClock.Instant, recoveryPending: Bool) -> Bool {
        clients.isEmpty && !recoveryPending && now >= idleSince + Self.idleDelay
    }
}
