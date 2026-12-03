# 进度记录 — 刘海屏隐藏图标下方面板（修订版）

- 日期：2026-11-30
- 分支：`openchamber/notch-icon-shelf`
- 基线：BarFold 0.2.1
- 当前阶段：**P0/P1 诊断与 UX、超时/滚动/权限撤销修复完成并编译通过；e2e 与真机交互未验证**
- 设计：`docs/superpowers/specs/2026-11-30-notch-icon-shelf-design.md`
- 计划：`docs/superpowers/plans/2026-11-30-notch-icon-shelf.md`；本轮计划 `docs/superpowers/plans/2026-11-30-notch-panel-ux-diagnostics.md`

---

## 0. 本次授权与范围（2026-11-30）

- 用户已明确批准：该功能作为 **v1 之后的可选升级**；并批准在**当前正在运行的 BarFold 实例**上做一次最小可行性核查。
- 本次允许：读取原折叠状态、必要时暂时折叠、用现有 CLI 读取隐藏图标必要信息、恢复原折叠状态。
- 允许调用的命令仅限：`status`、`collapse`、`wait`、`items list`、以及恢复原状态所需的 `collapse` / `expand`。
- 明确不做的：e2e、构建、测试、GUI、截图、AX 按压、模拟输入、改系统设置/偏好/文件、重启或关闭任何 App、枚举机器上的 App 进程、读取无关用户偏好、提交。
- 隐私：不保存、不打印、不记录图标标题、应用名、账号或 JSON 原始内容；只在内存中解析并输出计数/布尔值/退出码。
- 恢复：先取得可确定的原状态；只有引擎可用且原状态明确时才折叠；无论成功失败都恢复原状态并核对。
- 对具体图标执行 AX 动作仍需另行确认；本次不执行。

### 0.1 本次最小核查结果（2026-11-30）

- 当前实例：BarFold 0.2.1，引擎 `lengthSpacer`，`engineAvailable=true`。
- 使用的 CLI：`/Applications/BarFold.app/Contents/Helpers/barfold`（现有安装，未构建）。
- 原状态：`collapsed=true`，`layoutSettled=true`，`safeMode=false`，`menuOpen=false`。原状态已确定，因此无需改变。
- `status --json`：退出码 `0`。
- `items list --json`：退出码 `4`，错误码 `permission_denied`。**辅助功能未授权/不可用**，本次无法读取隐藏项。
- 源码确认：`items.list` 在未授权时先返回失败，不进入扫描，也不写布局（`CommandRouter.swift:246-253`）；权限检查使用 `AXIsProcessTrusted()`，没有调用授权请求接口。
- 隐藏项是否可枚举：**不可判断**（权限不足，未得到列表）。
- 隐藏项数量：**未知**。
- 稳定性：**未判定**（没有成功读取，也没有重复读取）。
- 恢复：本次没有执行 `collapse`/`expand`，原状态未被改变；复核 `status --json` 退出码 `0`，`collapsed=true`，`layoutSettled=true`。**原状态保持。**
- 未做的事：未申请权限、未打开菜单、未执行 AX 动作、未重启/关闭 App、未改设置/偏好/文件、未运行 e2e/构建/测试、未输出任何图标标题/应用名/账号/原始 JSON。

### 0.2 第二次最小读取核查授权（2026-11-30）

- 用户明确表示：已为 BarFold 授予辅助功能，并授权再做一次与上次同范围的最小读取核查。
- 本次允许：读取当前折叠状态；必要时 `collapse` / `expand` 并 `wait`；只读**一次** `items list --json`；恢复原折叠状态。
- 本次仍不做：打开其他应用或菜单、AX 按压、合成输入、截图、e2e、构建、测试、改系统设置、枚举额外进程、安装、改源码或 `AGENTS.md`、提交。
- 隐私：不记录或打印图标标题、App 名、账号、原始 JSON；只报告数量、分组、布尔值与退出码。
- 若权限仍不可用或出现错误：停止并说明，不反复尝试。
- 对具体图标执行菜单操作仍未获授权。

### 0.3 第二次最小读取核查结果（2026-11-30）

- 原状态再次读取：`status --json` 退出码 `0`，`collapsed=true`，`engineAvailable=true`，`layoutSettled=true`。没有沿用上次结论。
- 因原状态已是收起，本次没有执行 `collapse`/`expand`。
- `items list --json`：退出码 `4`，错误码 `permission_denied`。当前运行实例仍报告辅助功能不可用。
- 隐藏项是否可枚举：**否/不可判断**（没有成功读取）。
- 必要数量：**未知**；分组数量也无法给出。
- 稳定性：**未判定**（没有成功读取，也没有重复读取）。
- 恢复：原状态未被改变；复核 `status --json` 退出码 `0`，`collapsed=true`，`layoutSettled=true`。**原状态保持。**
- 是否足以支撑面板数据：**不足**。没有可用的隐藏项清单、数量或分组，无法进入面板数据设计。
- 未做的事：未重启/关闭 App、未改系统设置、未申请权限、未打开菜单、未执行 AX 动作、未输出任何图标标题/应用名/账号/原始 JSON。

### 0.4 第三次最小只读核查（2026-11-30）

- 用户确认：此前辅助功能开关未开启，现已为 BarFold 打开，并授权再读一次权限状态。
- 本次只调用**一次** `items list --json`；退出码 `4`，错误码 `permission_denied`。权限对当前运行实例仍未生效。
- 隐藏项数量、分组、稳定性：**未知/未判定**（没有成功读取）。
- 未调用 `collapse`/`expand`，未重启，未改设置；折叠状态没有被本次操作改变。
- 按约束停止，**未重试**；后续操作前需要新的单独授权。

### 0.5 运行实例路径与签名只读核对（2026-11-30）

- 目的：排查辅助功能仍被拒绝是否与运行实例的身份不一致有关。只做只读核对，没有调用 `items list`，没有读取 TCC、菜单栏、图标或用户偏好。
- 控制 socket 持有者：PID `82653`，`lsof` 显示其持有 `~/Library/Application Support/BarFold/control.sock`。
- 运行可执行文件：`/Applications/BarFold.app/Contents/MacOS/BarFold`。
- App 路径：`/Applications/BarFold.app`。
- `Info.plist` 的 `CFBundleIdentifier`：`com.haoran.BarFold`。
- `codesign -dv --verbose=4` 结果（非敏感摘要）：
  - `Identifier=com.haoran.BarFold`
  - `Authority=BarFold Code Signing`
  - `TeamIdentifier=not set`
  - `flags=0x0(none)`
  - 有 `Authority`，不是 ad-hoc 签名。
- 客观线索：运行路径、`Info.plist` bundle ID、codesign Identifier 三者一致；本次使用的 CLI 也在同一个 `/Applications/BarFold.app` 内。**没有观察到身份不一致。**
- 不能据此推断：TCC 的授权对象到底是哪一份 App；是否存在另一份未被观察到的副本；是否需要重启当前实例才能让授权生效；签名是否为拒绝根因。以上均未验证，不能当成结论。
- 未做：未重启/退出进程、未改签名、未改设置、未读 TCC 数据库、未调用 `items list`、未运行测试/构建/e2e。

### 0.6 重启并复核权限的授权（2026-11-30）

- 用户明确许可：退出并重新启动 `/Applications/BarFold.app`，随后读取一次辅助功能权限状态，并尽量恢复重启前的折叠状态。
- 已知风险：退出时 App 会先展开菜单栏，可能出现短暂展开；现有 App 可能改写状态项位置偏好。用户已知悉并允许继续。
- 动作范围：只对该 App 使用现有 CLI 的 `status`、`quit`、`permissions status`，必要时 `collapse` / `expand` / `wait`；只通过 `open` 启动指定 `/Applications/BarFold.app`。
- 不做：`items list`、AX 按压、合成输入、GUI 自动化、改权限/签名/系统数据、e2e、构建、测试、kill、枚举无关进程、多次重启。
- 初始状态（动作前）：PID `82653`，`collapsed=true`，`engineAvailable=true`，`layoutSettled=true`，`safeMode=false`。原折叠态为收起。
- 恢复策略：若重启后折叠态与初始不同，使用正常 CLI `collapse` / `expand` + `wait` 尽量恢复；失败即停并报告。

### 0.7 重启与权限复核结果（2026-11-30）

- 初始 `status --json`：退出码 `0`；PID `82653`；`collapsed=true`；`engineAvailable=true`；`layoutSettled=true`。
- `quit`：退出码 `0`；控制 socket 在约 3 个 0.1s 等待周期内不可用，确认已停止。未使用 `kill`。
- `open "/Applications/BarFold.app"`：退出码 `0`；控制 socket 约 3 个周期后就绪。
- 新实例：PID `38012`；`ps -p 38012 -o command=` 显示 `/Applications/BarFold.app/Contents/MacOS/BarFold`，确认是用户指定的 App，不是其他实例。
- 重启后初始折叠态：`collapsed=false`、`engineAvailable=true`、`layoutSettled=true`；与重启前的 `collapsed=true` 不同。
- `permissions status --json`：退出码 `0`；`axTrusted=false`；`coreRequiresAccessibility=false`；`itemManagementRequiresAccessibility=true`。**辅助功能仍未生效。**
- 因权限仍未生效，按约束停止；未调用 `items list`，未再次重启，未重试修复。
- 恢复折叠态：`collapse` 退出码 `0`；`wait collapsed --timeout 3000` 退出码 `0`；复核 `status --json` 退出码 `0`，`collapsed=true`、`layoutSettled=true`。**已恢复为重启前的收起状态。**
- 位置偏好：未读取偏好，无法判断重启/展开是否改写了状态项位置；这是已知风险，未做额外核对。
- 未调用 `items list`、未做 AX 按压/合成输入/GUI 自动化、未改权限/签名/系统数据、未运行 e2e/构建/测试、未提交。

### 0.8 再次只读权限核查（2026-11-30）

- 用户确认：已在辅助功能中开启 `/Applications/BarFold.app`，并授权再读取一次权限状态。
- 只调用一次 `/Applications/BarFold.app/Contents/Helpers/barfold permissions status --json`；退出码 `0`；`axTrusted=false`。
- 结论：当前运行实例仍报告辅助功能不可用。
- 未调用 `items list`；未退出/重启；未折叠/展开；未改系统设置或签名；折叠状态未被本操作改变。
- 按约束停止，未重试。开发验证与图标操作仍未授权。

### 0.9 权限返回值的源码路径核对（2026-11-30）

只读源码，没有运行 CLI、没有读取系统状态。

**`permissions status` 的最小调用链**

1. `/Applications/BarFold.app/Contents/Helpers/barfold permissions status --json`
   → `Sources/BarFoldCLI/main.swift:477-482`：只构造 `ControlRequest(command: .permissionsStatus)`，交给 `perform`。
2. `perform`（`main.swift:543-561`）→ `ControlClient.send`（`Sources/BarFoldCLI/ControlClient.swift:34-87`）：只通过 Unix socket 发送 JSON，不调用 AX。
3. App 侧 `ControlServer` 接收请求（`Sources/BarFoldApp/Control/ControlServer.swift:144-198`），校验 peer UID 后把请求交给 handler。
4. `AppDelegate` 把 handler 接到 `router.handle`（`Sources/BarFoldApp/AppDelegate.swift:183-195`）；router 运行在 App 进程内。
5. `CommandRouter` 的 `permissionsStatus` 分支（`Sources/BarFoldApp/Control/CommandRouter.swift:243-244`）直接返回 `itemCatalog.permissionStatus()`。
6. `MenuBarItemCatalog.permissionStatus()`（`Sources/BarFoldApp/MenuBar/MenuBarItemCatalog.swift:35-45`）每次都执行 `let trusted = AXIsProcessTrusted()`，并把布尔值原样写入 `axTrusted`。

**`items list` 的最小调用链**

- CLI 构造 `items.list`（`main.swift:364-370`），同样走 socket。
- App 的 `CommandRouter.itemsList` 先 `guard AXIsProcessTrusted()`；失败即返回 `permission_denied`（`CommandRouter.swift:246-255`）。
- 如果通过，`scanItems()` → `MenuBarItemCatalog.scan` 再次调用 `AXIsProcessTrusted()`；未授权时返回空列表并带 `axTrusted:false`（`MenuBarItemCatalog.swift:47-64`），成功时才带 `axTrusted:true`（`:148`）。

**结论**

- `axTrusted` **直接来自运行中 App 进程的 `AXIsProcessTrusted()`**；没有从 CLI 或 socket 传递权限状态。
- **不是 CLI 自身的权限**：CLI 只发 JSON，不 import ApplicationServices，也不调用 AX。
- **没有 App 侧缓存**：`permissionStatus()` 每次调用都重新执行 API；`itemCatalog` 只是对象实例，不保存 trust 值。
- **没有测试模式覆写**：`testMode` 在 `CommandRouter` 里被保存（`:13`、`:45`、`:54`）但权限路径未使用；`MenuBarItemCatalog` 不接收 testMode；没有环境变量分支。
- **没有其他逻辑改写 `axTrusted`**：`permissions.status` 只是把布尔值包进 JSON；`items.list` 的两个 guard/scan 使用同一个 API。
- 仍未知：`AXIsProcessTrusted()` 在系统/TCC 层是否即时反映开关、是否受进程启动时机或代码签名 identity 影响、当前授权到底绑定到哪份 App。源码不能判断这些。

**基于源码的可行下一步**

- 源码层面没有可关闭的缓存或测试开关可再试；继续排查需要系统级 TCC 信息，或新的诊断构建/日志，两者都超出当前授权范围。
- 若未来获准，最窄的软件侧证据是让 App 在响应里附带 `AXIsProcessTrusted()` 的调用时刻/进程 PID（只作为诊断，不改权限逻辑）；本次不实现。
- 不要用 CLI 的权限状态推断 App 的权限状态；两者不是同一个进程。

### 0.10 重新添加授权后的权限与隐藏项读取（2026-11-30）

- 用户操作：已从系统辅助功能列表移除并重新添加 `/Applications/BarFold.app`，并要求重新测试。
- `permissions status --json`：退出码 `0`；`axTrusted=true`。**权限已生效。**
- `items list --json`：退出码 `0`。
- 数量（仅计数，不含名称/标题/ID/原始 JSON）：
  - 总项：`23`
  - 可管理项：`19`
  - 可见组：`5`
  - 隐藏组：`14`
  - 隐藏组中离屏：`14`；在屏：`0`
  - 隐藏组 ID 去重后：`14`；缺失 ID：`0`
- 是否能枚举：**是**。本次单次读取能取得 14 个隐藏项，且单次读取内 ID 唯一。
- 稳定性：**未判定**。只调用一次，没有做第二次读取；跨时间稳定性仍未知。
- 折叠状态：本次未调用 `collapse`/`expand`，未改变折叠状态。
- 未做：未读取/输出标题、App 名、账号、ID 或原始 JSON；未打开菜单、未 AX 按压、未重启、未改设置/签名、未运行 e2e/构建/测试。
- 备注：`items list` 的现有实现可能在扫描时 adopt 布局；本次未读取或核对 `layout.json` 是否被写入。

### 0.11 实现阶段计划（2026-11-30，代码阶段）

按用户授权，把本功能作为 **v1 之后的可选升级** 实现；不发布、不改变 v1 口径。真实 AX 按压尚未验证，**不再作为开始写代码的前置**，但运行时仍不得假装成功。

**阶段 P1：只读数据与屏幕资格**

- 新增 `Sources/BarFoldApp/Panel/NotchScreenReader.swift`：用 `NSScreen` 的刘海辅助区域判断资格；无刘海返回 nil，不改其他屏。
- 新增 `Sources/BarFoldApp/Panel/NotchPanelModel.swift`：独立 `MenuBarItemCatalog`，后台只读 `scan`；只取 `kind == .app && observedGroup == .hidden`；**不调用 `layoutStore.adopt`/`save`，不复用 `refreshItems`/`scanItems`**。
- 每次打开重新扫描；关闭清空；不缓存跨展开结果。

**阶段 P2：面板壳与可访问性**

- 新增 `NotchPanelWindow/View/Controller`：刘海下方锚点、非激活面板、Esc/失焦关闭、关闭后释放窗口。
- 状态：加载、空、失败、权限不可用；空态不弹面板，保持原生行为。
- 行使用 App 替代图时必须明示“替代图，非菜单栏实时图标”；真实像素未验证。
- 键盘可操作、深浅色/降低动态可用；不新增动画炫技。

**阶段 P3：安全操作**

- `MenuBarItemCatalog.element(for:)` 只读解析唯一 AX 元素；找不到/重复即拒绝。
- 仅在用户点击某一行、`AXIsProcessTrusted()` 仍为真、目标在屏且不落在刘海缺口内时，读取 `AXActionNames`，优先 `AXPress`，其次 `AXShowMenu`；只执行一次。
- 不合成点击、不重试、不循环；动作返回成功但检测不到菜单时提示“未能确认”，不伪造成功。
- 目标离屏/被遮挡/无可用动作/身份不唯一：面板提示并保持原生行为。

**阶段 P4：接入与降级**

- `SettingsStore` 增加 `panelEnabled`，默认 false；设置页菜单栏页增加开关和“需要辅助功能”的说明。
- `AppDelegate` 仅在 `hover` 展开成功后尝试显示；启动恢复、CLI、设置、click、hotkey 展开不显示。
- 面板可见时 `AutoCollapseController` hold；折叠、睡眠、换屏、退出、引擎降级先关面板。
- 退出/睡眠/换屏路径继续保持“先展开”，不改变状态项顺序、长度派生、分隔符常驻。

**验证边界**

- 只做最后一次必要 `swift build -c debug`；不做 tests、e2e、GUI、AX 探针、真机操作。
- 仓库强制 e2e 仍未运行；真实交互、真实图像、多屏/刘海视觉、AX 动作结果仍未验证。
- 不提交；不发布；不修改 `AGENTS.md`。

### 0.12 实现结果与验证（2026-11-30）

**已实现**

- 新增 `Sources/BarFoldApp/Panel/`：
  - `NotchScreenReader.swift`：刘海区域资格与面板锚点；无刘海返回 nil。
  - `NotchPanelModel.swift`：独立只读 AX 扫描；只取 `observedGroup == .hidden` 的 App 项；不调用 `layoutStore.adopt`/`save`/`scanItems`。
  - `NotchPanelWindow.swift` / `NotchPanelView.swift` / `NotchPanelController.swift`：非激活面板、刘海下方锚点、加载/空/权限/失败态、键盘按钮、Esc/失焦/关闭按钮、关闭后释放窗口。
  - `NotchPanelActionService.swift`：唯一身份解析、屏幕/刘海检查、`AXActionNames` 选择 `AXPress`/`AXShowMenu`、只执行一次、失败不重试、不合成点击。
  - `NotchPanelCoordinator.swift`：只在 `hover` 展开后尝试显示；无刘海屏不显示。
- 修改：
  - `AppDelegate.swift`：接线、面板关闭、自动收回 hold、退出/睡眠/换屏/引擎降级先关面板；关闭设置时释放面板。
  - `SettingsStore.swift`：新增 `panelEnabled`，默认 `false`。
  - `MenuBarItemsView.swift` / `SettingsView.swift`：菜单栏页新增 opt-in 开关与辅助功能说明。
  - `AutoCollapseController.swift`：`isHeld`，面板可见时不自动收回。
  - `MenuBarItemCatalog.swift`：新增只读 `element(for:)`，唯一匹配才返回。

**复核修复（2026-11-30）**

- `MenuBarCatalogScan` 新增 App 私有 `globalXByID`（原始 AX 全局 x）；公开 `MenuBarItemSnapshot` 字段集不变，`x` 继续用于分组/布局。
- 面板的目标屏、屏幕内、刘海遮挡判断全部使用该全局值；ActionService 对当前 AX frame 也按全局坐标匹配。
- `element(for:)` 拒绝 `::n:` ordinal ID；稳定 identifier 仍要求唯一匹配；ActionService 对 ordinal ID 明确拒绝，不再猜顺序。
- 离屏隐藏项不再从展示中直接丢弃：保留为“屏幕外 / 无法安全打开”的只读行；不发 AX 事件。刘海遮挡项同样只展示、拒绝操作。

**验证**

- 最终必要编译（复核修复后）：`swift build -c debug`，退出码 `0`（依赖已在本地 SwiftPM 缓存，未联网解析新版本）。
- 仅有的警告是既有的 `MenuBarItems.swift` `var visible` 提示和 `AppDelegate` 的 `activateIgnoringOtherApps` 弃用警告；没有新增 error。
- 未运行：tests、e2e、GUI、CLI、真实 App、AX 探针、截图、签名或系统授权操作。

**仍未验证 / 已知限制**

- 刘海几何、面板实际位置/焦点/键盘、Esc/失焦行为：未在真机运行。
- `AXPress`/`AXShowMenu` 是否对具体隐藏项有效、菜单是否出现在正确位置：未验证；失败会保留面板并提示，不会重试或伪造成功。
- 被刘海遮挡/离屏的项会被拒绝操作，只展示原因；这不是完整的“可从面板操作所有隐藏项”。
- 真实菜单栏图标像素未验证；面板使用 App 替代图，并在 footer 明示。
- 多屏、全屏、无刘海屏、自动收回时序：未做真机验证。
- 空隐藏组时面板会短暂出现后关闭；真实手感未验证。
- 仓库强制 e2e 未运行；本实现不能声明交互验收通过，也不能发布。

### 0.13 复核后的坐标与身份安全修复目标（2026-11-30）

协调者复核确认的缺陷与最小修复：

1. **ordinal ID 风险**：`MenuBarItemCatalog.scan` 先按 `relativeX` 排序再按 bundle 计数生成 `::n:` ID；`element(for:)` 却按 `runningApplications`/AX children 的原始顺序计数。两者可能指向不同目标。
   - 修复：`element(for:)` 直接拒绝 `MenuBarItemIdentity.isOrdinalID(id)`；稳定 identifier 也只在唯一匹配时返回。ActionService 相应 fail closed。
   - 不尝试用不可靠的顺序映射来“猜”目标。

2. **坐标空间混用**：`MenuBarItemSnapshot.x` 是 `MenuBarCoordinates.relativeX`，`NotchPanelModel` 却把它与全局 `targetScreen.x`、`notch.x`、`screen.x` 比较。
   - 修复：在 App 私有的 `MenuBarCatalogScan` 中保留原始全局 x（`globalXByID`），`x` 继续作为相对坐标用于分组/布局；面板和目标屏/刘海/屏幕比较统一使用该全局值。公开 `MenuBarItemSnapshot` 不增加字段，避免破坏 Codable 旧格式。
   - ActionService 对 AX 当前原始 frame 使用全局坐标；无法可靠定位则拒绝。

3. **离屏/刘海遮挡项**：当前目标屏过滤会直接丢掉离屏项，操作层又拒绝它们。
   - 修复范围：不再把离屏项从展示中直接过滤掉；保留为“屏幕外/不可安全打开”的只读行，明确标记缺口。**不**对离屏或刘海遮挡目标发 AX 事件；不声称核心可操作性已解决。

4. **文档状态**：修正“未改源码/未构建/功能未实现”等与当前代码冲突的表述；历史记录保留并标注为当时状态。

验证：只做 `swift build -c debug`；不运行 App、CLI、tests、e2e、GUI、AX。真实操作仍为 `unverified`。

### 0.14 Codable 兼容修复决策（2026-11-30）

- 风险：`MenuBarItemSnapshot` 是公开 `Codable`；新增非可选 `globalX` 会让旧 JSON 缺 key 时 `init(from:)` 失败。普通 initializer 的默认值不会参与合成的 Decodable。
- 决策：**不扩展公开快照协议**。把绝对全局 x 留在 App 私有的 `MenuBarCatalogScan`（`globalXByID`），由面板模型消费；`MenuBarItemSnapshot` 恢复原字段集，旧的编码/解码格式不变。
- 这样不需要兼容解码分支，也不改变 CLI/协议语义；面板仍使用全局坐标做屏幕/刘海判断。
- 实施结果：`MenuBarItemSnapshot` 的存储字段与合成 Codable 未增加 key；`MenuBarCatalogScan.globalXByID` 在 App 内提供全局 x。`swift build -c debug` 退出码 `0`。
- 静态核对：`MenuBarItemSnapshot` 仅修正了 `x` 的注释，字段集与解码格式保持原样；未运行测试/e2e。

### 0.15 刘海遮挡/离屏真实交互核查方案（设计，未执行）

目标：在不触碰真实第三方 App、不移动真实图标、不使用私有 API、不重启 BarFold 的前提下，验证“隐藏状态项被 AX 操作”是否可能。当前 `NotchPanelActionService` 明确拒绝 `isOnScreen == false` 与 `isUnderNotch == true`；这是待验证的核心缺口，不是已解决功能。**本次只写方案，不创建探针代码、不执行任何探针动作。**

**候选**

现有 CLI/ControlProtocol 没有“对任意菜单栏项执行 AX 动作”的探针命令；`NotchPanelActionService` 也只在面板内、且拒绝离屏/刘海遮挡项。因此不在现有 App 里加临时入口，改用隔离探针。

| 方案 | 做法 | 风险 / 权限 | 结论 |
|---|---|---|---|
| A. 专用探针目标 + 独立 Actuator | 目标 App 创建一个带稳定 AX identifier 的状态项，按下只写一个 marker、不弹菜单；Actuator 单独枚举并只按该目标 | Actuator 需要独立辅助功能授权；目标项需先被放进隐藏组（会短暂改变菜单栏顺序，退出 Target 后消失）；身份/坐标守卫失败仍可能按错，但目标是自己，影响面受控 | 可用于尝试离屏分支；未验证，刘海遮挡未获准 |
| B. BarFold 内置调试探针 | 在现有 App 内加临时动作入口，复用现有 AX 权限 | 需要改产品代码、重启真实 App；无独立 TCC，但会打断用户使用，回滚更重 | 不优先 |
| C. System Events/UI 脚本 | 用 AppleScript 按名称/坐标点击菜单栏 | 需要 Automation/Accessibility；按名称可能选错，离屏项不可点，无法验证隐藏项 | 拒绝 |
| D. 移动真实图标或改分隔符位置 | 临时把真实项暴露出来 | 会改写用户布局/位置，可能隐藏其他图标 | 拒绝 |

**选择 A 的边界**

- 只验证“离屏状态项能否被 AXPress”；不验证刘海遮挡：没有已知的公开 API 方法能在不移动真实项、不写 `AXPosition` 的前提下把探针项放到物理刘海下方。**未证明不可能**，但当前没有安全构造。
- 因此整体仍是 **部分可试、核心未完成**：离屏分支可以用隔离探针尝试，结果未知；刘海遮挡分支未获准、未验证。不能据此声称面板已能操作遮挡/离屏图标。

**探针路径与身份（提案，未创建）**

- Actuator：`output/probe/NotchProbeActuator.app`，bundle ID `com.haoran.BarFoldProbe.Actuator`，ad-hoc 签名；只用于一次性核查，重新构建可能需要在系统设置重新授权。
- Target：`output/probe/NotchProbeTarget.app`，bundle ID `com.haoran.BarFoldProbe.Target`，ad-hoc 签名；状态项 accessibility identifier 固定为 `com.haoran.BarFoldProbe.Target.item`；按下只写 `output/probe/pressed.marker`，不弹菜单。
- 权限：Actuator 需要辅助功能；Target 不需要；不使用屏幕录制、输入监控或通知。系统授权只对 Actuator 的路径/身份，不动 BarFold 的 TCC。

**精准动作（提案，未执行）**

1. 用户单独授权构建/签名/启动两个探针 App（本次不执行）。
2. 启动 Target，确认 marker 不存在；用正常拖拽把 Target 状态项移到 BarFold 箭头左侧（隐藏组）。不改 BarFold 布局文件。
3. 正常点击 BarFold 箭头收起；用 Actuator 的 `--inspect-only` 读取：
   `NotchProbeActuator --target-bundle com.haoran.BarFoldProbe.Target --target-identifier com.haoran.BarFoldProbe.Target.item --inspect-only --json`
   要求：Actuator `AXIsProcessTrusted == true`；目标恰好 1 个；frame 不与任何屏幕相交（离屏）；输出 action names，但不打印标题。若 identifier 缺失/重复或 frame 不满足，停止，不进入下一步。
4. 用户确认目标后，执行一次：
   `NotchProbeActuator ... --press-once --marker output/probe/pressed.marker --json`
   要求：只按一次；目标必须在屏外；不重试；不合成鼠标事件。
5. 判定：marker 出现且只出现一次 → 本次证据支持“离屏 AXPress 可能可行”；无 marker/动作失败 → 本次未确认，不代表对所有 App/场景都不可行。无论结果，不自动重试。
6. 回滚：正常退出 Target；正常展开 BarFold；删除 marker（测试产物）；不修改签名、TCC、布局或真实 App。若意外出现菜单，Target 用自身定时器取消；仍失败则用户手动 Esc，不自动化输入。

**为什么当前不做刘海分支（不是证明不可能）**

- 没有已知的公开 API 方法能在不移动真实项、不写 `AXPosition` 的前提下把探针项放到物理刘海下方；把真实项拖到该处会改动用户布局，且不保证成功。
- 用假 AX 元素或坐标点击不能证明真实菜单栏项可操作，因此不做。
- 面板现有的 `isUnderNotch` 拒绝逻辑保持不变；文档不把它写成已解决。

### 0.16 公开资料核查与当前取舍（2026-11-30，仅文档）

| 来源 | 可引用的结论 | 不可外推的部分 |
|---|---|---|
| Apple, `AXUIElementPerformAction`：https://developer.apple.com/documentation/applicationservices/1462091-axuielementperformaction | 该 API 只是向元素请求执行一个动作；不保证菜单锚点、菜单是否出现在可交互位置，也不保证元素在遮挡/离屏状态下的结果 | 不能据此认定 AXPress 在所有隐藏项上可用或不可用 |
| Apple, macOS 27 菜单栏 overflow：https://support.apple.com/en-us/148830 | macOS 27 官方存在菜单栏 overflow 变化 | 项目仍使用 `UnsupportedEngine` 处理 27+；不因这份资料改引擎 |
| MenuTidy 作者笔记：https://jorviksoftware.cc/notes/2026/05/03/the-icons-behind-the-notch | 作者报告 macOS 14–26 在刘海下图标执行 AXPress 前，先把系统光标移到图标位置；用户自然下移光标可让菜单变得可交互 | 不是 Apple 保证；需要真实手感验证；存在光标跳动；右键、纯离屏、具体 App 兼容性未知。仅引用思路并注明归属，不复制代码 |

**取舍**

- 光标预移动是一种可见的交互副作用：指针会被系统“抢走”到图标处，可能打断用户当前操作；用户尚未同意这种光标行为，**暂不实现**。
- 它不解决权限问题：Actuator 仍需辅助功能；移动光标可能涉及额外的合成输入/权限路径，具体需求未验证。本文不申请、不假设。
- 不使用屏幕录制；没有屏幕录制授权，也不做屏幕采集。
- 当前面板仍拒绝被刘海遮挡、离屏和 ordinal 项；用户“从面板操作所有隐藏项”的核心目标**尚未满足**。不能把这份第三方思路当成已实现或已保证。

**未证实**

- Apple 文档没有承诺菜单锚点/可交互位置；MenuTidy 笔记是单一第三方来源，未在目标机器复验。
- 光标预移动对右键、纯离屏项、多屏、具体 App、焦点与自动收回的影响未知。
- 现有实现是否应允许该交互，需要用户先明确同意；在同意前保持拒绝与提示。

本次不复验、不构建、不运行 e2e；以上只是公开资料与取舍记录。**本记录不声称遮挡/离屏动作无法实现，也不声称已经实现；当前只是没有获准的安全交互与真实证据。**

### 0.17 用户澄清后的简化阶段方案（2026-11-30）

用户澄清：**“最简单的，鼠标放在菜单栏，然后展开的图标显示在菜单栏下方。不用这么复杂。”** 不再要求光标位移或强行打开刘海下菜单。

**本阶段目标**

- 只跟随 BarFold 现有 `HoverMonitor` 的悬停展开；不新增触发方式。
- 在刘海屏的菜单栏下方显示隐藏组图标，支持多图标滚动和足够辨识的信息。
- 面板默认关闭，仍要求用户显式开启 `panelEnabled` 且辅助功能可用。
- 保留现有合法 click/hotkey 展开行为；它们仍按原逻辑展开，不新增入口。
- 不移动光标、不 warp、不使用 MenuTidy 代码；不伪造真实菜单栏图标；无像素时使用明确标注的 App 替代图。
- 离屏/刘海遮挡/ordinal ID 项可展示但必须标记不可安全操作；不对它们发未验证 AX。
- 无内容时不再“先显示再闪退”：先完成只读扫描，确认有隐藏项后再显示面板；空结果不弹面板。
- 扫描期间保持自动收回 hold，避免慢扫描时菜单栏先收回；面板显示后指针移入保持，离开后回到现有自动收回习惯。
- 多屏使用目标屏与全局坐标；深浅色、键盘和辅助功能保持可用。

**实现边界**

- 复用现有 `NotchPanelController`/`Model`/`View`；只做必要的加载顺序、显示条件和状态标记修正。
- 不新增 CLI、控制协议字段或状态项；不改 `AGENTS.md`；不调用会写 `layout.json` 的 `items.list`/`scanItems`。
- 真实悬停、面板位置、焦点、AX 结果仍未验证；仓库强制 e2e 未授权、未运行。

**0.15 阶段构建记录（历史）**

```text
[19/22] Write Objects.LinkFileList
[20/22] Linking BarFold
[21/22] Applying BarFold
Build complete! (4.18s)
build_exit=0
```

未运行本次构建之外的任何命令；官方 e2e 会结束真实 BarFold 并改偏好，仍未授权。

### 0.18 简化实现结果（2026-11-30）

- 用户澄清已落版：只做“悬停展开后，在刘海屏菜单栏下方显示隐藏组图标”，不要求光标位移。
- 面板改为**先扫描、后显示**：`NotchPanelController.present` 先启动只读加载；只有 `ready` 且有行时才创建窗口。空结果不弹面板，消除“先显示再闪退”。
- 扫描期间 `isActive` 为 true，自动收回 hold；加载失败/空结果释放 hold。指针离开菜单栏且不在面板内时，2s 后关闭面板，随后按原自动收回设置收起。
- 窗口显示前检查指针仍在菜单栏或目标面板区域，避免扫描结束后在用户已离开时突然弹出。
- 交互：面板只在现有 `HoverMonitor` 的 hover 展开后显示；click/hotkey 展开逻辑不变，不显示面板；无新入口、无 CLI、无光标 warp。
- 仍保留：隐藏组只读扫描、全局坐标、ordinal/离屏/刘海遮挡项的只读标记与操作拒绝、App 替代图标注。
- 真实悬停、面板位置、焦点、AX 动作、多屏/全屏仍未验证；e2e 未授权、未运行。

**0.18 阶段构建**

```text
[4/7] Write Objects.LinkFileList
[5/7] Linking BarFold
[6/7] Applying BarFold
Build complete! (1.64s)
build_exit=0
```

### 0.19 紧凑图标条与有界扫描修正（2026-11-30）

依据用户最后澄清：鼠标放在菜单栏，展开的图标显示在菜单栏下方；不要复杂交互。

**本轮范围**

1. **紧凑横向图标条**：把纵向应用列表改为菜单栏正下方的单行图标条；高度压到约 112pt，图标多时水平滚动。图标只显示 App 替代图，名称通过 hover help 与无障碍标签提供；底部用一行简短说明“替代图、不可用项、Esc”。不吞菜单栏。
2. **不可用项不再伪装按钮**：离屏、刘海遮挡、非稳定 ordinal ID 项显示为不可点击瓦片，带斜线/锁标记和原因 help；不发送 AX。
3. **鼠标所在屏**：`NotchPanelCoordinator.presentAfterExpansion` 用 `NSEvent.mouseLocation` 所在 `NSScreen`；该屏无刘海或找不到屏则不展示，不再用 `toggleFrame` 所在屏作为替代。
4. **设置文案**：改为“只在鼠标停在菜单栏右侧空白处触发展开时出现；点击/热键展开不显示”，与代码及现有 HoverMonitor 的右半屏限制一致。
5. **扫描 hold 上限**：面板进入 pending 扫描后启动一次性 3s deadline；超时或指针离开菜单栏/目标区域时取消 pending、释放 hold、清 token，迟到 callback 不得弹窗。只做鼠标位置检查，不持续轮询 AX。
6. **不新增**：CLI、协议、状态项、光标 warp、屏幕录制；不改 `AGENTS.md`；不运行真实 App/e2e。

**验证边界**

- 最后一次 `swift build -c debug`；真实悬停、横条位置、水平滚动、焦点/键盘仍为 `unverified`。
- 仓库强制 e2e 未授权、未运行。

**实现结果（2026-11-30）**

- 视图改为 112pt 高的横向图标条：`ScrollView(.horizontal)`，图标 42pt，名称通过 hover help/无障碍标签；footer 一行“App 替代图、不可用项、Esc”。
- 离屏/刘海遮挡/ordinal 项不再渲染为可点击 Button，显示斜线或锁标记；无 AX 动作。
- `NotchPanelCoordinator` 改用 `NSEvent.mouseLocation` 所在 `NSScreen`；没有对应屏或该屏无刘海则不展示。
- 设置页文案改为只在鼠标停在菜单栏右侧空白处触发展开时显示；click/hotkey 展开不显示面板。
- pending 扫描有 3s deadline；超时或指针离开菜单栏/目标区域时取消加载、释放 hold、清 token；迟到回调不能弹面板。仅 0.25s 鼠标位置检查，不轮询 AX。
- 最新必要构建：

```text
[4/7] Write Objects.LinkFileList
[5/7] Linking BarFold
[6/7] Applying BarFold
Build complete! (2.94s)
build_exit=0
```

- 未运行真实 App/CLI/AX/e2e；横条实际宽度、位置、滚动、焦点与不可用项的真实手感未验证。

### 0.20 重复稳定 ID 的显示去重（2026-11-30）

- 边界：同一 bundle 的多个隐藏项可能从 AX identifier 生成相同稳定 id；`ForEach(model.items)` 会因此出现重复 ID、重复瓦片和错误计数。
- 修复：`NotchPanelModel` 先按 `globalX`/id 排序，再按 id 去重，保留最左/首个；`items` 与计数使用去重后的结果。不同 id 的项不受影响。
- 为什么不是隐藏真实项：相同 id 表示当前身份规则无法区分它们；显示两行会让 SwiftUI 身份冲突，也无法判断哪一个是正确目标。保留一行是显示层稳定化。
- AX 安全规则不变：`element(for:)` 仍要求唯一匹配；重复 id 的动作仍会被拒绝，不能因为显示去重就认为可点击。
- 验证：只运行 `swift build -c debug`；未运行 App/CLI/AX/e2e/tests。
- 构建结果：

```text
[4/7] Write Objects.LinkFileList
[5/7] Linking BarFold
[6/7] Applying BarFold
Build complete! (2.11s)
build_exit=0
```

### 0.21 本机安装记录（2026-11-30）

- 旧版：`/Applications/BarFold.app`，0.2.1，`com.haoran.BarFold`，Authority `BarFold Code Signing`；安装前 `collapsed=true`，PID 38012。
- 旧版已移入废纸篓：`/Users/11169285/.Trash/BarFold.app`（0.2.1，固定身份）；这是回滚位置。
- 新版构建：`scripts/build.sh --local-signed`，退出码 0；产物 `release/0.2.1/BarFold.app`；`codesign --verify --deep --strict` 退出码 0，Authority `BarFold Code Signing`，非 ad-hoc。
- 安装：`ditto` 到 `/Applications/BarFold.app` 退出码 0；再次 verify 退出码 0，版本 0.2.1、Bundle ID 一致。
- 构建临时钥匙串已清理；`security list-keychains -d user` 仅剩 `login.keychain-db`。
- 启动：`open` 退出码 0；新实例 PID 15001，路径 `/Applications/BarFold.app/Contents/MacOS/BarFold`；`permissions status` 退出码 0，`axTrusted=true`；`collapsed=false`。
- 未修改 TCC/设置/panelEnabled；未运行 e2e/tests/GUI/AX 按压。真实交互仍未验证。

### 0.22 阶段 P0 准入：诊断（2026-11-30）

- 依据：`docs/superpowers/plans/2026-11-30-notch-panel-ux-diagnostics.md`。修正后的计划允许面板在 `hover`、点击箭头 `click`、`hotkey` 三种主动展开后显示；排除 CLI、设置页、启动恢复、菜单展开和 `hover-simulate`。本阶段只做诊断，不改显示行为。
- 允许修改文件：新建 `Sources/BarFoldApp/Panel/NotchPanelDiagnostics.swift`；修改 `NotchPanelCoordinator.swift`、`NotchPanelController.swift`、`MenuBar/ProbeService.swift`、`AppDelegate.swift`、本进度文档。
- 步骤：定义诊断/加载结果类型 → 控制器上报 ready/empty/permissionDenied/timedOut/failed → 协调器记录跳过原因与事件 → `doctor` 增加 `panel` 检查 → 必要编译。
- 验证：只运行 `swift build -c debug`；不运行 e2e、App、CLI、GUI、AX、真机实验、`swift test`。用户限制下不新增/不运行单测，因此 TDD 的 RED/GREEN 测试阶段无法执行；本阶段以编译和代码路径核对为准，运行时仍为 `unverified`。
- 事件日志不写图标标题、App 名、AX identifier 或原始 JSON；`panel` 检查不得让 `doctor.ok` 变红。

### 0.23 阶段 P0 结果（2026-11-30）

- 新增 `NotchPanelDiagnostics.swift`：`NotchPanelDiagnostic`（outcome/at/itemCount/elapsedMs/axTrusted/menuOpen/detail）与 `NotchPanelLoadOutcome`；JSON 只含计数、布尔与原因。
- `NotchPanelController` 在 ready/empty/permissionDenied/failed/3s timeout 时只上报一次结果；指针离开/关闭不上报，避免把取消写成失败。P0 不改变窗口行为。
- `NotchPanelCoordinator` 在面板关闭时不写 `last`，由顶层 `enabled=false` 表示；启用后记录 notUserExpansion/collapsed/noToggle/noNotchScreen/permissionDenied/menuOpen 等原因；事件 `panel_attempt` / `panel_result` 不含标题/ID；`diagnosticJSON()` 暴露 enabled/axTrusted/notchScreenCount/otherManagers/last。
- `ProbeService.doctorData()` 新增 `panel` 检查：关闭时 pass、无刘海/未授权/空/超时/失败为 warn，永不 fail。
- 必要编译：`swift build -c debug`，退出码 `0`；输出仅既有 `activateIgnoringOtherApps` 弃用警告，无 error。
- `not-run`：e2e、App、CLI、GUI、AX、真机、`swift test`。真机 `doctor` 输出、真实超时/空项/权限切换仍 `unverified`。

### 0.24 阶段 P1 准入：面板 UX（2026-11-30）

- 依据修正后的计划：面板在 `hover`、点击箭头 `click`、`hotkey` 三种用户主动展开后显示；排除 CLI、设置页、启动恢复、`menu` 展开和 `hover-simulate`。不改变自动收回武装规则。
- 允许修改文件：`Panel/NotchPanelModel.swift`、`NotchPanelView.swift`、`NotchPanelController.swift`、`NotchPanelCoordinator.swift`、`NotchPanelActionService.swift`、`NotchPanelDiagnostics.swift`、`NotchScreenReader.swift`、`UI/MenuBarItemsView.swift`、`UI/SettingsView.swift`、`AppDelegate.swift`、`README.md`、`CHANGELOG.md`、本进度文档。
- 步骤：身份/重复项区分 → 状态与可读错误 → 关闭/键盘/VoiceOver/滚动/菜单互斥 → 设置状态行与触发文案 → 必要编译。空结果沿用既有约束：不建窗，加载壳已出现也直接关闭；空项只在 doctor/设置状态可见。
- 布局：caption 改为 11pt，tile 64×58、图标 28×28；面板高度按状态 112/148/168pt 并顶边锚定，不再用 112pt 裁切 caption。浅/深色沿用现有 material，不新增动画；减少动态下无额外动效。
- 动作：`AXUIElementPerformAction` 返回成功只算 `.sent`，不以菜单层 101 作为目标菜单成功的充分证据；最多一次、不重试、串行、关闭时作废迟到回调。保留离屏/刘海/ordinal/重复身份拒绝。
- 验证：只运行 `swift build -c debug`；不运行 e2e、App、CLI、GUI、AX、真机实验、`swift test`。e2e 的退出当前 App/覆盖 release 副作用留给主代理授权处理。用户限制下不新增/不运行单测，TDD 的 RED/GREEN 测试阶段无法执行；以编译与代码路径核对为准，运行时仍 `unverified`。

### 0.25 阶段 P1 结果（2026-11-30）

- 触发：`NotchPanelCoordinator.allowedTriggers = ["hover", "click", "hotkey"]`；CLI/设置/启动恢复/`menu`/`hover-simulate` 被记录为 `notUserExpansion` 且不显示。未改 `AutoCollapseController.arm()`。
- 身份：`NotchPanelItem` 区分 `sourceID`（AX 动作）与 `id`（displayID）；重复 source ID 不再被静默丢弃，全部显示为不可用；同 App 多项用 `bundleOrdinal`/caption 区分；动作层拒绝重复身份并使用 `sourceID`。
- 状态/错误：权限、3s 超时、读取失败显示可读状态面板；权限状态提供“打开系统设置”，超时/失败提供一次手动重试；空结果仍不建窗，加载壳已出现也直接关闭。关闭按钮、Esc、失焦、指针离开、菜单互斥与生命周期关闭保留。
- 布局/可访问性：caption 11pt、tile 64×58、图标 28×28；loading 112pt、ready 148pt、状态 168pt，窗口顶边固定；增加滚动指示/左右按钮、焦点/方向键/滚动跟随、VoiceOver 标签与不可用原因。
- 动作：`AXUIElementPerformAction` 成功只返回 `.sent`，不等待/不轮询菜单层 101，不重试；`isPerformingAction` + `actionToken` 串行并作废关闭后的迟到回调；失败/阻塞保留可读消息。离屏/刘海/ordinal/重复身份拒绝未放宽。
- 必要编译（最后一轮为本地化、168pt 状态高度、ready 上报与菜单取消修正后）：`swift build -c debug`，退出码 `0`；仅既有 `activateIgnoringOtherApps` 弃用警告，无 error。
- `not-run`：e2e（`not-run: 由主代理处理退出当前 App/覆盖 release 的副作用授权`）、App、CLI、GUI、AX、真机、`swift test`。
- 仍 `unverified`：hover/click/hotkey 真机触发、面板实际位置/高度、焦点与 Esc、VoiceOver、滚动与鼠标滚轮、菜单互斥、多屏/全屏、AX 动作结果、浅/深色与减少动态真机表现。不能声称面板体验已通过。

### 0.26 阶段 P2 记录：刘海/离屏真机证据（未执行）

- 本阶段只记录协议，不改产品代码，不删除/放宽任何守卫。
- 待验证问题：U1 刘海遮挡/离屏项 AX 是否返回且稳定；U2 屏内隐藏项 AX 动作是否有效及菜单位置；U3 离屏项动作是否可达；U4 真实像素是否可得（不申请屏幕录制）；U5 刘海几何/锚点；U6 非激活面板 Esc/失焦/点击穿透。
- 纪律：只记录计数、布尔、frame、退出码、时间戳；不记录标题/App 名/AX identifier/原始 JSON；不移动真实图标、不写 `AXPosition`、不 warp 光标、不合成点击、不自动重试。
- 菜单层 101 只作观察，不作为目标菜单成功的充分证据；“菜单跟踪导致失败”仍是未证实假说。
- 状态：U1–U6 全部 `unverified`；没有原始记录，不声称任何刘海/离屏读取或操作可行。执行需要 GUI/AX/真实实例的单独授权，本轮未获授权，未执行。
- `not-run`：e2e、App、GUI、AX、真机实验、截图、`swift test`。

### 0.27 阶段 P3 记录：临时移动/光标位移（不实现）

- 决策：本轮不实现临时移动真实图标、合成 ⌘-拖拽、写 `AXPosition`、移动/抢走用户指针、申请屏幕录制、或 macOS 27 私有/未验证引擎绕过。没有相应代码改动。
- 原因：这些操作需要另行用户同意，且会改变用户布局/指针/权限边界；不能以删除 `isUnderNotch`/`isOnScreen`/ordinal/duplicate 守卫来替代验证。
- 未来前置条件（仅记录）：单独同意、独立设计与计划、快照与失败回滚、只在用户显式操作后执行、不重排已有图标、不改状态项顺序/预置位置、不新增未批准权限、真机验证与可读失败原因。
- `not-run`：构建、e2e、真机；本阶段无代码可编译。

### 0.28 阶段 P1 修复准入：超时/滚动/权限撤销（2026-11-30）

- 代码事实（只读复核）：
  - `NotchPanelController.startReveal`（`NotchPanelController.swift:317-326`）在 150ms 调 `showWindow(height:)`；`showWindow`（`:158-166`）立即取消 `loadDeadlineTimer` 并把 `isLoading=false`。加载壳出现后慢扫描的 3 秒 deadline 失效，`isActive` 也不再因 pending 保持 hold。
  - `NotchPanelView.scroll`（`NotchPanelView.swift:138-147`）只遍历 `availableItems`，所有行不可操作时左右按钮没有目标；`model.items.count > 9`（`:101`）是固定阈值，窄屏溢出时可能不显示控件；控件叠在 ScrollView 上还可能遮挡边缘瓦片。
  - `NotchPanelModel.load`（`NotchPanelModel.swift:116-120`）只在加载开始时检查 `AXIsProcessTrusted()`；面板已显示后撤销授权，旧行仍显示为可操作。`NotchPanelActionService` 虽在动作前再次检查，但 UI 不会转权限说明。
- 允许修改：`Panel/NotchPanelController.swift`、`NotchPanelView.swift`、`NotchPanelModel.swift`、本进度文档。必要时仅在这些文件内调整；不改离屏/刘海/ordinal/重复身份守卫，不新增权限/依赖/CLI。
- 修复步骤：
  1. 拆分“加载壳显示”和“终态显示”：壳显示保留 `isLoading`、deadline、token、pendingAnchor 与 auto-collapse hold；ready/empty/permissionDenied/timedOut/failed/关闭才释放定时器并结束 pending。检查 pointer tick 与 retry，迟到结果不得复活。
  2. 滚动目标改为全部 `model.items`（含仅展示行）；用真实内容/视口宽度判断溢出，控件放在 footer 而不是覆盖瓦片；键盘焦点仍只落在可操作项。
  3. 在已有 0.25s pointer timer 上低成本检查 AX 信任；撤销后作废 load/action token、清空旧行、转权限说明或关闭；不主动请求权限，不发送未授权动作。
- 验证：只运行 `swift build -c debug` 与 `git diff --check`；e2e `not-run`（用户明确暂时跳过，副作用留给主代理）；不运行 App/CLI/GUI/AX/真机/`swift test`。TDD 测试阶段因用户限制不执行，以编译与代码路径核对为准；运行时仍 `unverified`。

### 0.29 阶段 P1 修复结果（2026-11-30）

- **超时/加载壳**：`showWindow` 增加 `terminal` 参数；150ms 只显示 loading 壳，保留 `isLoading`、3s deadline、load token、`pendingAnchor` 与 auto-collapse hold；只有 ready/empty/permissionDenied/timedOut/failed/关闭才 terminal 释放定时器。`cancelPendingLoad` 在壳已存在时改为关闭，避免留下无 deadline 的孤儿 loading 窗；retry 重新开始 deadline，迟到扫描仍被 `loadToken` 拦截；壳/重试期间指针在面板内也视为停留，不会因鼠标移到 Retry 按钮而取消加载。
- **滚动**：`scroll` 目标改为全部 `model.items`（含仅展示行）；改用 `PanelViewportWidthKey`/`PanelContentWidthKey` 测量真实内容与视口宽度判断溢出，不再用固定 `>9`。左右按钮移到 footer，不覆盖瓦片；仅 `ready && hasOverflow` 时显示，带 VoiceOver label。键盘焦点/方向键仍只遍历 `availableItems`，不可操作行可滚动查看但不可激活。
- **权限撤销**：`NotchPanelModel.setPermissionDenied()` 递增 load token、清空旧行并转权限态；`tickPointer` 在已有 0.25s timer 上检查 `AXIsProcessTrusted()`，撤销时作废 action token、停止 pending 动作、转权限说明或关闭；`activate` 与 `NotchPanelActionService` 在动作执行前再次检查，但不调用授权请求接口。
- 必要编译：`swift build -c debug` 退出码 `0`；只有既有 `activateIgnoringOtherApps` 弃用警告，无 error。`git diff --check` 退出码 `0`。
- `not-run`：e2e（用户明确暂时跳过，`not-run`；退出当前 App/覆盖 release 的副作用留给主代理）、App、CLI、GUI、AX、真机、`swift test`。
- 仍 `unverified`：loading 壳与 3s 超时的真实时序、滚动溢出测量在窄屏/多屏的实际表现、footer 按钮鼠标/VoiceOver 可达性、权限撤销瞬间的 UI 切换与动作竞态、面板位置/高度、焦点/Esc、多屏/全屏、AX 动作结果。未声称真机通过。

---

## 1. 本次修订改了什么

上一稿偏离了用户已确认的方案与执行限制，本稿删除/修正：

- 删除了所有测试任务、测试脚本改动、验收阶梯与“独立评审/自检”。
- 删除了新增的 ⌥-点击、悬停刘海、右键菜单项等触发方式。
- 删除了 `panel.*` CLI 命令、`ControlProtocol` 字段、`BarFoldCLI` 改动、`ProbeService` 诊断改动。
- 删除了自定的面板宽度/高度/延迟/超时/行高等数值，以及据此写的 UX 决策。
- 修正了 v1 冲突的说法：这是一个需要权限的聚合面板，落在 `AGENTS.md` 第 9 条的 v1 排除项里；不能通过改名绕过，必须先由用户批准版本范围。
- 修正了“避开刘海”的说法：如果只能先展开、再点图标原位置，那**不满足**原意，只是降级方案，必须重新征求用户意见。
- 修正了图标说法：真实像素未知；若拿不到，可以使用可识别的 App 图标，但必须明确标为**替代图**，不能当作原图；没有把“禁用 App 图标”写成用户决定。
- 修正了技术路径：不预设“只能用 AXPress”，也不预设“合成点击一定禁止”；AX 动作、打开菜单、合成点击都只是待验证候选，按 P0 证据选择。
- 明确：GUI、AX、真实运行实例的操作需要单独授权；未授权不执行。

---

## 2. 当前状态

- 已修改源码；未修改测试、脚本、`AGENTS.md`。历史段落中的“未改源码/未构建/功能未实现”描述的是当时的检查阶段，当前状态以本节和 0.12 为准。
- 2026-11-30 做了三次同范围最小核查（首次、已授权后重试、开关打开后再次重试）。三次均未执行 `collapse`/`expand`；第三次只调用一次 `items list`，前两次使用 `status` + `items list`。
- 之后经用户明确许可，用正常 `quit` 退出并用 `open` 重启 `/Applications/BarFold.app` 一次（未使用 `kill`），读取一次 `permissions status`，并把折叠态从展开恢复为收起。
- 已执行最终 `swift build -c debug`，退出码 `0`；未运行 tests、e2e、GUI、截图、AX 授权或模拟输入。
- 未提交；工作树包含源码修改与 `Sources/BarFoldApp/Panel/` 新文件，详见 0.12。
- 面板代码已实现（默认关闭）；0.19 起为菜单栏下方紧凑横向图标条。隐藏项读取已通过一次（14 项，见 0.10），真实操作与真实像素仍为 `unverified`，不能声明功能已可用。

---

## 3. 真实阻塞

1. **仓库 v1 口径尚未修订**  
   用户已批准该功能作为 v1 之后的可选升级；但 `AGENTS.md` 第 9 条和 `README.md:99` 仍把“聚合浮窗（需要权限）”排除在 v1 外，文档尚未修订。代码默认关闭、不发布；不能把改名当解决方案。

2. **读取已通过；操作与稳定性仍未验证**  
   2026-11-30 重新添加授权后：`permissions status` 返回 `axTrusted=true`；一次 `items list` 返回 14 个隐藏项（总项 23，可管理 19，可见 5）。单次读取内 ID 唯一，能枚举。
   仍未验证：
   - 隐藏项能否从面板操作（AX 动作 / 打开菜单 / 合成点击）；
   - 菜单会出现在哪里、能否关闭；
   - 真实图标像素是否可得；
   - 跨读取/跨启动的稳定性（只读了一次，没有重复评测）。
   因此：
   - AX 是否还能读到被遮挡/挤出的项、身份是否稳定：**未评估**。
   - 能否从面板操作（AX 动作 / 打开菜单 / 合成点击）：**未评估**。
   - 真实图标像素是否可得：**未评估**；屏幕捕获可能需要额外权限，被遮挡区域是否渲染也未知。
   在这些问题有原始记录前，不能承诺“全量功能可以完成”。

3. **“先展开再点原位置”不是答案**  
   如果最终只能这样做，它没有满足“在刘海下方处理隐藏图标”的原意；必须向用户说明并重新确认，不能包装成交付。

4. **授权边界**  
   本轮先后授权了 CLI 的 `status` / `items list` / `permissions status`、必要的折叠/恢复，以及一次正常的 `quit` + `open` 重启；仍未授权 GUI、AX 按压、模拟输入或进一步的真实实例操作。后续这些动作仍需单独授权。

5. **仓库强制 e2e，但本次不能跑**  
   `AGENTS.md` 要求 UI/交互改动后跑 `scripts/e2e.sh`；该脚本会启动真实 App 并依赖真实菜单栏/AX。本次未获桌面授权，未运行；后续也不能在没有授权时声称通过。

6. **用户明确不做评测/评审**  
   不做基线评测、专项评测、单元测试或独立评审；只在全部代码完成后做一次必要编译。发布前仍需面对仓库强制的 e2e gate，这属于仓库要求，不是新增评测。

---

## 4. 下一步

1. 版本范围已按用户批准记录；`README.md` / `AGENTS.md` 的修订仍未执行（不在本次代码范围），所以不能发布。
2. 代码已实现并通过最终必要编译；下一步若继续，需要用户授权真实实例交互验证与仓库强制 e2e。未授权不执行。
3. 真实交互验证前，U2/U3（操作）、U4（真实像素）、U5（刘海几何）、U6（面板焦点）、多屏/全屏与自动收回时序仍为 `unverified`；不能声明面板已可用。
4. 若运行验证发现读取/操作/焦点问题，停止并回报；不通过改测试或伪造成功绕过。
5. 未运行 e2e 前，不发布、不声称完成；不新增入口或 CLI。

---

## 5. 当前未验证清单

- **AX 读取：已通过一次（2026-11-30 重新添加授权后，14 个隐藏项）；跨读取稳定性未判定。**
- 展开后被遮挡/挤出可视区的项，AX 是否返回、是否稳定。
- 这些项能否被操作；操作后菜单出现在哪里、能否关闭。
- 真实图标像素是否可得；若不可得，替代图是否可接受。
- 刘海屏资格与锚点如何稳定取得。
- 面板窗口的 Esc、失焦、点击穿透行为。
- 多屏、无刘海屏、全屏 App 下是否应显示。
- 面板可见时与自动收回、菜单层的时序。

除已注明的一次 AX 读取外，其余为 `unverified`；没有证据前不写成“应该可以”。

### 0.30 阶段 P1（网格）准入：紧凑多行网格（2026-11-30）

- 依据：`docs/superpowers/plans/2026-11-30-notch-panel-grid-menu.md` §6；用户本轮补充口径：单元约 32–36pt、图标约 18–22pt，常规全显，严格无滚动/无分页，极端高度写明未显示数量，空间不足时布局不得强行至少一行造成越界。
- 允许修改：新建 `Sources/BarFoldApp/Panel/NotchPanelGridLayout.swift`；修改 `Panel/NotchScreenReader.swift`、`Panel/NotchPanelView.swift`、`Panel/NotchPanelController.swift`、`Panel/NotchPanelCoordinator.swift`、`UI/MenuBarItemsView.swift`、本进度文档；同步修改计划中与用户口径冲突的 P1 数值段落。
- 明确不改：`AGENTS.md`、`README.md`、`CHANGELOG.md`、`Package.swift`、`ControlProtocol.swift`、`BarFoldCLI/`、`scripts/`、`Tests/`、菜单/动作/身份逻辑文件；不新增第四种触发、CLI/协议字段、设置 key、TCC 权限或依赖；不移动图标、不写 `AXPosition`、不写 `layout.json`、不启动 App、不操作 GUI。
- 实现口径：单元 34×34、图标 20、间距 4、内边距 8、footer 18；列由可用宽度算，行由可用高度算；容量不足显示“还有 N 个未显示”；容量为 0 时不建网格、不强行一行；名称只在 hover/键盘聚焦时于单行 footer 出现，不常驻 caption；瓦片继续是 App 替代图，footer 常驻“App 替代图”。
- 键盘/无障碍：四向键按网格移动、边界停住不循环；Return 触发聚焦的可操作项，Space 由 `Button` 原生处理；Esc 继续由 `NotchPanelWindow.cancelOperation`；不可用项可聚焦、无 button trait、读出原因；同一 App 多图标在 label 中带序号。
- 权限、自动收回、身份/离屏/刘海/ordinal/重复守卫保持不变；点击外部关闭沿用现有 resign-key/指针离开路径，不新增全局事件监听或权限。
- 验收层级：L0 `swift build -c debug` + `git diff --check` + `rg` 静态核对；L4 真机网格/焦点/VoiceOver 为 `unverified`；e2e `not-run`（退出当前 App/覆盖 release 的副作用未获授权）。
- 旧计划中的 52/44/40 三档单元、`nameStripHeight` 常驻名称栏与 112/148/168 固定高度，在本轮按用户口径作废，计划文字同步修订。

### 0.31 阶段 P1（网格）结果（2026-11-30）

**改动文件（本阶段）**

- 新增 `Sources/BarFoldApp/Panel/NotchPanelGridLayout.swift`：纯几何；34×34 单元、20pt 图标、4pt 间距、8pt 内边距、18pt footer；最多 10 列；列/行/容量/未显示数量/面板尺寸全部由可用宽高计算，容量为 0 时不建网格、不强行一行。
- 修改 `Sources/BarFoldApp/Panel/NotchScreenReader.swift`：新增 `NotchPanelGeometry`、`availableContentSize(for:on:)`、`panelFrame(for:contentSize:)`；面板顶边固定在菜单栏下 4pt，左右/底部夹在屏幕与可用区域内，不覆盖菜单栏。
- 修改 `Sources/BarFoldApp/Panel/NotchPanelView.swift`：删除 `ScrollView`/`ScrollViewReader`/滚动按钮/常驻 caption/大瓦片；改为固定多行 `LazyVGrid`；名称只在 hover/键盘聚焦时显示在单行 footer；焦点描边；四向键按网格移动并停住；Return 触发、Space 走 `Button` 原生；不可用项可聚焦并读出原因；footer 常驻“App 替代图”和未显示数量。
- 修改 `Sources/BarFoldApp/Panel/NotchPanelController.swift`：`present` 改收 `NotchPanelGeometry`；加载 240×56、状态 340×148、ready 按 `layout.panelSize` 设帧；窗口已存在时更新 frame 与 `rootView`；不再使用固定 112/148/168pt。
- 修改 `Sources/BarFoldApp/Panel/NotchPanelCoordinator.swift`：构造并传入 `NotchPanelGeometry`，不再传固定 anchor。
- 修改 `Sources/BarFoldApp/UI/MenuBarItemsView.swift`：面板设置文案改为“多行网格、无滚动/分页、名称悬停/聚焦显示、空间不足写明未显示数量”。
- 修改计划 `docs/superpowers/plans/2026-11-30-notch-panel-grid-menu.md`：把 52/44/40 三档大单元、`nameStripHeight`、112/148/168 固定高度改为 34/20 紧凑口径；补 `maxColumns = 10`、`minimumPanelWidth = 160`；P2 代理菜单改为“方向已批准、证据门禁与 README/AGENTS 修订仍由主代理执行”，本阶段不实现。
- 修改本进度文档：追加准入 0.30 与本结果 0.31。

**关键实现与边界**

- 触发集合仍为 `hover`/`click`/`hotkey`；未加第四种入口、CLI、协议字段或设置 key。
- 权限、自动收回 hold、离屏/刘海/ordinal/重复身份守卫未改动；`NotchPanelActionService` 未改；不移动图标、不写 `AXPosition`、不写 `layout.json`、不申请屏幕录制/输入监控。
- 点击外部关闭沿用现有 resign-key 与指针离开 2s 路径，未新增全局事件监听（全局监听会引入新权限路径）。
- 面板宽度按实际列数收缩（少量图标时约 160–200pt），常规 14 个图标约 10 列 2 行、宽约 392pt；不是 52×52 大卡片。
- 极端高度：`rows = 0` 时 `capacity = 0`，视图显示“空间不足，还有 N 个未显示”，面板高度不超过可用高度。

**实际命令与原始结果**

```text
$ swift build -c debug
[3/6] Compiling BarFold NotchPanelView.swift
[4/6] Emitting module BarFold
[4/7] Write Objects.LinkFileList
[5/7] Linking BarFold
[6/7] Applying BarFold
Build complete! (2.17s)
build_exit=0
```

- 首次全量编译（本阶段代码后）另有一条由本阶段引入的 “initialization of immutable value 'notch' was never used” 警告，已删除该变量后复编；本阶段改动的文件此后都成功编译，最后一次编译无新增 error/警告。既有 `AppDelegate.swift:707 activateIgnoringOtherApps` 弃用警告仍在（非本阶段引入）。

```text
$ git diff --check
diff_check_exit=0

$ grep -nE "ScrollView|ScrollViewReader|scrollTo|scrollButton|chevron\.left|chevron\.right|Paging|pageCount" Sources/BarFoldApp/Panel/NotchPanelView.swift
（无匹配）
scroll_grep_exit=1

$ grep -rnE "AXPosition|CGEvent|CGDisplayStream|CGWindowListCreateImage|NSAppleScript" Sources/BarFoldApp/Panel Sources/BarFoldApp/MenuBar
NotchPanelActionService.swift:102  kAXPositionAttribute（既有只读）
MenuBarItemMover.swift:40/48/154/155（既有合成拖拽实现）
MenuBarItemCatalog.swift:280（既有只读坐标读取）
forbidden_grep_exit=0
```

- 本机没有 `rg`，计划中的 `rg` 检查用 `grep -nE` 等价执行并记录退出码。
- 本阶段未运行：`swift test`、`scripts/e2e.sh`、App/CLI、GUI、AX 真机、截图、基线/专项评测、独立评审、提交。TDD 的 RED/GREEN 因用户明确“不跑测试”而未执行；本轮只以编译与静态检查为准。

**仍未验证（unverified）**

- 真机面板的实际列/行、宽度/高度、全部图标是否可见；14 项与更多项的视觉密度。
- 极端高度/极窄宽度下“还有 N 个未显示”的可见性与裁切。
- hover/键盘聚焦名称、`.help` 提示、焦点描边的实际表现。
- 四向键边界、Return/Space、Esc、点击外部关闭的真实窗口行为。
- VoiceOver 对同 App 多图标的序号、不可用原因、焦点移动的读法。
- 浅色/深色、降低动态、多屏/全屏、换屏/睡眠时序。
- 面板与菜单层/自动收回的时序。
- P2 原生菜单是否出现在图标旁、能否关闭：无新证据，未实现；不能声明已完成。

### 0.32 阶段 P3 准入：身份、权限与不可用降级（2026-11-30）

- 依据：`docs/superpowers/plans/2026-11-30-notch-panel-grid-menu.md` 第 7 节。P1 已在现有工作区完成（未提交），本阶段只在其上追加，不回退 P1 的网格/名称栏/焦点改动。
- **目标**：把“能不能操作”从静态布尔改为带原因的能力判断；动作前重验目标身份和权限；不可用项可见、可读、不可误点；不删除离屏/刘海/ordinal/重复身份守卫。
- **允许修改文件**：`Sources/BarFoldApp/Panel/NotchPanelModel.swift`、`Sources/BarFoldApp/Panel/NotchPanelActionService.swift`、`Sources/BarFoldApp/MenuBar/MenuBarItemCatalog.swift`、`Sources/BarFoldApp/Panel/NotchPanelView.swift`、`Sources/BarFoldApp/Panel/NotchPanelController.swift`、本进度文档；计划文档只改 P3/P2 冲突处的范围文字。
- **接口**：`NotchPanelCapability`（`supported` / `unverified(reason)` / `blocked(reason)`）、`NotchPanelItem.capability`、`MenuBarTargetIdentity`、`MenuBarItemCatalog.resolveTarget(for:tolerance:)`。不新增权限、CLI、协议字段、设置 key、状态项、依赖。
- **已有保护的复用（只读核对）**：
  - `MenuBarItemCatalog.element(for:)` 已拒绝 `::n:` ordinal，并要求 AX 第二次遍历中唯一匹配；重复/缺失都返回 nil。
  - `NotchPanelActionService` 已在动作前检查 `AXIsProcessTrusted()`、离屏、刘海、重复 ID、已打开菜单、ordinal，并在执行前再次检查权限；不合成鼠标、不重试。
  - `NotchPanelController.tickPointer` 已在 0.25s 定时器上检查权限撤销，作废 load/action token、清空旧行并转 `permissionDenied`；`activate` 前再检查一次。
  - 缺口只有一项：解析到元素后没有比对“该元素是否仍属于同一 bundle、位置/宽度是否仍与扫描时一致”。本阶段只补这一处身份重验，不重复建层。
- **范围修订（对原计划）**：原计划 P3.1 把“在屏、非刘海、稳定且唯一”直接标为 `.supported`，P3.2 仍会发送一次 `AXPress`/`AXShowMenu`。该发送会把目标菜单开在原生菜单栏位置，用户已明确禁止“自动在顶部菜单栏打开”，且当前没有“菜单出现在面板图标旁”的任何证据。因此本阶段修订为：
  - 上述合格项保留 `.supported` 仅表示“身份与屏幕守卫通过、允许进入动作前的身份重验”，**不等于**已证明能在图标旁打开；
  - `NotchPanelActionService` 不再读取 `AXActionNames`、不再调用 `AXUIElementPerformAction`，不再有 `.sent` 分支；
  - 每次用户点击只在身份重验通过后返回明确的“图标旁打开未验证，本次未执行，也不会退回顶部菜单栏”提示；
  - 离屏/刘海项为 `.unverified(真实原因)`，重复/无稳定 ID 为 `.blocked(真实原因)`，均不可点；
  - P2 取得真机证据后，才允许把对应类别提升并重新接入一次动作；本阶段不实现 P2。
- **验收层级**：L0 编译 + `git diff --check` + 禁令静态检查；L4 真机权限撤销、身份变化、不可用项读法均 `unverified`。
- **e2e 决策**：`not-run`。原因沿用 11.3：会退出当前 App、覆盖 release 产物、短暂改变菜单栏状态；留给主代理授权。
- **不做的**：P2 真机试验、GUI/AX 真机、自动输入、申请授权、`swift test`、e2e、启动 App/CLI、改 AGENTS/README、提交、移动图标、写 `AXPosition`、合成点击、录屏。
- **验证诚实性**：用户限制不跑测试，TDD 的 RED/GREEN 无法执行；以编译、静态检查和代码路径核对为准，运行时能力仍为 `unverified`。

### 0.33 阶段 P3 结果（2026-11-30）

**已实现**

- **能力模型**（`NotchPanelModel.swift`）：新增 `NotchPanelCapability`（`supported` / `unverified(reason)` / `blocked(reason)`）；`NotchPanelItem.capability` 成为 `isAvailable`/`unavailableReason` 的唯一来源，旧的字段判断移入 `evaluate`，没有删除守卫。原因顺序：重复 ID → 无稳定 ID → 屏幕外 → 刘海遮挡。
- **能力矩阵**：
  - 在屏、非刘海、稳定、唯一 → `.supported`；只表示身份/屏幕守卫通过、可进入动作前身份重验，**不表示**已证明能在图标旁打开。
  - 屏幕外 / 刘海遮挡 → `.unverified(真实原因)`，保留展示、可聚焦、不可点。
  - 重复 / 无稳定 ID → `.blocked(真实原因)`，不可点。
  - 权限撤销 → 模型 `permissionDenied` + 清空旧行（复用 0.29 的 `setPermissionDenied`），不逐行存权限原因。
- **身份重验**（`MenuBarItemCatalog.swift`）：`element(for:)` 的唯一步骤抽为 `resolveElement`；新增只读 `resolveTarget(for:tolerance:)`，在返回前比较 `bundleID`，并把当前 frame 的 `minX/width` 与扫描时的 `globalX/width` 比较（容差 2pt）；ordinal、0/多个匹配继续拒绝。`MenuBarTargetIdentity` 带 `sourceID/bundleID/identifier/frame`。没有新增字段到 `MenuBarItemSnapshot`。
- **动作路径**（`NotchPanelActionService.swift`）：保留权限、离屏、刘海、重复、ordinal、菜单已打开的守卫；在动作前调用 `resolveTarget` 并再次校验当前屏幕/刘海；**删除** `AXActionNames` 读取与 `AXUIElementPerformAction` 发送，删除 `.sent` 分支。合格项最终返回 `.unsupported("尚未证明菜单会出现在图标旁；本次未执行，也不会退回顶部菜单栏打开")`，不会再在原生顶部位置打开目标。
- **界面**（`NotchPanelView.swift` / `NotchPanelController.swift`）：ready footer 常驻“App 替代图 · 图标旁打开未验证”，保留替代图标注；不可用项继续显示斜线/锁/重复标记并在 help/VoiceOver 读出原因；Controller 的提示改为“正在确认目标…”，只处理 `.unsupported` / `.blocked`。
- **权限撤销**：沿用 `tickPointer` 的 0.25s 检查（作废 load/action token、清空旧行、转权限态）与 `activate` 前检查；本阶段只把扫描完成时的权限复核加进模型，避免“扫描返回可信、完成时已撤销”仍显示旧行。

**实际命令与原始结果**

```text
$ swift build -c debug
[3/10] Compiling BarFold NotchPanelController.swift
...
[11/14] Compiling BarFold AppDelegate.swift
（仅既有 AppDelegate.swift:707 activateIgnoringOtherApps 弃用警告）
[14/15] Applying BarFold
Build complete! (3.63s)
build_exit=0

（注释措辞调整后复编）
$ swift build -c debug
[3/6] Emitting module BarFold
[4/6] Compiling BarFold NotchPanelActionService.swift
Build complete! (0.97s)
build_exit=0

$ git diff --check
diff_check_exit=0

$ grep -rnE "AXUIElementPerformAction|AXActionNames|AXPress|AXShowMenu|CGEvent|CGDisplayStream|CGWindowListCreateImage|NSAppleScript|AXPosition" Sources/BarFoldApp/Panel Sources/BarFoldApp/MenuBar
MenuBarItemMover.swift:40（既有注释）
MenuBarItemMover.swift:48/154/155（既有合成拖拽实现，非本阶段）
MenuBarItemCatalog.swift:350（既有只读坐标读取）
forbidden_grep_exit=0
```

- 本机没有 `rg`，上述检查用 `grep -nE` 等价执行。
- 面板/新动作路径已无 `AXUIElementPerformAction`、`AXActionNames`、`AXPress`、`AXShowMenu`；命中的 `CGEvent` 只在既有 `MenuBarItemMover`（图标拖拽功能），不是本阶段新增。
- 本阶段未运行：`swift test`、`scripts/e2e.sh`、App/CLI、GUI、AX 真机、截图、基线/专项评测、独立评审、提交。TDD 的 RED/GREEN 因用户限制未执行。

**仍不能操作的目标（P3 结束时的真实状态）**

1. 所有“图标旁菜单”都不可操作：无 P2 真机证据，点击合格项只得到“未执行/不会退回顶部菜单栏”的提示。
2. 屏幕外隐藏项：`.unverified`，展示但不可点；未证明菜单会出现在可交互位置。
3. 刘海遮挡项：`.unverified`，展示但不可点；未证明菜单会出现在可交互位置。
4. 重复 AX 标识项：`.blocked`，展示但不可点；无法唯一确认目标。
5. `::n:` ordinal 项：`.blocked`，展示但不可点；AX 二次遍历顺序与扫描排序不一致，拒绝猜目标。
6. 权限撤销后的旧行：直接清空转权限说明；不发送任何未授权动作。
7. 目标在扫描后移动、换 bundle 或消失：`resolveTarget` 返回“目标已变化/无法唯一确认”，不执行。

**仍未验证（unverified）**

- 真机权限撤销瞬间的清空/转态与动作竞态。
- 重复/ordinal/离屏/刘海项在真实 AX 下是否确实被 `resolveTarget` 拒绝（本轮无真机 AX）。
- 目标移动/换 bundle 的真实检测效果。
- VoiceOver 对能力原因的读法、footer 文案在浅/深色与窄面板下的可读性。
- 面板显示中打开菜单的互斥时序（本阶段不发送动作，无法真机触发）。
- 不能声明“真实目标已正确识别”“权限撤销 UI 已通过”“离屏/刘海项已可操作”。

### 0.34 P1 UX 修正准入：能力表达与信息区（2026-11-30）

- 触发事实（只读核对）：P3 已删除 `AXActionNames`/`AXUIElementPerformAction`，所有“图标旁菜单”均不可执行；但 `NotchPanelView` 仍用 `item.isAvailable` 渲染 `Button` 并给出“打开该图标的菜单”提示，等于把“身份核查通过”伪装成“可以打开菜单”。同时 footer 把“替代图 / 菜单未验证 / 完整名称 / 未显示数量 / 不可用数量 / 关闭 / Esc”塞进单行，在 160–392pt 宽、长名称、全受限或 hiddenCount>0 时互相挤压，空间不足数量可能被截断。
- 本阶段只修 UI 表达与信息区，不改能力判断、动作路径或安全守卫。
- 允许修改：`Sources/BarFoldApp/Panel/NotchPanelView.swift`、`Sources/BarFoldApp/Panel/NotchPanelGridLayout.swift`、本进度文档。明确不改：`NotchPanelModel.swift`、`NotchPanelActionService.swift`、`MenuBarItemCatalog.swift`、`NotchPanelController.swift`、触发/权限/自动收回/身份逻辑。
- 修正口径：
  1. **不再承诺菜单**：所有瓦片改为可聚焦的只读项，不再使用 `Button`、不再提供“打开菜单”的 hint/可点暗示；`.supported` 仅表示身份/屏幕守卫通过，不等于可打开菜单。
  2. **明确原因**：ready 常驻一行“只读：图标旁菜单尚未验证”；每项 hover/聚焦名称与 `.help` 追加该等级的真实原因；VoiceOver 的 value 对 `.supported` 与 `.unverified`/`.blocked` 分别读出“菜单未验证”或具体原因。
  3. **有界信息区**：新增固定 3 行信息区（容量/受限摘要、只读原因、替代图+名称），高度写入 `NotchPanelGridLayout` 的 chrome 并从可用高度扣除；容量不足行放在最上方并单独成行，使用 `layoutPriority` 与最小缩放，优先于名称/替代图，不被挤掉。
  4. **极端高度**：容量不足行位于面板最上方，面板被裁切时仍优先保留；“还有 N 个未显示”同时由布局几何保证不静默隐藏。
  5. **辨识度**：图标保持满不透明与可辨认；只有身份/屏幕受限项保留角标和轻微弱化，不把所有项统一灰化。
  6. **名称**：名称只在 hover/键盘聚焦时显示；`.help` 包含完整 App 名、同 App 序号、标题/描述与该等级状态，长名称在行内截断但 tooltip 完整。
- 保持：严格无滚动/无翻页；不新增权限、全局监听、CLI/协议/设置 key；不移动图标、不写 `AXPosition`/`layout.json`；不跑 GUI/AX/e2e/`swift test`；不提交。
- 验收层级：L0 `swift build -c debug` + `git diff --check` + 静态核对；L4 真机窄面板/VoiceOver/极端高度均 `unverified`。

### 0.35 P1 UX 修正结果：能力表达与信息区（2026-11-30）

**改动文件（本阶段）**

- `Sources/BarFoldApp/Panel/NotchPanelView.swift`：
  - 删除所有图标瓦片的 `Button`、`accessibilityHint("打开该图标的菜单")` 与可点卡片底；所有瓦片改为可聚焦只读项，无 button trait，不再承诺打开菜单。
  - 每个项的 `.help` 与 VoiceOver value 明确写出状态：`.supported` 为“图标旁菜单未验证，当前不可打开”；`.unverified`/`.blocked` 追加其真实原因并说明当前不可打开。
  - 新增固定 3 段信息区（共 56pt）：第 1 行容量/受限摘要（hiddenCount>0 时置顶、单独成行、warning 图标 + 加粗文本，最高 layoutPriority），第 2 行可换 2 行的“只读：图标旁菜单尚不可用（未验证）”，第 3 行“替代图 · 名称/提示”；名称行截断但 `.help` 提供完整 App 名、同 App 序号、标题与状态。
  - footer 缩减为关闭按钮 + `Esc`（非 ready 状态保留“只读；不会移动图标”），不再与数量/名称抢宽。
  - 图标保持满不透明；只有身份/屏幕受限项保留角标与 0.8 弱化，不以一律灰化作为捷径。
- `Sources/BarFoldApp/Panel/NotchPanelGridLayout.swift`：
  - `Result` 增加 `infoHeight`；chrome 由 `padding*2 + infoHeight + footerHeight` 组成，固定信息区高度真实参与容量/行数计算。
  - `infoHeight = 14*2 + 28 = 56`：容量行 14、可换 2 行的能力说明 28、名称/替代图行 14。
- `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`：追加 0.34 准入与本结果。

**未改动的 P3 工作**

- `NotchPanelModel.swift`、`NotchPanelActionService.swift`、`MenuBarItemCatalog.swift`、`NotchPanelController.swift` 均未改；能力判断、身份重验、权限守卫、动作路径保持 P3 状态。
- 没有新增权限、全局事件监听、CLI/协议/设置 key、滚动或翻页；没有移动图标、写 `AXPosition`/`layout.json`。

**实际命令与原始结果**

```text
$ swift build -c debug
[3/6] Emitting module BarFold
[4/6] Compiling BarFold NotchPanelView.swift
[4/7] Write Objects.LinkFileList
[5/7] Linking BarFold
[6/7] Applying BarFold
Build complete! (1.87s)
build_exit=0

$ git diff --check
diff_check_exit=0

$ grep -nE "ScrollView|ScrollViewReader|scrollTo|scrollButton|chevron\.left|chevron\.right|Paging|pageCount" Sources/BarFoldApp/Panel/NotchPanelView.swift
（无匹配）
scroll_grep_exit=1

$ grep -rnE "AXUIElementPerformAction|AXActionNames|AXPress|AXShowMenu|CGEvent|CGWindowListCreateImage" Sources/BarFoldApp/Panel Sources/BarFoldApp/MenuBar
MenuBarItemMover.swift:48/154/155（既有合成拖拽实现，非本阶段）
forbidden_grep_exit=0
```

- `Button` 在视图内只剩系统设置、重试与关闭按钮；图标瓦片已无 `Button`。
- 本机没有 `rg`，静态检查用 `grep` 等价执行。
- 本阶段未运行：`swift test`、`scripts/e2e.sh`、App/CLI、GUI、AX 真机、截图、专项评测、独立评审、提交。

**仍未验证（unverified）**

- 160pt / 392pt 宽下三行信息区的真实换行、截断与最小缩放；英文两行状态是否完整可读。
- 极端高度（信息区 56pt + footer 18pt 接近可用高度）时顶部容量行是否如预期保留、内容区裁切是否可接受。
- hover/键盘聚焦名称、`.help` 完整名称与序号、点击聚焦但不触发动作的真实手感。
- VoiceOver 对只读项（无 button trait）的读法、value 中的原因、同 App 多图标序号。
- 浅/深色、降低动态、多屏/全屏。
- 所有项仍不可打开图标旁菜单；本阶段只让界面如实表达，不改变这一事实，也不声称 P2 已完成。

### 0.36 阶段 P2 准入：图标旁真实代理菜单（2026-11-30）

- 依据：用户已明确批准“原生菜单无法定位到图标旁时，使用可信代理菜单”；本轮要求尽可能实现真实 AX 节点代理，不再把“先做真机专项评测”作为前置门禁。P1/P3 已落版并通过编译，本阶段只在其上追加，不回退 0.34/0.35 的信息区与只读表达。
- **用户批准 vs 仓库约束**：
  - 用户批准的是：只读目标 App 暴露的真实菜单节点，在图标附近用代理菜单呈现；用户显式选择真实菜单项后，执行该菜单项的真实 AX 动作。
  - `AGENTS.md` 继续不修改；面板扫描保持只读、不写布局、不移动图标、不伪造屏幕外/刘海遮挡图标可操作、不新增权限。
  - 唯一写侧动作：用户从代理菜单选择某一真实菜单项后，对该 `AXMenuItem` 发送一次 AX 动作。绝不向菜单栏图标发送 `AXPress`/`AXShowMenu`，不打开原生菜单，不回退顶部，不合成鼠标/键盘事件，不写 `AXPosition`。
  - 若目标未暴露 `AXMenu` 子树、菜单读取不完整、层级/数量超限或绑定不唯一：明确 `.unavailable`，不展示猜测菜单，不发送动作。
- **技术路径（只读探测）**：读取目标 `AXMenuBarItem` 的 `AXChildren`，寻找 `AXMenu`；逐层读取 `AXMenuItem` 的标题/描述、`AXEnabled`、`AXHidden`、`AXMenuItemMarkChar`、`AXMenuItemCmdChar`/`Glyph`/`Modifiers`、`AXIdentifier` 与子菜单。用 `NSMenu` 在瓦片位置弹出代理壳，首行禁用说明“代理菜单（真实 AX 节点，非 App 原生菜单）”；真实分隔线、勾选、禁用、快捷键、多级子菜单按节点生成。
- **执行与安全**：用户选择后重查权限、重新解析唯一目标（bundle/frame 容差 2pt）、按 index path 重读菜单并校验标题/identifier/可用/无子菜单；仅对该真实菜单项检查 `AXPress` 并执行一次。成功只报告“已发送一次执行请求，未确认 App 的实际结果”，不写成目标动作已成功；失败不重试、不回退菜单栏图标。
- **焦点/生命周期**：代理菜单打开期间不关闭面板、不把自身 NSMenu 误判为“已有菜单打开”；关闭后把焦点还给面板。目标退出、权限撤销、菜单结构变化均如实提示。
- **敏感内容**：菜单标题/快捷键只在内存与界面中呈现，不写入 `EventLog`、诊断 JSON、进度文档或错误消息；本记录不包含任何真实菜单标题。
- **允许修改**：新建 `Sources/BarFoldApp/Panel/NotchPanelProxyMenu.swift`；修改 `NotchPanelActionService.swift`、`NotchPanelController.swift`、`NotchPanelModel.swift`、`NotchPanelView.swift`、`README.md`（仅第 102 行措辞）、本进度文档与计划文档。不创建 `NotchPanelMenuProbe.swift`；不改 `AGENTS.md`。
- **验收层级**：L0 `swift build -c debug` + `git diff --check` + 只读静态检查；真实菜单读取、NSMenu 焦点、菜单项执行结果、目标退出/权限撤销均为 `unverified`。
- **不做的**：App/GUI/AX 真机、e2e、`swift test`、新权限、录屏、合成输入、移动图标、写布局、提交。
- **TDD 说明**：用户明确不跑测试，RED/GREEN 无法执行；以编译、静态检查和代码路径核对为准，不声称真机通过。

### 0.37 阶段 P2 结果：图标旁真实代理菜单（2026-11-30，已被 0.38/0.39 取代）

> 历史记录：本节描述的代理菜单代码已按主代理复核决定删除，现行为见 0.38/0.39 的“真实菜单激活”。

**已实现（P2-B；P2-A 原生菜单仍未实现）**

- 新增 `Sources/BarFoldApp/Panel/NotchPanelProxyMenu.swift`：
  - 只读读取目标 `AXMenuBarItem` 的 `AXChildren`，寻找真实 `AXMenu`；再逐层读取 `AXMenuItem` 的标题/描述、`AXEnabled`、`AXHidden`、`AXMenuItemMarkChar`、`AXMenuItemCmdChar`/`Glyph`/`Modifiers`、`AXIdentifier` 和子菜单。
  - 递归支持多级菜单；超过 5 层、单层 120 项或 1.5s 读取 deadline 即整体返回 `.unavailable`，不展示不完整/猜测菜单。
  - 每个节点保留原始 index path 与读取时的真实 label/identifier，供选择时精确重绑定；隐藏项跳过但保留路径索引。
  - `NSMenu` 代理壳：首行禁用说明“代理菜单（真实 AX 节点，非 App 原生菜单）”；真实分隔线、`state = .on` 勾选、禁用项、`keyEquivalent` + 修饰键、递归子菜单；未命名真实节点显示占位并禁用，不伪造标题。
- 修改 `Sources/BarFoldApp/Panel/NotchPanelActionService.swift`：
  - `readMenu`：复用 P3 的权限、能力、离屏、刘海、重复、ordinal、已打开菜单、`resolveTarget` 身份重验（bundle/frame 容差 2pt），再读取真实菜单；不发送动作。
  - `performMenuItem`：用户选择后重查权限与目标身份，按 index path 重读并校验真实 label/identifier/`AXEnabled`/无子菜单；仅对该 `AXMenuItem` 检查 `AXPress` 并执行一次。
  - 成功只返回 `.sentUnconfirmed`，界面写“已发送一次执行请求；未确认实际结果”，不写成目标动作成功；失败不重试、不回退菜单栏图标。
  - 没有任何对菜单栏图标的 `AXPress`/`AXShowMenu`；不写 `AXPosition`、不合成输入、不启动 App。
- 修改 `NotchPanelController.swift`：
  - 点击 `.supported` 行先异步读取真实菜单；成功则在瓦片下方（扣除信息区高度后的真实网格坐标）弹出代理菜单；读取失败把该行标记为 `.unverified` 并显示真实原因。
  - `isProxyMenuOpen` 期间暂停指针关闭与“已有菜单打开”误判；`windowDidResignKey` 在代理菜单/动作进行中不关闭面板；菜单关闭后 `makeKey()` 归还焦点；`close` 取消菜单 tracking 并作废 action token；权限撤销时取消代理菜单。
  - 目标退出/权限撤销/重复 ID/ordinal/离屏/刘海仍由现有守卫拒绝。
- 修改 `NotchPanelModel.swift`：`capability` 可更新；新增 `markUnavailable(sourceID:reason:)`，读取不到真实菜单后该行变为只读并显示原因。
- 修改 `NotchPanelView.swift`：
  - `.supported` 行恢复为真正的 `Button`（打开代理菜单），其余行保持可聚焦只读；信息区常驻“代理菜单：真实 AX 节点，非原生；读取失败会降级”，并在有 `model.message` 时优先显示最新的读取/执行/失败反馈；每项 help/VoiceOver 写明代理菜单状态；`Return` 可打开当前聚焦的合格项。
  - 保留 0.34/0.35 的有界三行信息区、容量提示、替代图说明与无滚动布局。
- 修改 `README.md`：仅第 102 行“不复刻菜单”精确同步为“可读的真实 AX 菜单节点以代理菜单呈现，不伪造、不打开原生菜单”；保留其已有的未提交改动。`AGENTS.md` 未改。
- 修改计划文档：P2 改为已批准并立即实现的 P2-B；移除 P2-B 的“先做真机专项评测”门禁；P2-A 标为未实现；更新冲突表与验证矩阵。

**AGENTS 约束与用户批准的分界**

- 扫描仍只读：不写布局、不移动图标、不写 `AXPosition`、不申请屏幕录制/输入监控/新权限。
- 唯一写侧动作：用户从代理菜单显式选择真实菜单项后，对该 `AXMenuItem` 发送一次 `AXPress`；不向菜单栏图标发送打开菜单的动作，不在顶部原生位置打开目标菜单。
- 屏幕外/刘海/重复/ordinal 继续不可操作；不因为代理菜单而放宽任何守卫。
- `AGENTS.md` 未修改；README 仅精确同步一处。

**实际命令与原始结果**

```text
$ swift build -c debug
[3/11] Compiling BarFold NotchPanelModel.swift
[4/13] Compiling BarFold NotchPanelCoordinator.swift
[5/13] Compiling BarFold MenuBarItemCatalog.swift
[6/13] Compiling BarFold NotchPanelController.swift
[7/13] Compiling BarFold NotchPanelView.swift
[8/13] Compiling BarFold NotchPanelActionService.swift
[10/13] Compiling BarFold NotchPanelProxyMenu.swift
（仅既有 AppDelegate.swift:707 activateIgnoringOtherApps 弃用警告）
[14/15] Applying BarFold
Build complete! (1.97s)
build_exit=0

（后续焦点/超时/文案调整后复编）
$ swift build -c debug
[3/7] Compiling BarFold NotchPanelController.swift
[4/7] Compiling BarFold NotchPanelView.swift
Build complete! (3.01s)
build_exit=0

（增加代理菜单显示失败提示后复编）
$ swift build -c debug
[3/7] Compiling BarFold NotchPanelController.swift
[4/7] Emitting module BarFold
[5/7] Linking BarFold
Build complete! (2.23s)
build_exit=0

$ git diff --check
diff_check_exit=0

$ grep -rnE "AXUIElementPerformAction|AXActionNames|AXPress|AXShowMenu|CGEvent|CGDisplayStream|CGWindowListCreateImage|NSAppleScript|AXPosition" Sources/BarFoldApp/Panel Sources/BarFoldApp/MenuBar
NotchPanelActionService.swift:85  actions.contains(kAXPressAction)
NotchPanelActionService.swift:100 AXUIElementPerformAction(menuItem, kAXPressAction)
MenuBarItemMover.swift:40/48/154/155（既有拖拽实现，非本阶段）
MenuBarItemCatalog.swift:350（既有只读坐标读取）
forbidden_grep_exit=0
```

- `AXPress` 仅作用于 `AXMenuItem`（真实菜单项），不作用于菜单栏图标；没有新增 `CGEvent`/录屏/`AXPosition` 写入。
- 本机没有 `rg`，静态检查用 `grep` 等价执行。
- 本阶段未运行：App/CLI、GUI、AX 真机、e2e、`swift test`、截图、基线/专项评测、独立评审、提交。

**代码覆盖 vs 未验证**

- 已覆盖（代码路径）：真实菜单节点读取、分隔线/勾选/禁用/快捷键/多级子菜单生成、用户选择后的身份/权限重验、真实菜单项单次动作、读取失败降级、权限撤销取消菜单、目标退出/重复/ordinal/离屏/刘海拒绝、敏感内容不写日志。
- 未验证（unverified）：目标 App 是否在菜单未打开时通过 `AXChildren` 暴露 `AXMenu`；`AXMenuItem` 在菜单未打开时是否暴露 `AXPress`；非激活 App/非激活面板下 `NSMenu.popUp` 是否返回 true 并正常跟踪（返回 false 时界面提示“未显示、未执行”）；真实菜单的实际渲染/快捷键显示；子菜单展开/关闭；目标退出与权限撤销的真实时序；所有 App 的兼容性。

**当前仍不能操作/会如实降级的目标**

1. 目标未暴露可读 `AXMenu`：点击后标记“目标未暴露可读的菜单节点；未生成代理菜单”，该行转只读，不显示空菜单。
2. 菜单读取不完整/超层/超项/超时：整体不显示代理菜单，标记不可用。
3. 菜单项不暴露 `AXPress`：选择后返回“该菜单项不支持安全执行，未执行”。
4. 菜单项在打开后发生变化（label/identifier/enabled/子菜单）：拒绝并提示“菜单项已变化，未执行”。
5. 屏幕外、刘海遮挡、重复 ID、ordinal：继续保持原守卫，不可操作。
6. 未命名真实菜单项：显示占位并禁用，不猜测其功能。
7. 目标退出/权限撤销：读取或执行前拒绝；权限撤销时关闭代理菜单并转权限说明。

**结论**

- P2-B 代理菜单代码已接入并通过编译；它只使用目标 App 真实可读的 AX 菜单节点，用户显式选择后才对该真实菜单项执行一次动作。
- 不能声明“真实菜单一定可读”“菜单一定出现在图标旁”“目标动作成功”“真机已通过”；这些仍是 `unverified`。
- 未改 `AGENTS.md`、未新增权限、未移动图标、未写布局、未提交。

### 0.38 阶段 P2 修订准入：真实菜单激活（2026-11-30）

- **触发事实（主代理复核）**：上一版代理菜单依赖目标 App 在菜单未打开时通过 `AXChildren` 暴露 `AXMenu`，真实 App 多数不满足；用户实测点击后无法得到正常菜单。主代理决定不再保留代理路径。
- **用户已确认的取舍**：真实原生菜单只能出现在真实状态项所在位置；不再追求“面板瓦片旁”的菜单，也不复制/模拟菜单内容。旧“代理菜单/P2-B”路径作废。
- **本阶段目标**：点击面板中的合格图标 → 对真实状态项执行**一次** `AXPress`（真实点击行为，可打开菜单或自定义弹窗），否则 `AXShowMenu`；由目标 App 自己弹出真实菜单/弹窗。成功只表示“激活请求已发送”，不表示目标动作已完成。
- **保留全部安全守卫**：权限、`capability`、`onScreen`、`underNotch`、`duplicate`、`ordinal`、菜单互斥、`resolveTarget` 唯一匹配、bundle/frame ≤2pt、当前屏幕内、动作前权限复查。不写 `AXPosition`、不合成鼠标、不移动光标、不重试、不启动 App、不新增权限。
- **失败语义**：失败保留面板并在信息区显示原因，不 `markUnavailable`；成功立即 `close(reason:"menu")`，让目标 App 自己的菜单/弹窗获得焦点。
- **删除范围**：`Sources/BarFoldApp/Panel/NotchPanelProxyMenu.swift` 及所有 `NotchPanelProxyMenu*`、`readMenu`、`performMenuItem`、`presentProxyMenu`、`proxyMenuAnchor`、`isProxyMenuOpen` 等引用/文案。文件用 `mv` 移入 `~/.Trash/`，不直接 `rm`。
- **允许修改**：`NotchPanelActionService.swift`、`NotchPanelController.swift`、`NotchPanelView.swift`、`README.md`（仅第 102 行）、计划文档、本进度文档。`NotchPanelModel.swift` 只在需要删除代理专用 `markUnavailable` 时改动。不改 `AGENTS.md`、`Package.swift`、CLI、协议、脚本、`/Applications`。
- **验收层级**：L0 `swift build -c debug`；固定身份 `scripts/build.sh --local-signed` 与 `scripts/signing-check.sh`；真机菜单位置/popover/刘海/离屏/权限撤销/多屏均为 `unverified`。
- **不做的**：安装/替换 `/Applications`、启动 App、CLI、GUI、AX 真机、e2e、`swift test`、截图、基线/专项评测、独立评审、提交。
- **TDD 说明**：用户明确不跑测试，RED/GREEN 无法执行；以编译、签名检查和代码路径核对为准，不声称真机通过。

### 0.39 阶段 P2 修订结果：真实菜单激活（2026-11-30）

**已完成**

- `NotchPanelActionService.swift`：
  - 删除 `NotchPanelProxyMenuReadOutcome`、`NotchPanelProxyMenuActionOutcome`、`readMenu`、`performMenuItem` 及所有代理类型依赖。
  - 新增 `NotchPanelActivationOutcome`（`activated` / `blocked` / `failed`）与 `activate(item:screens:notch:)`。
  - 保留全部守卫：权限、`capability`、`onScreen`、`underNotch`、`duplicate`、`ordinal`、菜单互斥、`resolveTarget` 唯一匹配、bundle/frame ≤2pt、当前屏幕内、动作前权限复查。
  - 读取状态项 `AXActionNames`：优先 `kAXPressAction`（真实点击行为，可打开菜单或自定义弹窗），否则 `kAXShowMenuAction`；只执行一次。无动作/失败返回可读原因；成功只返回“已激活/请求已发送”，不写成目标动作成功。
  - 不重试、不合成鼠标、不移动光标、不写 `AXPosition`。
- `NotchPanelController.swift`：
  - 删除 `currentLayout`、`isProxyMenuOpen`、`proxySelectionMade`、`activeProxyMenu`、`proxyPresenter`、`presentProxyMenu`、`performProxySelection`、`proxyMenuAnchor`。
  - `activate(item)` 重验后执行一次真实激活；成功立即 `close(reason:"menu")`，让目标 App 的菜单/弹窗获得焦点；失败保留面板并在信息区显示原因，不 `markUnavailable`。
  - `tickPointer` / `windowDidResignKey` 恢复常规逻辑；保留 `isPerformingAction` 防重复点击。
- `NotchPanelModel.swift`：删除代理专用 `markUnavailable`，`capability` 恢复为 `let`。
- `NotchPanelView.swift`：`.supported` 行保持 Button，help/VoiceOver 改为“打开该图标的真实菜单/弹窗”；删除所有“代理菜单/真实 AX 节点/非原生”文案；受限行保持可聚焦只读；信息区首行仍是容量/受限数量，第二行显示最近失败反馈或“点击图标打开真实菜单”；footer/替代图说明保留；无滚动/翻页。
- `README.md`：仅第 102 行同步为“点击图标可打开该图标的真实菜单/弹窗，受限项会明确标注”；保留其它未提交修改。`AGENTS.md` 未改。
- 删除 `Sources/BarFoldApp/Panel/NotchPanelProxyMenu.swift`：已移动到 `~/.Trash/NotchPanelProxyMenu.swift.20261130-170140-47288`；`Sources` 中无代理菜单残留引用。

**实际命令与原始结果**

```text
$ swift build -c debug
[45/47] Linking BarFold
[46/47] Applying BarFold
Build complete! (18.24s)
build_exit=0
（仅既有 AppDelegate.swift:707 activateIgnoringOtherApps 弃用警告）

$ scripts/build.sh --local-signed
🔨 Building BarFold v0.3.0 (release)...
Build complete! (36.75s)
📦 Assembling release/0.3.0/BarFold.app...
🔏 Signing (local)...
   Identity: BarFold Code Signing
release/0.3.0/BarFold.app: replacing existing signature
✅ Built release/0.3.0/BarFold.app
local_signed_exit=0

$ scripts/signing-check.sh
🔎 Checking .../release/0.3.0/BarFold.app
   identity: BarFold Code Signing
   bundle id: com.haoran.BarFold
   CLI: Contents/Helpers/barfold
   Sparkle: embedded
   Sparkle EdDSA public key: present
✅ Signature checks passed.
signing_check_exit=0

$ git diff --check
diff_check_exit=0

$ grep -rn "NotchPanelProxyMenu|proxyMenu|readMenu|performMenuItem" Sources
（无匹配）

$ grep -rn "AXUIElementPerformAction|kAXPressAction|kAXShowMenuAction|CGEvent|AXPosition" Sources/BarFoldApp/Panel
NotchPanelActionService.swift:48/51/52/53（真实状态项动作名）
NotchPanelActionService.swift:69（对真实状态项执行一次动作）
（无 CGEvent/AXPosition）
```

- 未安装/替换 `/Applications`；未启动 App/CLI；未运行 GUI/AX 真机、e2e、`swift test`、截图、评测、提交。
- 固定身份沿用现有证书，未重建。

**仍为 unverified**

- 点击后目标 App 的真实菜单/弹窗是否出现、是否在真实图标处出现。
- 自定义 popover 的显示/关闭/焦点行为。
- 刘海遮挡、屏幕外、多屏/全屏、换屏时序。
- 权限撤销瞬间与目标退出竞态。
- 不同 App 是否提供 `AXPress` 或 `AXShowMenu`，以及真实 UI 的兼容性。

**当前限制**

- 真实菜单只能出现在真实状态项位置；不会出现在面板瓦片旁。
- 屏幕外、刘海遮挡、重复 ID、ordinal 项继续保持不可操作。
- 成功只表示激活请求已发送；不声明目标 App 的动作已完成。
- 未真机验证，不能声明“所有 App 都能打开真实菜单/弹窗”。

### 0.40 阶段 P0/P2 准入：移除自动拖拽与显式新图标移动（2026-12-03）

依据 `docs/superpowers/plans/2026-12-03-mouse-and-identity.md` 阶段 1（P0+P2）。本段只落版范围与验收，不改写此前记录。

**允许文件**

- `Sources/BarFoldApp/AppDelegate.swift`
- `Sources/BarFoldApp/Control/CommandRouter.swift`
- `Sources/BarFoldApp/MenuBar/MenuBarItemMover.swift`
- `Sources/BarFoldApp/MenuBar/MenuBarItems.swift`（拖拽几何的全局坐标；实际位于 `Sources/BarFoldProtocol/MenuBarItems.swift`）
- `Sources/BarFoldApp/UI/MenuController.swift`
- `Sources/BarFoldApp/Core/SettingsStore.swift`
- `Sources/BarFoldApp/UI/SettingsView.swift`
- `Tests/BarFoldTests/MenuBarItemsTests.swift`（仅受影响的几何调用/期望）
- `AGENTS.md`（不变量 15）、`README.md`、`CHANGELOG.md`
- 本进度文档

**行为**

1. 删除 `didLaunchApplicationNotification` / `startNewItemWatcher` / `autoHideNewItems` 的自动移动路径；启动 +6s 只播种基线，App 启动通知后扫描一次并在约 1.5s 后复查，不做周期轮询。
2. 同一新 id 需连续两次扫描确认；只统计当前可见组的 managed 项；菜单显示“新图标（N 个未隐藏）”，用户点“移入隐藏组”才移动，“暂时忽略”只清提示。
3. `startItemMove` / `startMove` 拒绝安全模式、鼠标键按下、已有菜单打开；实际拖拽前过滤仍不在目标组的目标；保留 2 次验证与 undo。
4. `MenuBarItemMover` 首次拖拽前记录 `CGEvent(source:nil)?.location`，成功/失败且鼠标键已松开时 `CGWarpMouseCursorPosition` 归位；事件序列与 40ms 步长不变。
5. `MenuBarDragGeometry.plan` 增加 `globalXByID`，source 与 targets 的 x 使用全局坐标（缺失回退 `item.x`）。
6. `autoHideNewItems` 默认 false、忽略历史 true；`settings set autoHideNewItems=true` 返回“自动移动已移除”；`showNewIconHint` 保留并更新设置文案。

**验收**

- 启动任意 App：光标零移动、零合成鼠标事件。
- 新图标出现：菜单出现提示，不移动。
- 点击“移入隐藏组”：一次可预期移动；结束后光标归位；失败有可读原因、可 undo。
- 非主屏：source/targets 使用全局 x，光标不跑到主屏。
- `swift build -c debug` 通过。

**验证边界**

- `scripts/e2e.sh`、`swift test`、App/CLI/GUI/AX 真机、截图：**not-run**（用户明确禁止；本轮只做静态编译与代码路径核对）。
- 不安装/替换 `/Applications`，不提交，不动正在运行的 0.3.0 构建。

### 0.41 阶段 P0/P2 结果：移除自动拖拽与显式新图标移动（2026-12-03）

**实际改动**

- `AppDelegate.swift`：`didLaunchApplicationNotification` 只调用 `router.handleAppLaunched()`（扫描提示）；注入 `router.isSafeMode` / `router.isMenuOpen`；接线 `newItemHintCount` / `newItemHintTitles` / `onMoveNewItems` / `onDismissNewItems`。启动仍调用 `router.startNewItemWatcher()`，但该方法现在只播种基线。
- `CommandRouter.swift`：删除 `autoHideNewItems()` 与所有自动 `startItemMove`；`handleAppLaunched` 在 +2.5s 扫描、+4.0s 复查，`startNewItemWatcher` 在 +6s 播种；新增连续两次扫描确认的待处理集合、`pendingNewItemCount` / `pendingNewItemTitles` / `movePendingNewItems` / `dismissPendingNewItems`；`startItemMove` 拒绝安全模式、鼠标键按下、非自身菜单打开；`startMove` 再次复查三项并在扫描后过滤已不在目标组的 id；undo 被拒绝时回填条目。
- `MenuBarItemMover.swift`：新增 `inputBusy`；拖拽前记录 `CGEvent(source:nil)?.location`，`defer` 在成功/失败路径用 `CGWarpMouseCursorPosition` 归位（仅 `pressedMouseButtons == 0`）；`plan` 调用传入 `scan.globalXByID`；事件序列与 40ms 步长未改。
- `MenuBarItems.swift`（协议层）：`MenuBarDragGeometry.plan` 增加 `globalXByID`，source、targets 排序/落点与 side 判定使用全局 x，缺失回退 `item.x`。
- `MenuController.swift`：新增 `newItemHintCount` / `newItemHintTitles` / `onMoveNewItems` / `onDismissNewItems` 与 `isMenuOpen`；`showNewIconHint` 且 count>0 时插入“新图标（N 个未隐藏）”子菜单（移入隐藏组/暂时忽略）及 tooltip。
- `SettingsStore.swift`：`autoHideNewItems` 恒为 false 并写回；历史 true 被忽略；`apply` 对 true 抛出“自动移动已移除”，false 作为 no-op；`showNewIconHint` 保留。
- `SettingsView.swift`：文案改为“新图标只会在箭头菜单提示，点一次才移动，不会自动接管鼠标。”
- `Tests/BarFoldTests/MenuBarItemsTests.swift`：几何测试传入 `globalXByID`，新增副屏全局 x 用例（source 2212 / destination 2180）。
- `AGENTS.md` 不变量 15、`README.md`、`CHANGELOG.md`（未发布段）同步，不再宣称自动移动。

**实际命令与原始结果**

```text
$ swift build -c debug
[6/9] Linking BarFold
[8/9] Applying BarFold
Build complete! (1.97s)
build_exit=0
（仅既有 AppDelegate.swift:720 activateIgnoringOtherApps 弃用警告）

$ swift build --build-tests -c debug
[13/14] Linking BarFoldPackageTests
Build complete! (6.05s)
build_tests_exit=0
（只编译测试目标，未运行 swift test）

$ git diff --check
diff_check_exit=0

$ grep -rn "autoHideNewItems" Sources
SettingsStore.swift（仅兼容键、默认 false、true 抛错）
（无自动消费者）

$ grep -rn "startItemMove\|movePendingNewItems\|handleAppLaunched\|startNewItemWatcher" Sources/BarFoldApp
AppDelegate.swift:270 startNewItemWatcher（仅播种）
AppDelegate.swift:460 handleAppLaunched（仅扫描）
AppDelegate.swift:482 movePendingNewItems（菜单显式动作）
AppDelegate.swift:542 startItemMove（设置页显式移动）
CommandRouter.swift:322 startItemMove（CLI items.move）
CommandRouter.swift:434 startItemMove（显式 undo）
CommandRouter.swift:526 movePendingNewItems → startItemMove
（无启动/后台自动调用）

$ grep -rn "CGEvent\|CGWarpMouseCursorPosition" Sources/BarFoldApp
MenuBarItemMover.swift:51/77/171/175/176（只在 mover；记录/归位/拖拽事件）
（其余文件无 CGEvent）
```

- 未运行 `scripts/e2e.sh`、`swift test`、App/CLI/GUI/AX 真机、截图、安装/替换 `/Applications`；未提交；未动正在运行的 0.3.0 构建。

**仍为 unverified**

- 真机上启动/App 启动时是否真的零光标移动（本轮只做静态路径核对）。
- 两次扫描确认在真实 App 启动时序下是否总能命中；+2.5s 前出现的图标可能只被播种。
- 菜单提示的实际渲染、子菜单 tooltip、键盘/VoiceOver 操作。
- `CGWarpMouseCursorPosition` 归位在真实拖拽后的观感与副屏坐标。
- 失败路径（权限撤销、目标消失、菜单仍打开）在真机上的可读错误与 undo 行为。
- 新图标若出现在隐藏组，本轮按计划不提示；“只统计当前可见组”的产品预期仍需用户确认。

### 0.42 阶段 P1 准入：指纹身份解析（2026-12-03）

- 依据：`docs/superpowers/plans/2026-12-03-mouse-and-identity.md` 阶段 2（P1）。用户截图显示 16 项中 15 项标为“缺少稳定标识”；根因是普通 App 通常没有 `AXIdentifier`，id 落到 `::n:`，旧逻辑 `isStableID=false` 直接把行锁死，而 resolver 又因扫描/解析顺序不同拒绝 ordinal。
- 本阶段目标：不再依赖 `AXIdentifier` 或 ordinal 作为可操作前提；用 bundle + 全局 frame + title/detail/identifier 的唯一指纹在动作前重新定位真实状态项。0 个或多于 1 个候选一律失败关闭。
- 允许修改文件：
  - `Sources/BarFoldProtocol/MenuBarItems.swift`
  - `Sources/BarFoldApp/MenuBar/MenuBarItemCatalog.swift`
  - `Sources/BarFoldApp/Panel/NotchPanelModel.swift`
  - `Sources/BarFoldApp/Panel/NotchPanelActionService.swift`
  - `Sources/BarFoldApp/Panel/NotchPanelView.swift`
  - `Tests/BarFoldTests/MenuBarItemsTests.swift`
  - `Tests/BarFoldTests/MenuBarTargetMatcherTests.swift`（新增）
  - 本进度文档
- 指纹规则：bundle 必须相等；frame 的 minX/minY/width 差值 ≤ 容差（默认 2pt），height 仅在双方都 > 0 时比较；title/detail/identifier 仅在双方 trim 后都非空时要求相等；恰好一个候选才算 `unique`。
- 扫描数据：`MenuBarCatalogScan` 增加与 `items` 下标对齐的 `globalFrames`，逐项保存 AX 全局 frame；保留 `globalXByID` 供移动几何使用。面板使用每项自己的 frame，避免重复 identifier 覆盖。
- 失败关闭：0 候选提示“图标位置已变化，请重新打开面板”；多候选提示“同一 App 有多个无法区分的图标，未执行”；屏幕外、刘海、权限撤销、已有菜单、重复指纹仍拒绝。动作仍只执行一次 `AXPress`/`AXShowMenu`，不重试、不合成事件。
- 不再使用：`MenuBarItemIdentity.isOrdinalID` 作为动作/展示拦截；按 id 文本重新生成候选的路径。`isOrdinalID` 本身保留供协议兼容与既有单测，不再参与可操作性判断。
- 验证层级：L0 `swift build -c debug`；L1 `swift test --filter MenuBarTargetMatcherTests`、`swift test --filter MenuBarItemsTests`；`git diff --check`；静态核对无 `isOrdinalID` 动作拦截、无按 id 文本匹配候选、无新增 `CGEvent`/`AXPosition`/权限。
- 明确不做：不改阶段 1 的自动拖拽/提示/MenuController/AppDelegate/CommandRouter；不改 AGENTS/README/CHANGELOG/Package.swift/CLI/协议 schema；不运行 App/GUI/AX 真机/e2e；不安装/替换 `/Applications`；不提交；不覆盖工作树既有修改；不把指纹写入 `layout.json`；不把“AX 请求已发送”写成目标动作成功。真机结果仍为 `unverified`。

### 0.43 阶段 P1 结果：指纹身份解析（2026-12-03）

**实际改动**

- `MenuBarItems.swift`：
  - 新增 `MenuBarItemFingerprint`（bundleID、frame、title、detail、identifier）、`MenuBarTargetMatch`（`unique(Int)`/`ambiguous`/`none`）、`MenuBarTargetMatcher.match`。
  - 匹配规则：bundle 相等；minX/minY/width 差值 ≤ 容差（默认 2）；height 仅在双方 > 0 时比较；title/detail/identifier 仅双方 trim 后都非空时要求相等；恰好一个候选才 unique。
  - 新增 `MenuBarItemIdentity.identifier(from:)`：从 `bundle::id:<...>` 提取，ordinal/无 identifier 返回空。`isOrdinalID` 保留但不再参与面板可操作性判断。
- `MenuBarItemCatalog.swift`：
  - `MenuBarCatalogScan` 新增与 `items` 下标对齐的 `globalFrames`，扫描时逐项 append；保留 `globalXByID` 给移动几何。
  - 删除 `element(for:)` / `resolveElement` 与 ordinal 拒绝、按 id 文本重生成候选的路径。
  - 新增 `resolveTarget(for fingerprint:tolerance:)`：遍历各 App 的 `AXExtrasMenuBar` children，收集 role 为 `AXMenuBarItem`、尺寸 > 2 的候选（bundle、frame、title、description、identifier），用 matcher 选唯一。0 候选返回“图标位置已变化，请重新打开面板”；多候选返回“同一 App 有多个无法区分的图标，未执行”。
- `NotchPanelModel.swift`：
  - 使用 `scan.globalFrames[index]`，不再用 `globalXByID[item.id]`；`NotchPanelItem` 新增 `globalFrame`、`identifier` 和 `fingerprint`，保留 `globalX`/`width`。
  - 重复检测改为对整次扫描按 `bundle + 取整 frame + title + identifier` 分组；重复行仍展示但不可操作。
  - `NotchPanelCapability.evaluate` 删除 `isStableID`；blocked 只剩重复指纹、屏幕外、刘海。`isStableID` 字段/引用已移除。
- `NotchPanelActionService.swift`：删除 `isOrdinalID` 拦截；用 `item.fingerprint` 调用新 resolver；保留权限、菜单打开、capability、离屏、刘海、重复守卫；动作前再查权限；仍只执行一次 `AXPress`/`AXShowMenu`。
- `NotchPanelView.swift`：移除稳定标识残留文案；blocked 兜底提示改为“无法唯一确认目标；请重新打开面板”。锁角标仍按重复/离屏/刘海显示，网格/布局未改。
- 测试：新增 `Tests/BarFoldTests/MenuBarTargetMatcherTests.swift`（14 例：唯一、零候选、多候选、title/detail/identifier 不一致、空值不约束、同 bundle 不同 x、容差边界、height 条件、bundle 不一致）；`MenuBarItemsTests.swift` 增加 `identifier(from:)` 提取用例。

**实际命令与原始结果**

```text
$ swift build -c debug
[46/48] Linking BarFold
[47/48] Applying BarFold
Build complete! (5.82s)
build_exit=0
（仅既有 AppDelegate.swift:720 activateIgnoringOtherApps 弃用警告，无 error）

$ swift test --filter MenuBarTargetMatcherTests
Test Suite 'MenuBarTargetMatcherTests' passed at 2026-12-03 16:22:01.282.
	 Executed 14 tests, with 0 failures (0 unexpected) in 0.002 (0.003) seconds
exit=0

$ swift test --filter MenuBarItemsTests
Test Suite 'MenuBarItemsTests' passed at 2026-12-03 16:22:00.977.
	 Executed 34 tests, with 0 failures (0 unexpected) in 0.005 (0.007) seconds
exit=0

$ git diff --check
diff_check_exit=0
```

**静态核对**

```text
$ grep -rn "isOrdinalID" Sources
Sources/BarFoldProtocol/MenuBarItems.swift:135（仅定义，无动作/展示拦截）

$ grep -rn "candidate == id|resolveElement|element(for" Sources
（无结果：按 id 文本匹配候选与旧 resolver 已移除）

$ grep -rn "CGEvent|AXPosition|AXUIElementSetAttributeValue" Sources/BarFoldApp/Panel Sources/BarFoldApp/MenuBar/MenuBarItemCatalog.swift
（无新增：面板与 catalog 不合成事件、不写 AX 位置；kAXPositionAttribute 仅只读取 frame）
```

- `AXIsProcessTrusted()` 仍只作权限检查，未新增授权请求、屏幕录制或输入监控。

**现在可操作（静态推断，真机未验证）**

- 任何隐藏组 App 图标，只要动作前能在同一 bundle、同一全局 frame（±2pt）内找到恰好一个候选，且 title/detail/identifier 的非空值一致，就会被视为 `.supported`，不再因缺少 `AXIdentifier` 或 `::n:` ordinal 被锁。
- 用户截图中 15 个“缺少稳定标识”的常规图标，按本规则应恢复为可操作；真实数量与具体 App 需要在真机面板中复核。

**仍失败关闭**

- 0 候选（图标移动/消失/面板过期）：提示“图标位置已变化，请重新打开面板”。
- 多候选（同一 App 有多个无法区分）：提示“同一 App 有多个无法区分的图标，未执行”。
- 重复指纹行（整次扫描同 bundle + 取整 frame + title + identifier）：展示但不可操作。
- 屏幕外、刘海遮挡、权限撤销、已有菜单打开：继续拒绝，不发送 AX 动作。
- 只发送一次 `AXPress`/`AXShowMenu`；返回成功只表示请求已发送，不证明目标菜单真的出现。

**真机未验证**

- 15 个图标在真实面板中是否都变为可操作；具体哪些 App 的 title/detail 在扫描与动作之间会变化（变化的会被失败关闭）。
- `AXExtrasMenuBar` 重新读取的 frame 是否稳定落在 ±2pt 内；副屏/全屏/展开动画期间是否抖动。
- 重复指纹分组在真实 App 多图标场景中是否会误判（误判会多锁，不会误开）。
- 真实点击后的菜单/弹窗位置、焦点与面板关闭时序仍未验证。
- 未运行 `scripts/e2e.sh`、App/GUI/AX 真机、截图、安装/替换 `/Applications`；未提交；阶段 1 的自动拖拽/提示逻辑未改动。

## 0.44 阶段 P3 最终复核与安装（2026-12-03）

- `swift build -c debug`：Build complete (0.57s)，exit 0。
- `scripts/build.sh --local-signed`：✅ Built release/0.3.0/BarFold.app，exit 0。
- `scripts/signing-check.sh`：identity=BarFold Code Signing、bundle id 固定、Sparkle 嵌入、EdDSA 公钥存在，✅ passed。
- 安装：旧实例退出并移到废纸篓；`/Applications/BarFold.app` 为本次固定身份产物；`codesign` Authority=BarFold Code Signing；启动 PID 41461。
- `barfold doctor`：app-running、engine、arrow、separator、login-item、update、hotkey、screens、socket 通过；panel=enabled, no attempt yet。
- 静态核对：后台无 `startItemMove`；`CGEvent` 仅存在于 `MenuBarItemMover`；无代理菜单残留；无 `isOrdinalID` 动作/展示拦截；`git diff --check` exit 0。
- 未运行：`scripts/e2e.sh`、GUI/AX 真机、截图、`swift test` 全量。新增 matcher/geometry 定向单测已各跑一次（14 + 34 例，0 失败）。
- 真机未验证：15 个图标是否全部恢复可操作、真实菜单位置/焦点、菜单提示时序、光标归位观感、副屏移动落点、权限撤销与目标退出竞态。
