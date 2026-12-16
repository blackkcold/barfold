# Changelog

## 0.5.0 — 待发布

### Fixed

- `barfold --version` 读取当前应用包或开发工作区的 `version.txt`，不再固定显示 `0.1.0`。
- `wait` 在状态和实际布局一致后才结束。展开时排除仍然过宽的分隔符；箭头可见性按屏幕范围判断，支持位于主屏左侧的显示器。
- CLI 的 `--timeout` 按毫秒计算。等待布局、面板动作和图标任务时，首次请求与后续轮询共享时限。无效值返回用法错误，超时返回 `5`，不会因继续收到分段数据而重新计时。
- CLI 拒绝不完整、超长或与请求不匹配的响应。`doctor` / `selftest` 缺少结论、面板动作或图标任务结果错配时不再报告成功。轮询收到应用错误会直接返回，不再反复请求直至超时。

### Changed

- 面板右键中继（默认关闭）改为按位置分发：仅对没有可用 `AXShowMenu`、展开后可见且重复命中一致的图标尝试一次。会移动指针，无法锁定接收窗口；真实菜单及多屏交互尚待真机验收。
- 隐藏组扫描补充完整性证据：`timedOutApps`、`failedApps`、`unreadableItems` 真正统计 extras 读取超时/失败、children 读取失败和 role/frame 不可读；children 失败不再退化成空数组。两次读取任一计数非零即判不完整，不生成快照。
- 两次读取的图标身份改为真实 AX 对象 `CFEqual`（同进程、同一元素引用），不再用 `String(CFHash)` 或槽位文本充当身份；同槽位替换会判 `identityChanged`。
- 原生界面观察改为纯状态机：基线已有菜单时明确返回 `unavailable(.baselineMenuPresent)`；接受 `linkedOpen(token)` 后，中间出现 candidate 或 AX children 暂时不可读不会清掉打开状态，可继续到达同 token 的 `linkedClosed`。
- 观察不可用原因进入面板提示与诊断 JSON（`surfaceObservation` 枚举），只记录枚举/计数，不含菜单内容。
- 点击图标后若目标尚未回到菜单栏，按 55ms 只读重试至 0.8s 预算；仍失败才提示未发送，不切换动作、不重试发送。
- 关闭「刘海下方面板」后，若交接仍待恢复，「恢复折叠」菜单项不再被 `panelEnabled` 挡住。
- 删除不可达的「确实没有隐藏图标」文案：空集仍不当作可信空证据，只显示「未读取到」与重试。
- `diagnosticJSON` 增加 `lastLoad`：扫描应用数、超时/失败/不可读计数、隐藏/离屏/刘海/重复计数、结构完整性与完整性、verdict；`surfaceObservation` 记录观察不可用原因枚举。
- 增加独立的 AX 发送屏障：校验、claim、完成三态；claim 前取消永久撤销，claim 后折叠保持阻塞直到 worker 返回；CLI `collapse`/`toggle` 在阻塞时返回 conflict。
- 菜单栏图标移动结束后的折叠恢复不再忽略屏障结果：被阻塞时任务报告冲突，而不是宣称成功。
- 设置「菜单栏」页与 README 更新为折叠态独立入口、首次读取、缓存锁定与实际限制；面板诊断只含布尔/计数/选屏原因/观察原因枚举，不含名称、标题、identifier、坐标或窗口 ID。
- 读取完成并折回后，按当前折叠态重新投影缓存行：每个图标恢复「短暂展开」标记与提示，不再看起来可直接打开；动作路径仍由实时折叠态决定。
- 跨屏拒绝的状态区改用短句 + 完整 tooltip，`targetOnAnotherDisplay` 不再把「重新读取」作为下一步；逐图标的悬停/辅助功能提示同步改为「保持展开后手动打开」。
- AX `PerformAction` 错误分级：只有元素失效、动作不支持、权限撤销等确定性错误记为未发送；超时/未知错误进入「已调用但未确认」观察路径，仍不重试、最多一次动作。
- 所有面板事件统一带 `sameDisplay`；新增 `panel_restore_refused`、`panel_keep_expanded`、`panel_activation_refused/targetExited`、`panel_unconfirmed` 原因码事件；`.unconfirmed` 不再显示为 `observing`。
- 删除已不可达的旧 `NotchPanel*` 控制器/模型/视图/诊断实现，以及 `setTimedOut`、`isFullyInside`、未接线的 `Context.menuBar`；`ScreenGeometry.primaryHeight` 标注为仅测试保护的未接线 helper。

### Known limitations

- 原生界面的自动关闭确认依赖目标 App 暴露可关联的 AXMenu 关系，且动作前基线没有已打开菜单；不满足时明确返回 unavailable 原因，只能手动恢复折叠，不会据此推断或伪装成功。
- 面板的键盘焦点、VoiceOver、浅/深色、降低透明度与提高对比度、权限撤销与多屏热插拔仍需真机 UI 验收。隔离 CLI 自动化不触发面板物理右键，不能证明第三方菜单可操作。

## 0.4.0 — 2026-12-03

### Changed

- 刘海面板改为紧凑多行网格：无滚动、无翻页、无大卡片；名称在悬停、键盘聚焦和 VoiceOver 时提供，空间不足时明确写出未显示数量。
- 点击面板图标改为激活真实状态项，由目标 App 自己打开真实菜单或弹窗；不再复制菜单、不再依赖目标在未打开时暴露菜单树。
- 图标身份改为 `bundle + 全局 frame + title/detail/identifier` 的唯一指纹解析：`AXIdentifier` 不再必需，缺少标识不再一律锁定；0/多候选仍失败关闭。
- 移除菜单栏新图标的自动移动：启动、App 启动通知和任何后台扫描都不再合成鼠标事件或接管光标。
- 新图标改为在箭头菜单显示「新图标（N 个未隐藏）」；点击「移入隐藏组（短暂接管鼠标）」才移动一次，结束后光标回到原位，失败给出可读原因。
- 拖拽几何改用全局 x，修复副屏上的图标被拖向主屏的问题。
- 新图标提示仍需连续两次扫描确认，只统计当前可见组，启动只播种基线。

### Fixed

- `autoHideNewItems` 默认 false 并忽略历史 true；`settings set autoHideNewItems=true` 返回「自动移动已移除」。

## v0.3.0 — 2026-11-30

### Added

- 可选的「刘海下方图标面板」：默认关闭；开启并授予辅助功能后，在带刘海屏幕通过悬停、点击箭头或热键主动展开时，于菜单栏下方显示隐藏图标横条。
- 面板只读扫描隐藏组图标，不写入 layout.json；图标较多时可横向滚动，鼠标移入保持、离开后按原设置收回。
- 设置「菜单栏」页新增面板开关与权限说明；未授权时只显示权限说明、不列图标，折叠、悬停、点击和热键仍然零权限。

### Changed

- 面板改为在悬停、点击箭头或热键主动展开后出现；增加权限/超时/读取失败的可读状态、11pt 图标说明、显式关闭、键盘/VoiceOver 标签、滚动提示与菜单互斥。
- 面板使用明确标注的 App 替代图；被刘海遮挡、屏幕外、缺少稳定标识或标识重复的图标显示为不可操作并说明原因。
- 统一菜单栏项的全局坐标与稳定身份匹配，避免多屏/重复标识下误判。

### Known limitations

- 面板的悬停位置、焦点、键盘与多屏行为仍需真机验收。
- 被刘海遮挡或屏幕外图标只能展示，不能从面板安全打开；这是当前公开 API 的限制。
- 不做常驻聚合浮窗；不申请屏幕录制。

## v0.2.1 — 2026-11-24

### Changed

- 展开态在分隔符内绘制 1pt 竖线（1×12 模板图）：17pt 空档读作「留白 + 分隔线 + 留白」，不再像空洞；窗口宽度不变。

## v0.2.0 — 2026-11-24

### Added

- 菜单栏图标管理（可选辅助功能）：按 App 列出图标，两组拖拽即可换组或排序，支持多选、撤销与容量提示。
- 新图标自动移入隐藏组最左端，保持“新图标出现在最左边”的直觉；可在设置中关闭。
- 设置页新增「菜单栏」标签：真实菜单栏预览、两组列表、搜索、系统项独立分区、权限降级卡。
- `items.list / items.move（批量 + 锚点）/ items.job / items.undo / permissions.status` 控制命令；`settings open --tab menuBar`。
- 容量计算与 `capacity` 字段；`items.move` CLI 支持多 id 与 `--before`。

### Changed

- 展开态分隔符长度 8 → 1（窗口 17px），箭头左侧空档由约 30px 收紧到约 17px。
- 启动时清除 `NSStatusItem VisibleCC` 残留并强制显示分隔符，避免它被永久隐藏后折叠失效。
- README / AGENTS 口径更新为「核心零权限；可选图标管理需要辅助功能」。

### Fixed

- 移动校验读取占位分组，导致“已移动却判失败”并重复拖拽。
- 撤销条目缺少观测分组，导致撤销不生效。
- 系统项混入两组拖拽列表。
- 展开态 `layoutSettled` 变恒真，启动断言过早通过。

## v0.1.0 — 2026-11-24

### Added

- 菜单栏折叠：可见箭头 + 分隔符，把左侧图标推出可视区；状态从分隔符长度派生。
- 固定的状态项位置：创建前预置 `NSStatusItem Preferred Position`，在已溢出的菜单栏上也能让箭头留在屏内。
- 悬停展开：10Hz 轮询鼠标位置，仅右半屏、菜单栏空白处、非图标、非箭头；停留时间可调。
- 自动收回：离开菜单栏后按延迟收回；菜单层 101 打开时顺延；只在用户主动展开后武装。
- 全局热键：Carbon `RegisterEventHotKey`，默认 `⌃⌥H`，设置内可录制/清除，冲突会报错。
- 多显示器：按最宽屏计算折叠长度，屏幕变化先归零再重算。
- 登录时启动：`SMAppService` 优先，LaunchAgent 兜底；设置内显示实际后端。
- 原生设置窗：通用/交互/诊断/关于；含菜单栏折叠演示、诊断报告复制。
- 首启引导：解释“新图标出现在箭头左侧”，含交互式菜单栏演示。
- 诊断：`doctor` 检查引擎、箭头、分隔符、屏幕、socket 权限、登录项、热键、其他菜单栏工具。
- `selftest`：折叠→校验→展开→校验，失败自动恢复。
- CLI/Agent 接口：Unix socket + JSON Lines，稳定退出码；`status/collapse/expand/toggle/probe/wait/settings/hotkey/loginitem/update/selftest/logs/launch/quit`。
- 失败兜底：引擎异常、退出、睡眠、屏幕变化先展开；`UnsupportedEngine` 在 macOS 27+ 明确降级。
- Sparkle 2 集成：`UpdateController` 在 `SUPublicEDKey` 为空时完全惰性；`release.sh` 支持 ad-hoc 开发 zip 与签名 appcast 流程。
- 固定自签脚本：`setup-signing.sh`、临时钥匙串 `signing.sh`、`signing-check.sh`、`docs/signing.md`。
- App 图标：1024 母版 + 全尺寸 iconset + `AppIcon.icns`。

### Verification

- `swift test`：19 个单测通过。
- `scripts/e2e.sh`：折叠 3856pt 分隔符、canary 离屏、可见图标 38→10、展开恢复、selftest/doctor 全绿。
- `scripts/signing-check.sh --adhoc`：ad-hoc 签名、Bundle ID、CLI、Sparkle 嵌入通过。
- 设置窗四页与首启引导已用 cua-driver 截图复核。
- 开发 zip：`release/0.1.0/BarFold-0.1.0.zip`（2.6MB）。

### Known limitations

- macOS 27+ 暂不支持折叠（不做未验证的私有 API 引擎）。
- 不做聚合浮窗、始终隐藏区、图标间距/顺序。
- 与 iBar/Hidden Bar/Ice 等折叠工具互斥。
- 开发包为 ad-hoc 签名；固定证书/EdDSA 密钥待 1Password 登录与用户确认。
- Sparkle appcast 与端到端升级链待密钥完成后验证。

### Pending

- 生成固定自签身份与 Sparkle EdDSA 种子，存入 1Password。
- `scripts/build.sh --local-signed` + `scripts/signing-check.sh` + `scripts/release.sh --signed`。
- 另一台 Mac 的安装与升级验收。
- `/Applications` 安装与登录项重新注册（签名版）。
