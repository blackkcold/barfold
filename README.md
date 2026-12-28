<p align="center">
  <img src="docs/images/app-icon.png" width="120" alt="BarFold">
</p>

<h1 align="center">BarFold</h1>

<p align="center">
  隐藏和展开 macOS 菜单栏图标，核心折叠零权限。<br>
  <sub>Mac menu bar icon hider and organizer — no Accessibility permission needed for core folding.</sub>
</p>

<p align="center">
  <a href="https://github.com/blackkcold/barfold/releases"><img src="https://img.shields.io/github/v/release/blackkcold/barfold?include_prereleases" alt="Release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/core%20permissions-zero-2ea44f" alt="Core: zero permissions">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MITNC--1.0-blue" alt="MITNC-1.0"></a>
  <a href="https://github.com/blackkcold/barfold/stargazers"><img src="https://img.shields.io/github/stars/blackkcold/barfold?style=social" alt="Stars"></a>
</p>

<p align="center">
  <a href="https://github.com/blackkcold/barfold/releases/latest">下载 / Download for Apple Silicon</a> · <a href="#安装">安装 / Install</a> · <a href="#cli">CLI / Agent</a>
</p>

<p align="center">
  <img src="docs/images/onboarding.png" width="560" alt="BarFold 首启引导">
</p>

## 它做什么

BarFold 在菜单栏放一根分隔符和一个箭头。收起时把分隔符撑到屏幕外，左侧图标被推出可视区；展开时恢复。折叠、悬停、热键、登录启动全程不申请辅助功能、屏幕录制、输入监控或通知权限。只有可选的「菜单栏图标管理」和「刘海下方面板」会在你主动开启时请求辅助功能。

## 使用场景 / Use cases

- **菜单栏拥挤：** 点击箭头、悬停或热键收起/展开图标；需要时再显示，不需要授予核心折叠辅助功能、屏幕录制或输入监控权限。
- **MacBook 刘海与多显示器：** 可选刘海下方隐藏图标面板与拖拽换组需要辅助功能，默认不主动请求；受限图标会明确标注。
- **脚本与 Agent：** 本地 CLI 提供 JSON 状态、折叠切换与诊断；已有应用打开时可从 [CLI](#cli) 先读状态，再按需要操作。无公网 TCP 服务。

Hide menu bar icons on demand with a click, hover or hotkey. Optional notch-panel browsing and icon reordering require Accessibility permission. The [local JSON CLI](#cli) can read status (`status --json`) without changing the layout. Requires macOS 14+; the distributed build is Apple Silicon (`arm64`). Core folding is not supported on macOS 27+.

## 功能

- **一键收起/展开**：点击箭头；右键打开菜单。
- **悬停展开**：停在菜单栏空白处 0.25s（可调）。
- **全局热键**：`⌃⌥H`，可录制修改。
- **自动收回**：离开后 0.6s（可调）；菜单打开时顺延。
- **多显示器/刘海**：按最宽屏计算，屏幕变化先归零再重算。
- **登录启动**：`SMAppService` 优先，`LaunchAgent` 兜底。
- **原生设置窗 + 引导 + 折叠演示**。
- **失败兜底**：引擎异常、退出、睡眠先展开。
- **菜单栏图标管理**（可选辅助功能）：按 App 列出图标，两组拖拽即可换组或排序，支持多选、撤销与容量提示；新图标只在箭头菜单提示，点一次才移动，不会自动接管鼠标。
- **刘海下方面板（可选）**：折叠态用箭头菜单的「显示隐藏图标」或独立的浮窗快捷键打开；普通展开（悬停、点击箭头、折叠热键）也会自动展示面板。面板以紧凑多行网格浏览隐藏图标：在折叠态打开时会自动读取一次隐藏组，读取在折叠态完成、不展开菜单栏；缓存过期仍显示但锁定。点击图标只在需要时临时展开，并尝试打开该图标的真实菜单/弹窗；受限项会明确标注。自动关闭确认依赖目标公开可关联的 AX 菜单关系；无法确认时保留展开并手动恢复。默认关闭，读取图标需要辅助功能。
- **CLI/Agent 接口**：Unix socket + JSON Lines。

## 截图

| 通用 | 交互 |
| --- | --- |
| <img src="docs/images/settings-general.png" width="360"> | <img src="docs/images/settings-interaction.png" width="360"> |

| 诊断 | 关于 |
| --- | --- |
| <img src="docs/images/settings-diagnostics.png" width="360"> | <img src="docs/images/settings-about.png" width="360"> |

## 安装

从 [最新正式发布 / Latest stable release](https://github.com/blackkcold/barfold/releases/latest) 下载 `BarFold-<version>.zip`，解压后把 `BarFold.app` 拖到 `/Applications`。

首次打开需要右键 → 打开（或“仍要打开”）：BarFold 使用固定自签身份分发，未做 Apple 公证。

从源码构建：

```bash
scripts/build.sh --debug --adhoc
open "release/$(cat version.txt)/BarFold.app"
```

## 使用

- **点击箭头**：收起 / 展开。
- **悬停**：停在菜单栏右侧空白处，图标自动回来。
- **`⌃⌥H`**：全局切换。
- **⌘ 拖拽**：调整图标顺序；拖到箭头左侧即隐藏。
- **右键箭头**：设置、安全模式、显示隐藏图标（折叠态浏览）、检查更新、退出。若上一个图标动作的原生界面尚未确认关闭，菜单会额外显示「确认原生界面已关闭」，用它清除保护状态，不会重发动作、也不会自动折叠。
- **折叠态隐藏图标**：在设置「菜单栏」开启面板后，右键箭头选「显示隐藏图标」，或按单独的浮窗快捷键；点图标才短暂展开并尝试打开其真实菜单。

> 新安装的 App 图标会出现在箭头左侧，这是 macOS 的排序规则；点一下箭头就能看到。

## CLI

```bash
barfold status --json
barfold collapse
barfold wait collapsed --timeout 2000
barfold probe --json
barfold doctor
barfold settings open
barfold settings get --json
```

`settings get --json` 读取设置。`settings set panelSyntheticRightClickEnabled=true` 可显式开启面板右键中继（默认关闭），但不会让 CLI 获得代发鼠标事件的能力。

CLI 位于 `BarFold.app/Contents/Helpers/barfold`。如果已将应用拖入 `/Applications` 并启动，可直接运行 `"/Applications/BarFold.app/Contents/Helpers/barfold" status --json` 做只读验证。退出码：`0` 成功、`2` 用法、`3` 未运行、`4` 应用错误、`5` 超时。

`--timeout` 接受正数毫秒值。`wait` 同时检查折叠状态和 `layoutSettled`；`wait`、`panel activate`、`items move` 和 `items undo` 的首次请求和后续轮询共用时限。超时只表示 CLI 停止等待，不会撤销已经发出的操作，请勿自动重发。`panel activate` 的 `sent` / `maybeSent` 不是菜单已打开的证明。

## 权限

**核心功能零 TCC 权限**：折叠、悬停、热键、自动收回、多屏、登录启动都不需要任何授权。设置与日志在 `~/Library/Application Support/BarFold/`；控制 socket 为 `0600` 并校验 peer UID；不监听 TCP。只有配置 Sparkle feed 与 EdDSA 公钥后才会联网检查更新。

**可选的图标管理需要辅助功能**：设置里的「菜单栏」页要按 App 列出图标并在设置内拖动排序，必须读取其他进程的 Accessibility 树；macOS 26 不允许写入菜单栏项的 `AXPosition`，移动只能通过合成 `⌘`-拖拽完成。未授权时该页面给出明确降级说明，核心折叠功能不受影响；启动时不会弹出授权请求。

**可选的刘海下方面板**：开启后使用同一辅助功能权限读取隐藏组图标；面板只读扫描，不写布局、不移动图标、不申请屏幕录制。未授权时面板只显示权限说明、不列图标，核心折叠不受影响。打开目标原生界面优先是一次性 AX 动作；已发出但无法确认时保留展开并提供手动恢复，不会重复发送。自动恢复折叠只在目标公开可关联、且动作前没有已打开菜单的 AXMenu 关系时生效；否则会明确给出观察不可用原因并保留手动恢复。面板在折叠态用菜单或独立快捷键进入，普通展开（悬停、点击箭头、折叠热键）也会自动展示，并在折叠态自动读取一次隐藏组。

**面板右键中继**（独立开关，默认关闭）：优先使用应用的 `AXShowMenu`。没有原生菜单动作时，开启中继可让一次完整的面板物理右键尝试打开真实菜单。目标须在展开后可见、与分隔符同屏，且图标和窗口命中一致。中继会移动指针，按位置发送一对右键事件，不搬动图标、不补发。系统不锁定接收窗口，布局突变仍可能误点。详见[权限、限制与关闭方法](docs/panel-right-click.md)。

## 诊断事件语义

- `panel_attempt` 是一次进入尝试的结果；`panel_unavailable` 是同一请求不可用的原因。两者不是两次用户请求。
- `panel_activation_refused` 表示动作没有执行；`panel_activation_end` 表示已经开始的图标动作交接结束。两者生命周期不同，不能简单相加为两次请求，也不应跨生命周期去重。
- `panel_activation_timeout` 是发送前的配置预算标记（`reason=configuredBudget`），不代表动作超时、失败或已发送。真实的 AX 结果由后续事件说明。
- CLI、Control-click、键盘、VoiceOver 和「重试该项」只可使用目标提供的菜单动作，不会模拟右键。所有来源都不会用左键替代右键，也不会在面板内绘制菜单。无法确认菜单是否已关闭时保持展开、不自动重发。

## 环境与限制

- macOS 14+；当前发布为 Apple Silicon (`arm64`)。
- macOS 26.x 使用已验证的 LengthSpacer 引擎；**macOS 27+ 暂不支持折叠**，应用会保持展开并明确提示。
- 与 iBar / Hidden Bar / Ice / Bartender 等折叠工具互斥；请只保留一个。
- v1 不做常驻聚合浮窗、始终隐藏区、图标间距/顺序。v0.3 起提供可选的刘海下方面板（需辅助功能，默认关闭）；v0.5.0 起可在折叠态独立打开，点击图标才按需短暂展开。右键中继有独立开关（`barfold.panelSyntheticRightClickEnabled`，默认关闭）。
- **面板一次只保护一个未确认的原生界面**：上一个图标的原生界面未确认关闭时，打开其他图标（以及重试未确认项）会被拒绝，需先在面板页脚、箭头菜单「确认原生界面已关闭」或折叠菜单栏清除保护。同时打开多个原生界面暂不可用，这是有意的安全取舍：单一 hold 状态不会因第二个动作被覆盖而丢失保护。

## 开发

隔离 CLI 自动化（Python 3.9+）：运行真实命令行程序，通过独立的 `BARFOLD_SUPPORT_DIR` 与本地测试端通信，不启动桌面应用，不移动图标。测试覆盖请求、响应、退出码和时限，不验证真实菜单或更新链。

```bash
swift build -c debug --product barfoldctl
python3 scripts/test-cli.py .build/debug/barfoldctl
```

桌面集成验证须单独安排：`scripts/e2e.sh` 会退出已有实例、启动测试应用并改变菜单栏折叠状态。

```bash
swift test
scripts/build.sh --debug --adhoc
scripts/e2e.sh
scripts/signing-check.sh --adhoc
```

固定身份与发版：`docs/signing.md`、`docs/release.md`。项目不变量：`AGENTS.md`。方案与 M0 实测：`docs/plans/2026-11-24-barfold-v1.md`。

## License

[MITNC-1.0](LICENSE) (`LicenseRef-MITNC-1.0`) applies to original BarFold material that its copyright holder may relicense. It is an MIT-style source-available license excluding Anthropic, not an OSI-approved open-source license. Prior copies and published releases obtained under MIT retain their existing grants. Sparkle and any other third-party dependencies and reference materials remain under their own licenses.

自有且有权重新授权的源码采用 MITNC-1.0 源码公开许可（排除 Anthropic），非 OSI 认可的开源许可证；此前按 MIT 发布的副本与旧版本授权不变，第三方依赖、参考材料仍适用各自许可证。
