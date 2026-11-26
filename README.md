<img src="web/hotkey.png" width="64" height="64" alt="Puck 应用图标">

# Puck

在 macOS 上，按住空格再按一个自定义键，就能打开应用。应用已经在运行时，Puck 会把它切到前台。单敲空格仍然输入空格。

比如把 <kbd>B</kbd> 绑定到 Brave、<kbd>G</kbd> 绑定到 Chrome。按住空格不放，先按 <kbd>B</kbd> 打开 Brave，再按 <kbd>G</kbd> 切到 Chrome。

**[下载安装包](https://github.com/Wake-C/Puck/releases/latest)** · [设置快捷键](#设置快捷键)

<sub>macOS · Apple Silicon</sub>

## 安装

打开下载的 DMG，将 Puck 拖到应用程序文件夹。已有 Puck 时，请先退出并替换原有的应用，避免同时运行两份。

安装包使用自签名证书，尚未通过 Apple 公证。如果首次打开被阻止，确认信任下载来源后，可在 **系统设置 → 隐私与安全性** 中选择 **仍要打开**。

## 设置快捷键

1. 从菜单栏打开 Puck 设置，点击 **Add shortcut**，输入一个字母或数字，用 **Choose app…** 选择应用并保存。已有的快捷键可以编辑或删除。
2. 打开 **Enable shortcuts**，按系统提示授予辅助功能权限。Puck 不需要屏幕录制权限，也不记录输入的文字。

## 调整按键手感

在 **Keyboard feel** 中可以分别调整两个时间，默认都是 200 毫秒：

- **Hold delay**：按住空格多久后可以触发快捷键。达到这个时间后，只要不松开空格，晚一点按映射键也可以。
- **Typing protection**：刚打完字时，多久以内按下的空格仍按普通输入处理，避免快速打字时误切应用。

Puck 会记住快捷键和启用状态。打开 **Launch at login**，下次登录 Mac 时会自动启动。
