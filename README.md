# SlimBar

一个只管菜单栏图标的 macOS 26 小工具。用原生图标收起、展开和排序，按供电和 Wi-Fi 连接状态显示系统控制项。无需录屏、辅助功能或定位权限，没有第三方依赖。

## 下载与安装

[下载最新版 SlimBar.zip](https://github.com/6zc/SlimBar/releases/latest/download/SlimBar.zip) · [版本说明与 SHA-256 校验值](https://github.com/6zc/SlimBar/releases/latest)

适用于运行 macOS 26 的 Apple 芯片和 Intel Mac。先退出其他菜单栏管理器或旧版 SlimBar。解压后把 `SlimBar.app` 拖到“应用程序”，双击启动。要在登录时启动，可将它加入“系统设置 → 通用 → 登录项与扩展”。

发布包使用 ad hoc 本地签名，未经 Apple 公证。首次打开时 macOS 可能提示无法验证开发者，请先核对来源和校验值，参阅 [Apple 的安全打开说明](https://support.apple.com/zh-cn/102445)。

## 在 Mac 上构建

需要 macOS 26 和包含 macOS 26 或更新 SDK 的 Xcode 命令行工具。

```sh
git clone https://github.com/6zc/SlimBar.git
cd SlimBar
make install
open "$HOME/Applications/SlimBar.app"
```

也可以用 `make run` 直接运行本机构建。执行 `make release` 会生成双架构发布包 `.build/SlimBar.zip` 和校验文件 `.build/SlimBar.zip.sha256`。

## 使用

- 三点图标的颜色跟随菜单栏自动切换。左键点击可展开或收起，默认 8 秒后自动收起，停留在菜单栏、按住 ⌘ 或打开设置时暂停。
- 展开后按住 ⌘ 拖动图标，把常用图标和三点图标放在靠近时钟的一侧。顺序由 macOS 记忆。
- 右键点三点图标打开设置。找不到图标时，重新打开运行中的 SlimBar.app 也能进入设置。
- 正常退出会恢复电池和 Wi-Fi 原有的显示设置和位置。切换到“交给系统管理”可单独释放一项。

默认情况下，电池和 Wi-Fi 独立切换位置。**点三点展开后，两项都能看到，点击即可使用系统原生菜单。**

| 系统图标 | 常驻菜单栏 | 收起到隐藏区 |
| --- | --- | --- |
| 电池 | 电池供电 | 接入外部电源，包括充满或暂停充电 |
| Wi-Fi | 未连接或已关闭 | 已连上无线网络，即使同时使用 VPN 或以太网 |

两项都可独立选择反向规则、始终显示、始终隐藏或交给系统管理。选择“始终隐藏”时，展开也不会显示该图标。Wi-Fi 判断的是无线链路，未检测互联网是否可达，也不读取网络名称。

## 工作方式与边界

- 仅在收起时使用 AppKit 占位项，展开时不占空间。不截屏、不模拟点击、不改全局图标间距。部分系统项目不可移动。刘海屏展开后仍受物理宽度限制，菜单栏过满时最左侧项目可能放不下。
- 由 IOKit 和 SystemConfiguration 通知触发刷新，唤醒后重新读取。电池和 Wi-Fi 仍由系统绘制，保留原生菜单。
- 原生图标规则依赖 macOS 26 控制中心未公开的偏好格式，只在 macOS 26 且格式可识别时修改。不会重启控制中心。异常退出后可重开并正常退出，也可以在“系统设置 → 菜单栏”手动恢复。
- 折叠图标可以为 iPhone 实时活动留出菜单栏空间。实时活动胶囊内部的文字和图案由系统与来源 App 渲染，SlimBar 无法调整其内部布局。
