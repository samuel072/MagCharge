# MagCharge

为本机 MacBook Pro（Apple M1 Max，MacBookPro18,2，macOS 15.8.3）构建的菜单栏充电管理工具。

- 菜单栏左键打开快捷面板，右键切换一键充满。齿轮打开独立主窗口。
- 支持 20%–100% 限充、航行、主动放电、五分钟过热保护、校准和 MagSafe 灯色管理。
- 主窗口包含实时统计、七天电量与温度历史、功率流、定时任务、操作历史与日志导出。
- 退出 App 时助手继续维持基础限值，并结束会话中的临时动作。使用「停用管理」归还 macOS 电源控制。

## 构建

需要本机 Xcode 和 Swift 6。打包脚本构建 arm64 应用与助手，嵌入应用图标和快捷指令元数据，并为本地开发签名。在项目目录运行以下命令生成 dist/MagCharge.app。

~~~bash
./scripts/build-app.sh
~~~

首次安装或应用更新后，在面板点「安装或更新助手」。在单独打开的终端输入 macOS 管理员密码，安装完成后点「重新连接」。应用窗口以普通权限运行。也可以直接在终端安装指定构建。

~~~bash
sudo ./scripts/install-helper.sh dist/MagCharge.app
~~~

先退出 AlDente 等同类工具，再点击「启用管理」。从设置页可打开卸载程序，终端替代入口为 sudo ./scripts/uninstall-helper.sh。

## Mock 调试

~~~bash
open -n dist/MagCharge.app --args --mock --window
dist/MagCharge.app/Contents/MacOS/MagCharge --capture-mock dist/screenshots
~~~

仪表盘、热保护和校准页面可调整模拟电量、温度、适配器连接状态，或快进 5 分钟、1 小时。菜单栏、窗口和截图均标记 Mock。

## 真机验收

在充电前先用 pmset -g batt 查看供电状态。每个场景都记录电量、适配器供电与电池充电状态。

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
