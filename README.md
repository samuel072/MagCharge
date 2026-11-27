# MagCharge

MagCharge 是一款 macOS 菜单栏充电管理工具，可设置电池充电上限、控制充放电，并查看电池状态。

应用面向 Apple 芯片 Mac，最低系统版本为 macOS 15。项目的真机验收记录针对 MacBook Pro（M1 Max，MacBookPro18,2，macOS 15.8.3）。

## 从源码运行

需要带 Swift 6 工具链的 Xcode。打包脚本会构建并签名 arm64 应用和后台助手，并嵌入应用图标与快捷指令元数据。

~~~bash
git clone https://github.com/samuel072/MagCharge.git
cd MagCharge
./scripts/build-app.sh
open dist/MagCharge.app
~~~

启动前先退出 AlDente 等其他充电管理工具。首次启动时，MagCharge 会请求 macOS 管理员授权。助手安装后立即启动，应用连接后自动启用充电管理。若取消授权或安装失败，可在「通用 → 后台助手」重试，也可在此重新安装或卸载助手。应用界面以普通权限运行。[首次启动与授权说明](v-docs/releases/2026112703-onboarding-management.md)

## 日常使用

- 左键点击菜单栏图标打开快捷面板，右键打开「退出」菜单。点击快捷面板的齿轮，或在 MagCharge 中按 `⌘,` 打开设置。
- 在「充电」设置 20%–100% 的充电上限、航行区间、自动放电和过热保护。航行模式允许电量从充电上限自然回落，达到区间下限时恢复充电。
- 在「仪表板」查看实时电池状态、七天电量与温度历史，以及功率流。「计划」用于设置定时任务，「高级设置」提供校准、MagSafe 灯色、操作历史和日志导出。
- 在「外观」切换主题，在「弹出窗口」选择快捷面板显示的组件。
- 退出应用时，助手继续维持基础充电上限，临时充放电操作随会话结束。需要将充电控制交回 macOS 时，点击主窗口侧栏底部的电源按钮停用管理。

## 模拟调试

构建后可用 Mock 模式查看界面，或生成截图。

~~~bash
open -n dist/MagCharge.app --args --mock --window
dist/MagCharge.app/Contents/MacOS/MagCharge --capture-mock dist/screenshots
~~~

仪表板、过热保护和校准页面可调整模拟电量、温度和适配器连接状态，也可以快进 5 分钟或 1 小时。菜单栏、窗口和截图均带有 Mock 标记。

## 真机验收

在充电前先用 `pmset -g batt` 查看供电状态。每个场景都记录电量、适配器供电与电池充电状态。

1. 设置 80% 并接入适配器。观察电量到达上限后停充，核对适配器仍为供电源。
2. 开启 5% 航行区间，观察从 80% 自然回落时不补电，并在 75% 恢复。
3. 插电后手动放电到目标。核对仍物理插线、电池电流为负，以及抵达目标时适配器恢复供电。
4. 分别取消校准、退出 App、重开 App 和重启系统。核对临时放电与断言释放，以及基础上限恢复。
5. 检查睡眠唤醒、合盖和 MagSafe 实体灯色，单独记录完整校准循环。

~~~bash
dist/MagCharge.app/Contents/Helpers/MagChargeHelper --probe
dist/MagCharge.app/Contents/MacOS/MagCharge --statistics-check
pmset -g assertions
log show --last 10m --predicate 'subsystem == "com.huang.MagCharge.helper"'
~~~

本机固件限制和未验收项见 [0.3.0 验收记录](v-docs/releases/2026112507-local-acceptance.md)。
