# 进度记录 — 刘海屏隐藏图标下方面板（修订版）

- 日期：2026-11-30
- 分支：`openchamber/notch-icon-shelf`
- 基线：BarFold 0.2.1
- 当前阶段：**P3 代码完成；仅编译通过，运行时未验证**
- 设计：`docs/superpowers/specs/2026-11-30-notch-icon-shelf-design.md`
- 计划：`docs/superpowers/plans/2026-11-30-notch-icon-shelf.md`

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
