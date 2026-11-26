# MagCharge 开发规范

- 使用 Swift Package Manager 和 SwiftUI，最低版本为 macOS 15，仅支持 Apple 芯片。
- 充电策略应独立于硬件读写，核心行为使用 XCTest 验证。
- 后台助手控制固定的 SMC 操作。应用界面保持非特权运行。
- 验证时默认使用模拟或只读硬件探测。真实电源状态和灯色需另行记录。
- 版本范围与验证记录放在 v-docs。
