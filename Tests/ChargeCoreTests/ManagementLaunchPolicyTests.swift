import ChargeCore
import XCTest

/// Verifies startup management activation conditions.
final class ManagementLaunchPolicyTests: XCTestCase {
    /// An inactive supported helper should be enabled once at app launch.
    func testEnablesInactiveSupportedHelperOnLaunch() {
        XCTAssertTrue(ManagementLaunchPolicy.shouldEnable(statusActive: false, protocolVersion: 2,
                                                          activationRequested: false))
    }

    /// Active, legacy, and already-requested states must not start another activation.
    func testSkipsActivationWhenAlreadyActiveUnsupportedOrRequested() {
        XCTAssertFalse(ManagementLaunchPolicy.shouldEnable(statusActive: true, protocolVersion: 2,
                                                           activationRequested: false))
        XCTAssertFalse(ManagementLaunchPolicy.shouldEnable(statusActive: false, protocolVersion: 1,
                                                           activationRequested: false))
        XCTAssertFalse(ManagementLaunchPolicy.shouldEnable(statusActive: false, protocolVersion: 2,
                                                           activationRequested: true))
    }
}
