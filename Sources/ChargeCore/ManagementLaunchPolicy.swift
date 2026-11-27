/// Determines whether an inactive manager should be enabled on this app launch.
public enum ManagementLaunchPolicy {
    /// Enables management once after the current app session receives a supported helper status.
    public static func shouldEnable(statusActive: Bool, protocolVersion: Int,
                                    activationRequested: Bool) -> Bool {
        !activationRequested && protocolVersion >= 2 && !statusActive
    }
}
