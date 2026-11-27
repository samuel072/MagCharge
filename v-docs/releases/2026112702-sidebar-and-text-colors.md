# 2026112702 侧栏焦点与文字色交付

- 实施日期为 2026-11-27。主页面通过鼠标切换时清除旧侧栏按钮的键盘焦点，Tab 导航保留焦点状态。侧栏选中色、辅助文字、按钮字重及危险操作红色与原型值一致。
- `swift test` 在 macOS 15.8.3 / Apple Silicon 上通过 50 项 XCTest。
- 在模拟应用中验证 Tab 聚焦和空格选择侧栏页面、鼠标切页后的焦点状态，以及通用设置页、辅助说明文字和按钮渲染。
- `./scripts/build-app.sh` 的 arm64 Release 构建完成。签名产物位于 `dist/2026112702/MagCharge.app`，`codesign --verify --deep --strict` 通过。
- 验收使用 Mock 电池和助手状态。真实设备行为未涉及。回退时可使用 `dist/2026112701/MagCharge.app`。
