// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MagCharge",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "MagCharge", targets: ["MagCharge"]),
        .executable(name: "MagChargeHelper", targets: ["MagChargeHelper"])
    ],
    targets: [
        .target(name: "ChargeCore"),
        .target(name: "SMCBridge", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "MagCharge", dependencies: ["ChargeCore"]),
        .executableTarget(name: "MagChargeHelper", dependencies: ["ChargeCore", "SMCBridge"]),
        .testTarget(name: "ChargeCoreTests", dependencies: ["ChargeCore"])
    ],
    swiftLanguageModes: [.v5]
)
