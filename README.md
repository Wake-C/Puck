<p align="center">
  <img src="web/hotkey.png" width="84" height="84" alt="Puck 图标">
</p>

<h1 align="center">Puck</h1>

<p align="center"><strong>macOS 空格按住应用切换器，单敲空格照常输入</strong></p>

<p align="center">
  中文 · <a href="README.en.md">English</a> · <a href="https://wake-c.github.io/zh/projects/puck/">项目主页</a>
</p>

<p align="center">
  <a href="https://github.com/Wake-C/Puck/releases/latest"><img src="https://img.shields.io/badge/release-v0.1.11-a44a31?style=flat-square" alt="Release v0.1.11"></a>
  <img src="https://img.shields.io/badge/platform-macOS%20Apple%20Silicon-322d29?style=flat-square" alt="macOS Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-71665d?style=flat-square" alt="MIT License"></a>
</p>

<p align="center">
  <img src="docs/images/zh-puck-ui.png" width="760" alt="Puck 设置窗口：启用快捷键和登录时启动开关、Brave Browser / Cursor / Google Chrome / Ghostty 四条空格快捷键绑定，以及默认的 200 ms 按住延迟和打字保护设置">
  <br>
  <sub>界面示意，当前版本应用内界面为英文</sub>
</p>

## 功能

- **按住切换**：按住空格达到延迟后点按字母或数字键，打开或切到对应应用
- **连切不断**：按住空格不放可连续切多个应用，长按触发键不会重复启动
- **单敲回放**：单敲空格或未满延迟提前按键时，按普通空格和文字原样输入
- **打字保护**：打字后默认 200 ms 内按空格仍作普通输入，减少快速输入误触
- **系统键直通**：`Command` 和 `Control` 组合键直接放行，不触发打字保护
- **仅需辅助功能**：无需屏幕录制，不解码或记录输入内容，配置只存本地

## 安装

从 [Releases](https://github.com/Wake-C/Puck/releases/latest) 下载 DMG，拖到「应用程序」文件夹。本机已有 Puck 时先退出再替换，避免同时运行两份。

安装包使用自签名证书，尚未通过 Apple 公证。首次打开如果被阻止，确认来源后在 **系统设置 → 隐私与安全性** 点击 **仍要打开**。

1. 从菜单栏图标打开设置（`Open settings`），点击 **Add shortcut**。
2. 按下美式键盘物理键位上的字母或数字键（`A` 到 `Z` 或 `0` 到 `9`），用 **Choose app…** 选择 `.app` 后保存。
3. 打开 **Enable shortcuts**，授予辅助功能权限（macOS 27 上位于「设备控制与数据访问」）。

打开 **Launch at login**（需 macOS 13 及以上，基于 `SMAppService`）可在登录时自动启动到菜单栏。如果检测到 SpaceLauncher（`name.guoc.SpaceLauncher`）正在运行，Puck 会提示先退出它再接管空格。

<details>
<summary><strong>输入保护与按键手感</strong></summary>

<br>

在 **Keyboard feel** 中可调整两个时间参数，范围都是 `0` 到 `2000` 毫秒，默认都是 `200` 毫秒：

- **Hold delay**：按住空格多久后进入快捷键状态。达到延迟后只要不松开空格，随时都可以按应用键；松开空格后立即再按，只需要正常的按住延迟。
- **Typing protection**：刚打完字时多久以内按下的空格仍按普通输入处理。

`gesture.h` 和 `input_darwin.m` 把空格按住周期、已吞掉的触发键归属和普通打字历史分开记录。`Shift` 和 `Option` 仍计入普通输入；松开 `Command` 或 `Control` 后产生的普通连击键也会计入打字保护。遇到事件监听超时或安全输入（`IsSecureEventInputEnabled`）时，Puck 会丢弃待回放空格、清理残留快捷键释放事件，并保留已有的打字保护时间。异步打开应用带单调递增的激活票据，后续有新快捷键、普通输入、鼠标点击或停止监听时，较晚完成的回调不会抢走前台焦点。

快捷键按物理键位识别，不受当前输入法影响。配置保存在 `~/Library/Application Support/Puck/` 下的 `mappings.json`、`shortcuts.json` 和 `timing.json`，文件权限为 `0600`。

</details>

<details>
<summary><strong>从源码构建与测试</strong></summary>

<br>

仓库使用 Go（`github.com/egoist/mygo`）、Objective-C/C 原生输入层和内嵌 `web/` 设置界面。

编译可执行文件（不签名、不安装）：

```sh
go build -trimpath -o build/Puck .
```

打包并安装到 `~/Applications/Puck.app`（可用 `PUCK_INSTALL_PATH` 修改路径）：

```sh
security find-identity -v -p codesigning
# 将选定证书的大写 40 位 SHA-1 写入 packaging/signing.sha1
make build
```

`packaging/build.sh` 要求固定签名身份并拒绝 ad-hoc 签名，以便升级时保留辅助功能授权和 designated requirement。

| 命令 | 说明 |
| --- | --- |
| `make test-gesture` | 运行可移植 C 识别器回归和对抗用例 |
| `make verify-gesture` | 用 CBMC 6.11.0 验证 `gesture.h` 的有界契约与变异见证 |
| `make test-native` | 在 macOS 上运行回调、焦点和选应用面板测试（系统服务由桩替代） |
| `make test` | 在 macOS 上运行识别器、原生边界和 Go 测试 |
| `python3 tests/correct_history.py` | 验证当前测试能抓出历史修复前回归（加 `--native` 跑原生用例） |
| `make test-e2e` | 在已授权的 macOS 桌面上验证合成 Quartz 投递与真实前台切换 |

完整行为契约见 [INPUT_CONTRACT.md](INPUT_CONTRACT.md)，形式化验证边界见 [tests/formal/README.md](tests/formal/README.md)。

</details>

## 许可

[MIT](LICENSE)
