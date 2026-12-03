# 刘海下方面板 UX 与诊断优化 — 分阶段实施计划

> **For agentic workers:** 本计划由 subagent 按阶段执行，主代理在每阶段结束后复核。不要提交、不要发版、不要新增依赖。步骤使用 `- [ ]` 跟踪。

**Goal:** 在保持核心零权限、只读扫描和现有安全禁令不变的前提下，让面板在 hover、点击箭头、热键这三种用户主动展开后按一致规则显示，并让权限/超时/空项可诊断，提升面板入口可发现性、状态可见性、错误可读性、图标身份区分、关闭、键盘/VoiceOver、滚动和互斥行为。

**Architecture:** P0 先建立一条只读诊断通道（内存快照 + 事件日志 + `doctor` 检查），不改 UI；P1 在现有 `Sources/BarFoldApp/Panel/` 内改状态模型、视图、控制器和设置状态行；P2/P3 只落版真机实验协议和拒绝边界，不改产品代码。所有阶段复用现有 `MenuBarItemCatalog` 只读扫描、`AutoCollapseController.isHeld` 和现有生命周期关闭路径。

**Tech Stack:** Swift 6 编译器 / Swift 5 language mode，SwiftPM，AppKit + SwiftUI，ApplicationServices（AX）；无新依赖、无新权限、无新 CLI/协议。

**Spec:** `docs/superpowers/specs/2026-11-30-notch-icon-shelf-design.md`（设计约束）与 `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`（已实现事实与未验证清单）。

---

## 全局约束

- 只在用户主动展开后显示面板：`hover`、`click`（点击箭头）、`hotkey`。启动恢复、CLI expand、设置页展开、菜单展开（`menu`）、`hover-simulate` 不显示。不新增第四种触发方式。
- click/hotkey 展开与 hover 使用同一面板、同一关闭/焦点/互斥规则；不改变 `AutoCollapseController.arm()` 的武装原因集合。
- 核心零权限不变：面板相关代码不得申请辅助功能、屏幕录制、输入监控、通知；只有用户已开启 `panelEnabled` 且 `AXIsProcessTrusted()` 为真时才读取/操作图标。
- 不写 `layout.json`，不调用 `layoutStore.adopt`/`save`/`refreshItems`/`scanItems`，不写 `AXPosition`，不移动图标，不移动指针。
- 被刘海遮挡、屏幕外、ordinal ID、重复身份项不得伪造可操作；P2 不得通过删除/放宽这些守卫来“验证”。
- macOS 27+ 继续返回 `UnsupportedEngine`；不引入私有 API 或系统版本绕过。
- 面板默认关闭；`SettingsStore.panelEnabled` 的默认值和 Codable/CLI 快照格式不变。
- 面板可见或扫描 pending 时 `AutoCollapseController.isHeld` 必须为 true；折叠、睡眠、换屏、退出、引擎降级前先关面板。
- 状态项创建顺序、预置位置、长度派生折叠状态、分隔符常驻等不变量不动。
- 不修改 `AGENTS.md`、项目安全规则、`README.md`、`CHANGELOG.md`、`Package.swift`、`ControlProtocol.swift`、`BarFoldCLI/`、`scripts/`、测试目录。
- 不新增单测、不跑 `swift test`、不做基线/专项评测、不做独立评审；只做必要的 `swift build -c debug`。本 subagent **不运行 `scripts/e2e.sh`**：已发现它会退出用户当前 App、覆盖 release 产物，用户对 e2e 的授权不覆盖这些副作用；留给主代理处理实际授权与执行。
- 不提交、不发版、不改依赖、不创建额外工作树；保留工作树中已有的用户修改。
- 每个阶段开始前先把本阶段范围、文件、接口、验收层级和 e2e 决策写入进度文档（“落版”）；未落版不写代码。阶段结束后更新结果与未验证项。

---

## Review Focus

这些是规格没有逐条测试、但最容易被真实使用击中的输入/状态。本项目本阶段不新增自动化测试（用户明确限制），因此每条都在对应任务里给出人工/真机验收点，未执行时只能写 `unverified`。

1. 扫描或操作过程中辅助功能被撤销：面板必须转为权限说明或关闭，不能继续展示可点击的过期行。→ P1.2 / P1.3；真机手动验收。
2. 扫描超过 3 秒、或结果在窗口关闭/超时后才返回：不得弹出迟到窗口、不得留下 pending hold 或孤儿窗口。→ P0.2 / P1.2；超时与迟到回调手动验收。
3. 隐藏组为空、全部离屏、全部被刘海遮挡、或同一稳定 ID 重复：不得显示假的可操作行；重复项要能区分但不能点击。→ P1.1；空结果/重复项手动验收。
4. 面板可见时用户打开菜单，或另一个菜单栏管理器（Ice/Hidden Bar/iBar）在运行：面板不得和菜单抢焦点/叠放；操作必须被拒绝并给出可读原因。→ P1.3；菜单互斥手动验收。
5. 仅用键盘或 VoiceOver 的用户、浅色/深色、降低动态：必须能读到状态、关闭面板、在图标间移动；焦点不能被滚动区域或不可用项吃掉。→ P1.3 / P1.5；真机键盘与 VoiceOver 手动验收。

---

## 当前事实（只读复核，2026-11-30）

| 事实 | 证据 |
|---|---|
| 面板当前只在 `presentAfterExpansion(reason:)` 的 `hover` 分支调用；计划改为 `hover`/`click`/`hotkey` | `Sources/BarFoldApp/Panel/NotchPanelCoordinator.swift:22-55`；`AppDelegate.swift:338` |
| 未授权 / 无刘海 / 空结果 / 超时目前都静默返回或不建窗 | `NotchPanelCoordinator.swift:23-35`；`NotchPanelController.swift:53-84,162-177` |
| 超时是 3 秒一次性 timer，取消后不报告原因 | `NotchPanelController.swift:71-84,175-177` |
| 空结果不弹面板，是此前用户明确要求 | `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md` 0.17/0.18 |
| 加载态只在窗口已存在时可见；窗口只在 `ready` 后创建，所以启动扫描期间实际看不到加载态 | `NotchPanelController.swift:53-67,87-141` |
| 视图有 `onClose` 参数但 footer 只显示 “Esc”，没有关闭按钮 | `NotchPanelView.swift:8-10,109-135` |
| 同一 source ID 的重复项被显示层直接丢弃 | `NotchPanelModel.swift:115-120` |
| 操作层用 `item.id` 解析 AX 元素，且要求唯一匹配 | `NotchPanelActionService.swift:42-44`；`MenuBarItemCatalog.swift:171-216` |
| 菜单打开时 pointer tick 直接 return，面板保持可见 | `NotchPanelController.swift:190-194` |
| 自动收回 hold 已接到 `isActive` | `AppDelegate.swift:121`；`NotchPanelController.swift:30-32` |
| `doctor` 已有 `other-managers`、`accessibility` 检查，但没有面板检查 | `ProbeService.swift:126-158` |
| e2e 使用真实 support/socket，会先 `quit` 当前实例并启动 test-mode 实例 | `scripts/e2e.sh:20-38`；`Sources/BarFoldProtocol/Paths.swift:10-25` |

“菜单跟踪导致面板失败”目前只是假说，没有真机证据；P0 只记录 `menuOpen` 事实，不在计划里把它写成根因。

---

## 文件责任

| 文件 | 阶段 | 责任 |
|---|---|---|
| `Sources/BarFoldApp/Panel/NotchPanelDiagnostics.swift`（新建） | P0 | 诊断结果类型、加载结果类型、JSON 序列化；不持有 UI 或扫描逻辑 |
| `Sources/BarFoldApp/Panel/NotchPanelCoordinator.swift` | P0/P1 | 入口守卫、诊断记录、权限/无刘海原因、设置状态查询、打开辅助功能设置回调 |
| `Sources/BarFoldApp/Panel/NotchPanelController.swift` | P0/P1 | 加载/超时结果上报、状态窗口、关闭策略、重试、菜单互斥、动作进行中标记 |
| `Sources/BarFoldApp/Panel/NotchPanelModel.swift` | P1 | 状态与项目行、重复身份分组、`displayID`、可读不可用原因 |
| `Sources/BarFoldApp/Panel/NotchPanelView.swift` | P1 | 加载/权限/超时/失败/就绪态、关闭按钮、身份标签、焦点、VoiceOver、滚动 |
| `Sources/BarFoldApp/Panel/NotchPanelActionService.swift` | P1 | 用 `sourceID` 解析；拒绝重复身份；行为不变 |
| `Sources/BarFoldApp/Panel/NotchPanelWindow.swift` | — | 不改；继续用 `cancelOperation` 处理 Esc |
| `Sources/BarFoldApp/Panel/NotchScreenReader.swift` | — | P1 不改；P2 只做真机几何取证，不改算法 |
| `Sources/BarFoldApp/MenuBar/ProbeService.swift` | P0 | 新增 `panelDiagnostics` 闭包与 `doctor` 的 `panel` 检查 |
| `Sources/BarFoldApp/AppDelegate.swift` | P0/P1 | 接线诊断、设置状态、辅助功能设置回调；不改生命周期顺序 |
| `Sources/BarFoldApp/UI/MenuBarItemsView.swift` | P1 | 面板卡片内的状态行、入口说明、刷新状态按钮 |
| `Sources/BarFoldApp/UI/SettingsView.swift` | P1 | `SettingsActions` 增加 `panelStatus` 字段 |
| `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md` | 全部 | 每阶段落版与结果记录；追加，不改写历史 |

**明确不改**：`SettingsStore.swift`（不新增 key）、`AutoCollapseController.swift`（hold 已存在）、`ControlProtocol.swift`、`BarFoldCLI/`、`scripts/`、`Tests/`、`AGENTS.md`、`README.md`。

---

## 已知接口

### 现有（保持兼容）

```swift
// NotchPanelCoordinator
func presentAfterExpansion(reason: String)
func close(reason: String)
var isVisible: Bool { get }

// NotchPanelController
func present(anchor: NSRect, notch: NSRect, arrowMinX: Double?, screens: [Rect], targetScreen: Rect, trigger: String)
func close(reason: String)
var isActive: Bool { get }
var isVisible: Bool { get }
var isCollapsed: () -> Bool { get set }

// NotchPanelModel
func load(arrowMinX: Double?, screens: [Rect], notch: Rect?, targetScreen: Rect?)
func reset()
func setMessage(_ message: String?)
func setTimedOut()             // P1：设置 .timedOut 并使迟到扫描失效
var state: State { get }       // idle/loading/ready/empty/permissionDenied/timedOut/failed(String)
var items: [NotchPanelItem] { get }

// NotchPanelActionService
enum NotchPanelActionOutcome: Sendable {
    case sent            // AX 动作已发出；不证明目标菜单已出现
    case blocked(String)
    case failed(String)
}
func perform(_ item: NotchPanelItem, screens: [Rect], notch: Rect?) -> NotchPanelActionOutcome

// ProbeService
func doctorData() -> JSONValue

// SettingsActions
var doctor: () -> JSONValue
var itemsTrusted: () -> Bool
var openAccessibilitySettings: () -> Void
```

### 本计划新增/调整

```swift
// NotchPanelDiagnostics.swift
struct NotchPanelDiagnostic: Sendable, Equatable {
    enum Outcome: String, Sendable {
        case disabled, notUserExpansion, collapsed, noToggle, noNotchScreen,
             permissionDenied, menuOpen, loading, ready, empty,
             timedOut, failed, closed, actionBlocked
    }
    var outcome: Outcome
    var at: Date
    var itemCount: Int
    var elapsedMilliseconds: Int
    var axTrusted: Bool
    var menuOpen: Bool
    var detail: String?
    func json() -> JSONValue
}

enum NotchPanelLoadOutcome: Sendable, Equatable {
    case ready(count: Int)
    case empty
    case permissionDenied
    case timedOut(milliseconds: Int)
    case failed(String)
}

// NotchPanelCoordinator
var openAccessibilitySettings: () -> Void { get set }
private(set) var lastDiagnostic: NotchPanelDiagnostic? { get }
func diagnosticJSON() -> JSONValue

// NotchPanelController
var onOutcome: ((NotchPanelLoadOutcome, Int) -> Void)? { get set }   // Int = elapsed ms
var onOpenAccessibilitySettings: (() -> Void)? { get set }
var isMenuOpen: () -> Bool { get set }   // 默认 MenuBarProbe.hasOpenMenu
func retryLoad()

// NotchPanelItem（P1）
let sourceID: String        // AX 身份，ActionService 使用
let id: String              // displayID，SwiftUI 唯一身份
let isDuplicateID: Bool
let bundleOrdinal: Int
let bundleCount: Int
var caption: String
var unavailableReason: String?

// NotchScreenReader（P1）
static func panelFrame(for metrics: NotchMetrics, on screen: NSScreen, height: CGFloat) -> NSRect

// NotchPanelView（P1）
init(model: NotchPanelModel,
     onActivate: @escaping (NotchPanelItem) -> Void,
     onClose: @escaping () -> Void,
     onRetry: @escaping () -> Void,
     onOpenAccessibilitySettings: @escaping () -> Void)

// ProbeService（P0）
var panelDiagnostics: () -> JSONValue? { get set }

// SettingsActions（P1）
var panelStatus: () -> JSONValue? { get set }
```

---

## 落版规则（所有阶段）

1. **阶段准入**：在 `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md` 追加“阶段 PX 准入”段落，写明：目标、允许修改的文件、接口、验收层级、e2e 是否运行及原因、仍为 `unverified` 的项。
2. **未落版不动代码**。落版后若发现必须扩大范围（新文件、新权限、新 CLI、新设置 key），先改文档并回报，不得直接改。
3. **阶段结果**：完成后追加“阶段 PX 结果”，只写实际跑过的命令、退出码和关键输出；未跑写 `not-run: 原因`。
4. **主代理复核**：每阶段结束后由主代理检查 diff 是否只含本阶段文件、是否新增权限/协议/设置、是否更新记录；subagent 不做独立评审。
5. **完成声明**：只能声明已跑到的层级。P0/P1 的编译通过不等于面板在真机可用；e2e 通过不等于面板 UX 通过。

---

## 阶段 P0：可诊断的权限 / 超时 / 空项 / 菜单

**目标：** 不改变面板现有显示行为，只把“为什么没显示/为什么失败”变成可查询的事实，供 `doctor`、设置页和事件日志使用。

**Files:**
- Create: `Sources/BarFoldApp/Panel/NotchPanelDiagnostics.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelCoordinator.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelController.swift`
- Modify: `Sources/BarFoldApp/MenuBar/ProbeService.swift`
- Modify: `Sources/BarFoldApp/AppDelegate.swift`
- Modify: `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`

**Interfaces:**
- 产出：`NotchPanelDiagnostic`、`NotchPanelLoadOutcome`、`NotchPanelCoordinator.diagnosticJSON()`、`ProbeService.panelDiagnostics`。
- 消费：现有 `EventLog.log(_:_:)`、`JSONValue`、`AXIsProcessTrusted()`、`MenuBarProbe.hasOpenMenu()`。

### Task P0.1：落版与诊断类型

- [ ] **Step 1: 落版 P0**

在进度文档追加“阶段 P0 准入”：只做诊断，不改 UI、不改设置 key、不加 CLI；验收层级为 L0 编译 + 代码路径核对；e2e 不运行（无 UI 改动）；真机 `doctor` 输出为 `unverified`。

- [ ] **Step 2: 新建诊断类型**

在 `NotchPanelDiagnostics.swift` 定义上文 `NotchPanelDiagnostic` 与 `NotchPanelLoadOutcome`。`json()` 输出：

```json
{
  "outcome": "permissionDenied",
  "at": "2026-11-30T10:00:00Z",
  "itemCount": 0,
  "elapsedMs": 12,
  "axTrusted": false,
  "menuOpen": false,
  "detail": "..."
}
```

不要写入图标标题、App 名、AX identifier 或原始 JSON。

### Task P0.2：控制器上报加载结果

- [ ] **Step 1: 记录请求时刻**

`NotchPanelController.present` 增加 `requestedAt = Date()`；保留现有 3 秒 deadline 和 0.25 秒指针轮询。

- [ ] **Step 2: 上报终态**

增加 `var onOutcome: ((NotchPanelLoadOutcome, Int) -> Void)?`（第二个参数为 elapsed ms）。在以下位置各只调用一次，且用现有 `loadToken` 防迟到回调：

- `ready` 且有行 → `.ready(count:)`
- `empty` → `.empty`
- `permissionDenied` → `.permissionDenied`
- `failed(message)` → `.failed(message)`
- 3 秒 deadline → `.timedOut(milliseconds: Int(Date().timeIntervalSince(requestedAt) * 1000))`
- 指针离开/窗口关闭导致取消 → 不调用 `onOutcome`，保留上一次诊断；不要把取消写成 `failed`。

- [ ] **Step 3: 保留软着陆**

P0 不因诊断改变窗口行为：空结果仍不弹窗；权限/超时仍不弹窗；`isActive` 仍覆盖 pending 扫描。`finishPendingWithoutWindow()` 继续释放 hold。

### Task P0.3：协调器记录跳过原因

- [ ] **Step 1: 逐项记录**

`presentAfterExpansion(reason:)` 在每个 guard 处记录 `lastDiagnostic`，不要提前 return 而不留痕：

| 条件 | outcome |
|---|---|
| `panelEnabled == false` | 不写 `last`；由 `diagnosticJSON.enabled=false` 表示 |
| `reason` 不在 `["hover", "click", "hotkey"]` | `.notUserExpansion` |
| `statusItems.isCollapsed` | `.collapsed` |
| `toggleFrame == nil` | `.noToggle` |
| 鼠标所在屏无刘海 | `.noNotchScreen` |
| `AXIsProcessTrusted() == false` | `.permissionDenied` |
| `MenuBarProbe.hasOpenMenu()` | `.menuOpen` |

P0 仍在权限不足时提前 return，不显示面板；P1 再改成显示权限说明。

- [ ] **Step 2: 事件日志**

只在 `panelEnabled == true` 时写事件，避免默认关闭时刷日志。事件名固定为 `panel_attempt` 与 `panel_result`，字段仅：

```swift
["outcome": .string(...), "elapsedMs": .number(...), "itemCount": .number(...),
 "axTrusted": .bool(...), "menuOpen": .bool(...), "detail": .string(...)]
```

`detail` 只放机器可读原因（如 `no-notch-screen`、`timeout`），不放标题/ID。

- [ ] **Step 3: 暴露诊断 JSON**

实现 `diagnosticJSON()`：

```json
{
  "enabled": true,
  "axTrusted": true,
  "notchScreenCount": 1,
  "otherManagers": ["Ice"],
  "last": { "outcome": "empty", "itemCount": 0, "elapsedMs": 120, "...": "..." }
}
```

`notchScreenCount` 用 `NSScreen.screens.filter { NotchScreenReader.metrics(for: $0) != nil }.count`；`otherManagers` 用 `MenuBarProbe.otherManagerNames()`；`last` 为 nil 时输出 `null`。

在 `NotchPanelCoordinator.init` 中接 `controller.onOutcome = { [weak self] outcome, elapsed in self?.record(outcome, elapsed: elapsed) }`，确保 P0 的上报不依赖视图层。

### Task P0.4：doctor 面板检查

- [ ] **Step 1: 增加闭包**

`ProbeService` 增加 `var panelDiagnostics: () -> JSONValue? = { nil }`，与现有 `loginItemStatus`/`updateStatus` 同型。

- [ ] **Step 2: 增加 panel 检查**

在 `doctorData()` 增加 `check(name: "panel", ...)`，规则：

| 状态 | detail |
|---|---|
| `enabled == false` | `disabled (default)`，status `pass` |
| `enabled && notchScreenCount == 0` | `enabled; no notched screen detected`，status `warn` |
| `enabled && !axTrusted` | `enabled; Accessibility not granted, panel cannot read hidden icons`，status `warn` |
| 有 `last` | 追加 `last=<outcome> items=<n> elapsed=<ms>ms`；`ready` 为 `pass`，`empty`/`timedOut`/`failed`/`permissionDenied` 为 `warn` |
| 无 `last` | `enabled; no attempt yet`，status `pass` |

`panel` 永远不返回 `fail`：面板是可选项，不能让它把整体 `doctor.ok` 拉红。不要修改现有 `other-managers` 与 `accessibility` 检查的语义。

- [ ] **Step 3: AppDelegate 接线**

在 `probe` 创建后设置：

```swift
probe.panelDiagnostics = { [weak self] in self?.notchPanel?.diagnosticJSON() }
```

不要新建 `SettingsStore` key，不要把诊断写进 `ControlProtocol`。

### Task P0.5：编译与记录

- [ ] **Step 1: 必要编译**

```bash
swift build -c debug
```

Expected: exit 0，无新增 error。只修本阶段文件内的编译问题；不跑 `swift test`/e2e/App。

- [ ] **Step 2: 更新进度**

追加“阶段 P0 结果”：改动文件、编译退出码、`doctor` 新增字段的代码位置；写明 `doctor` 在真实刘海屏上的输出、真实超时/空项/权限切换仍为 `unverified`。

**P0 验收 / 未验证边界：**
- 可声明：代码可编译；`doctor` 有 `panel` 检查；事件日志字段不含隐私数据；面板默认关闭时行为不变。
- 不可声明：真机 `doctor` 已显示、超时/空项已被真实触发、菜单跟踪假说已被证实。

---

## 阶段 P1：面板入口、状态、错误、身份、关闭、键盘/VoiceOver、滚动、互斥

**目标：** 在 hover、点击箭头、热键这三种用户主动展开内，让用户看得见“正在读 / 需要权限 / 超时 / 失败 / 没有可安全操作的项”，能区分同 App 的多个图标，能用鼠标/键盘/VoiceOver 关闭和浏览，并且不与菜单或自动收回打架。

**进入条件：** P0 已落版并通过编译；P1 开始前再次落版。

**Files:**
- Modify: `Sources/BarFoldApp/Panel/NotchPanelModel.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelView.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelController.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelCoordinator.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelActionService.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelDiagnostics.swift`
- Modify: `Sources/BarFoldApp/UI/MenuBarItemsView.swift`
- Modify: `Sources/BarFoldApp/UI/SettingsView.swift`
- Modify: `Sources/BarFoldApp/AppDelegate.swift`
- Modify: `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`

**Interfaces:**
- 消费 P0 的 `NotchPanelDiagnostic`、`NotchPanelLoadOutcome`、`diagnosticJSON()`。
- 产出：`NotchPanelItem.sourceID/displayID/isDuplicateID/caption/unavailableReason`、`NotchPanelView` 新初始化参数、`SettingsActions.panelStatus`。

### Task P1.0：P1 落版

- [ ] **Step 1: 写准入**

在进度文档追加“阶段 P1 准入”：列出本阶段文件；明确允许的触发是 `hover`/`click`/`hotkey`；明确空结果仍不弹窗（加载壳已出现也直接关闭，不显示空态）；明确不新增权限/CLI/设置 key；验收层级为 L0 编译 + L4 真机面板（未做则写 `unverified`）；e2e 不运行，留给主代理处理副作用授权。

### Task P1.1：状态与图标身份模型

- [ ] **Step 1: 扩展行模型**

`NotchPanelItem` 调整：

```swift
let sourceID: String       // 原 item.id，用于 AX 解析
let id: String             // displayID，SwiftUI 唯一
let isDuplicateID: Bool
let bundleOrdinal: Int     // 同 bundle 内 1-based
let bundleCount: Int
```

`caption` 规则：`title` 非空用 `title`，否则用 `appName`；若同 bundle 多行且 caption 相同，追加 `" \(bundleOrdinal)"`。`unavailableReason` 顺序：离屏 → 刘海遮挡 → 重复身份 → 非稳定 ID。

- [ ] **Step 2: 不再丢弃重复项**

`NotchPanelModel` 先按 `globalX` 排序，再按 `sourceID` 分组：

- 每个 sourceID 的出现序号生成 `displayID = "\(sourceID)#\(ordinal)"`；
- 同 sourceID 出现多次时，每行 `isDuplicateID = true`，显示为不可操作，并在 `unavailableReason` 写“同一标识重复，无法安全打开”；
- `ForEach` 使用 `id: \.displayID`（或 `Identifiable` 的 `id` 即 displayID）；
- 不再用 `seen.insert` 静默丢弃行。

同 bundle 不同 sourceID 的合法多项：保留全部，用 `bundleOrdinal`/caption 区分。`NotchPanelView.unavailableCount` 的统计条件也要加入 `isDuplicateID`，不能只统计离屏/刘海/非稳定 ID。

- [ ] **Step 3: 操作层改用 sourceID**

`NotchPanelActionService.perform` 中所有 `item.id` 改为 `item.sourceID`；新增一条前置拒绝：

```swift
guard !item.isDuplicateID else {
    return .blocked("同一标识重复，无法安全打开，未执行")
}
```

`MenuBarItemIdentity.isOrdinalID(item.sourceID)`、`catalog.element(for: item.sourceID)` 等现有检查保持。

- [ ] **Step 4: 编译检查**

```bash
swift build -c debug
```

Expected: exit 0。此时不改视图，确认模型/操作层能编译。

### Task P1.2：状态可见与可读错误

- [ ] **Step 1: 保留“空结果不弹窗”的用户决定**

未显示过加载壳时，`empty` 仍不创建窗口；空项只通过 `doctor` 与设置状态行可见（P1.4）。不把早先 0.17/0.18 的决定悄悄改掉。

- [ ] **Step 2: 加载壳延迟出现**

`NotchPanelController.present` 增加 150ms reveal timer：

- 150ms 内完成 `ready`：直接显示内容，不闪加载态；
- 超过 150ms 仍在 `loading`：创建窗口显示加载态，但保留 3s deadline、load token、`isLoading`、`pendingAnchor` 与 auto-collapse hold；只有终态或关闭才释放。
- 得到 `empty`：无论加载壳是否已出现都立即关闭；空内容沿用既有“空结果不弹面板”约束，只通过 `doctor` 与设置状态行说明；
- 空态 `.empty` 保留在模型中供诊断/设置使用，但视图中不出现“空面板”。

- [ ] **Step 3: 权限 / 超时 / 失败状态**

- `permissionDenied`：显示紧凑状态面板，文案“需要辅助功能才能读取隐藏图标”，附“打开系统设置”按钮与关闭按钮。P1 的 coordinator 不再在 `!AXIsProcessTrusted()` 时提前 return；仍要求 `panelEnabled`、触发属于 `hover`/`click`/`hotkey`、已展开、有刘海屏。Coordinator 在 init 或 `AppDelegate` 接线时设置 `controller.onOpenAccessibilitySettings`，最终调用现有 `router.openAccessibilitySettings()`。
- `timedOut`：`NotchPanelModel.State` 增加 `.timedOut`，控制器在 3 秒 deadline 时调用 `model.setTimedOut()`（同时使迟到扫描 token 失效），显示“读取超时（3 秒），未显示可能不完整的列表”，附“重试”与关闭。重试只由用户点击触发一次，不自动循环。
- `failed(message)`：显示“读取失败”+ message，附“重试”与关闭；message 为空时给通用原因。
- 以上状态窗口与内容面板共用同一 anchor/frame，不覆盖菜单栏。
- `retryLoad()` 只复用最近一次 `present` 存下的 `arrowMinX/screens/notch/targetScreen`，重新开始 3 秒 deadline；不重新计算锚点、不移动窗口、不自动重试。

- [ ] **Step 4: 可读错误与隐私**

所有状态文案走 `L10n.t(中文, English)`；不显示原始 JSON、AX identifier、标题列表到日志。动作失败继续用现有 `model.setMessage`，但在视图中用独立错误行 + 图标呈现，不再只塞进 footer 小字。

### Task P1.3：关闭、键盘、VoiceOver、滚动、互斥

- [ ] **Step 1: 显式关闭**

`NotchPanelView` 在右上角或 footer 增加关闭按钮：`xmark`，28×28 点击区，`.accessibilityLabel(L10n.t("关闭面板", "Close panel"))`，调用 `onClose`。保留现有 Esc（`NotchPanelWindow.cancelOperation`）、失焦、指针离开 2 秒、折叠/睡眠/换屏/退出/引擎降级关闭路径。关闭后必须 `model.reset()`、取消所有 timer、释放 window，不留可点击透明窗口。

指针规则按触发区分但保持可预测：`hover` 显示前仍要求指针在锚点或菜单栏内；`click`/`hotkey` 不要求指针在面板附近（热键可在任意位置）。指针离开 2 秒关闭只在指针 **曾经进入** 面板或菜单栏后启用；热键触发且用户从未把指针移到面板时，不因指针在别处而自动消失，改由 Esc/失焦/生命周期关闭。`click` 的指针起点在箭头，通常立即满足进入条件。

- [ ] **Step 2: 焦点与键盘**

- `@FocusState private var focusedID: String?`；就绪时把焦点放到第一个可操作项。
- 每个可操作 tile 用 `Button` + `.focused($focusedID, equals: item.id)`；不可操作项不是 Button、不可聚焦。
- 增加 `.onMoveCommand`：左右方向键在可操作项间移动；移动后通过 `ScrollViewReader.scrollTo` 滚到可见区域。
- Tab/Shift-Tab 由系统处理；Esc 由窗口 `cancelOperation` 处理；Return/Space 由 Button 标准行为处理。
- 不新增全局事件监听、不申请输入监控。

- [ ] **Step 3: VoiceOver**

- 可操作项：`.accessibilityLabel("\(appName)，\(titleOrDetail)")`，`.accessibilityHint(L10n.t("打开该图标的菜单", "Open this icon's menu"))`。
- 不可操作项：label 追加“不可用”，`.accessibilityValue(unavailableReason)`，不暴露 button trait。
- 同 App 多项：label 追加“第 \(bundleOrdinal) 个，共 \(bundleCount) 个”。
- 状态面板：状态标题、原因、重试/打开设置/关闭按钮各自有 label；footer 不承载唯一关键信息。
- 降低动态：本阶段不新增动画；若后续加过渡，读取 `@Environment(\.accessibilityReduceMotion)` 并关闭。

- [ ] **Step 4: 滚动**

- `ScrollView(.horizontal)` 保留；`.scrollIndicators(.visible)`。
- 外层 `ScrollViewReader`；焦点变化时 `scrollTo(focusedID, anchor: .center)`。
- 用真实内容/视口宽度测量（PreferenceKey）判断溢出，不用固定数量阈值；溢出时在 footer 放左右两个 28×28 滚动按钮，调用 `scrollTo` 跳到当前滚动位置前/后第 4 项。按钮不覆盖瓦片，带 `accessibilityLabel`；滚动遍历全部行（含仅展示行），键盘焦点仍只落在可操作项。
- 不再沿用 112pt 高度。tile 为 64×58，图标 28×28，下方 **11pt** 单行 caption（原生字号，`minimumScaleFactor(0.85)` + tail truncation）；内容区垂直 padding 8pt。面板高度按状态取值并由控制器保持顶边锚定：loading 112pt，ready 148pt，权限/超时/失败 168pt；空态不建窗。窗口高度变化只改 `origin.y`（`maxY` 不变），不移动水平锚点，避免裁切 caption/按钮。关闭按钮 28×28。

- [ ] **Step 5: 菜单与自动收回互斥**

- `NotchPanelController` 增加 `var isMenuOpen: () -> Bool = { MenuBarProbe.hasOpenMenu() }`。
- `present` 前若 `isMenuOpen()` 为真：记录 `.menuOpen`，不显示。
- 面板可见时 `tickPointer` 若发现菜单打开：除“正在执行本面板动作”外，立即 `close(reason: "menu")`，不保持叠放在菜单下方。
- `activate` 增加 `isPerformingAction` 标记与 `actionToken`，同一时间只允许一个动作；关闭面板时作废 token，迟到的 detached 结果不得改 UI。动作期间不因菜单打开而关闭。
- 动作成功判定不再使用“菜单层 101 出现”作为充分证据：`AXUIElementPerformAction` 返回成功只算“已发送一次”，结果枚举改为 `.sent`；不等待、不轮询、不重试、不自动关闭。`.sent` 显示“已发送一次打开操作，请确认菜单是否出现；未重试。”；`.blocked`/`.failed` 显示可读原因并保留面板。菜单若真的出现，由 `tickPointer` 的菜单互斥在动作结束后关闭面板。
- 权限撤销：在已有 0.25s `tickPointer` 上检查 `AXIsProcessTrusted()`；面板已显示或仍在加载时撤销，作废 load/action token、清空旧行并转权限说明或关闭；`activate` 动作前再检查一次。不调用授权请求接口，不继续发送未授权动作。
- 其他菜单栏管理器继续由 `doctor` 的 `other-managers` 和设置状态行提示；面板只读，不移动图标，不因其他管理器存在而伪造成功或自动关闭（是否要阻止共存不在本阶段决定）。
- `AutoCollapseController.isHeld` 不改；确认状态面板也计入 `isActive`。若实现时发现 `isActive` 未覆盖状态窗口，只改 `NotchPanelController.isActive`，不改 `AutoCollapseController` 语义。

### Task P1.4：设置页入口与状态行

- [ ] **Step 1: 增加设置状态接口**

`SettingsActions` 增加 `var panelStatus: () -> JSONValue?`；`AppDelegate.makeSettingsActions()` 接线：

```swift
panelStatus: { [weak self] in self?.notchPanel?.diagnosticJSON() }
```

- [ ] **Step 2: 面板卡片状态行**

在现有 `panelCard`（`MenuBarItemsView.swift`）增加：

- 一行“入口：鼠标停在菜单栏右侧空白处、点击箭头或按热键主动展开后出现；CLI/设置页/启动恢复不显示。”
- 一行“上次：…”由 `panelStatus()?["last"]?["outcome"]?.stringValue` 映射（`itemCount` 用 `["last"]?["itemCount"]?.intValue`）：
  - `ready` → “已显示 N 个隐藏图标”
  - `empty` → “未发现隐藏图标（可能都可见或只有系统项）”
  - `permissionDenied` → “未显示：未授权辅助功能”
  - `timedOut` → “未显示：读取超时”
  - `failed` → “读取失败：原因”
  - `notUserExpansion` → “上次不是用户主动展开（CLI/设置/启动恢复），面板不显示”
  - `noNotchScreen` → “当前屏没有刘海，面板不显示”
  - `menuOpen` → “菜单打开时不会显示”
  - 无记录 → “尚未触发”
- 保留现有辅助功能说明与 `openAccessibilitySettings` 按钮；增加“刷新状态”小按钮，避免设置页常驻轮询。
- 不改 `panelEnabled` 默认值，不新增设置 key，不新增独立页。

- [ ] **Step 3: 不新增入口**

不添加菜单项、新的快捷键、CLI 命令、状态项、悬停热区；入口复用现有 `HoverMonitor` 悬停、箭头点击和已有全局热键三种主动展开。

### Task P1.5：编译与 e2e 交接（本 subagent 不运行 e2e）

- [ ] **Step 1: 必要编译**

```bash
swift build -c debug
```

Expected: exit 0，无新增 error。只修本阶段文件内问题；不跑 `swift test`。

- [ ] **Step 2: e2e 交接检查（只记录，不执行）**

`scripts/e2e.sh` 的已读副作用：

1. 运行 `scripts/build.sh --debug --adhoc`，重建并覆盖 `release/0.3.0/BarFold.app` 的 `Contents/MacOS`、`Contents/Helpers`、`Contents/Frameworks`。
2. 用 `release/0.3.0/BarFold.app/Contents/Helpers/barfold quit` 控制共享 socket `~/Library/Application Support/BarFold/control.sock`，**会退出用户当前运行的 BarFold（包括 `/Applications/BarFold.app`）**。
3. `open -n release/0.3.0/BarFold.app --args --test-mode` 启动真实 App；脚本没有设置 `BARFOLD_SUPPORT_DIR`，所以 test-mode 实例使用真实 support/socket。
4. 脚本会执行 collapse/expand，移动真实菜单栏图标，可能写 `state.json`/偏好；它不覆盖面板逻辑。
5. `trap cleanup` 只退出 test-mode 实例，不恢复运行前的实例和折叠状态。

本 subagent 只在进度文档记录这些副作用，**不执行 e2e**。主代理若要运行，需自行取得对“退出当前 App、覆盖 release 产物、移动真实菜单栏图标”的明确授权，并先记录 PID/`collapsed`/`layoutSettled`、运行后恢复原实例和状态。e2e 覆盖的是折叠/展开/canary/几何/selftest/doctor，**不覆盖面板**。

- [ ] **Step 3: 更新进度**

追加“阶段 P1 结果”：改动文件、编译退出码、e2e `not-run: 由主代理处理副作用授权`；逐条列出仍 `unverified` 的项（hover/click/hotkey 真机触发、面板位置、焦点/Esc、VoiceOver、滚动、菜单互斥、多屏/全屏、AX 动作结果）。

**P1 验收 / 未验证边界：**
- 可声明：代码可编译；空结果仍不弹面板；权限/超时/错误有可见状态；状态/身份/关闭/焦点/滚动/互斥的代码路径存在；click/hotkey 已接入允许集合。
- 不可声明：面板在真实刘海屏上已正确显示、键盘/VoiceOver 已可用、滚动/菜单互斥已通过、AX 动作已成功；这些必须真机 L4，未做即 `unverified`。e2e 未运行。

---

## 阶段 P2：刘海 / 离屏真机证据（只落版，不改产品代码）

**目标：** 把“刘海遮挡/离屏项能否被 AX 读取、能否被操作、真实像素是否可得、面板焦点/几何是否可靠”变成可复现的证据协议。当前没有证据，因此本阶段不实现绕过、不改守卫；任何取证都需要用户单独授权。

**Files:**
- Modify: `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`
- Create（仅在 P2 获得授权并开始时）: `docs/superpowers/specs/2026-11-30-notch-evidence-protocol.md`

**Interfaces:**
- 无产品接口变更。只记录现有 `AXIsProcessTrusted()`、`MenuBarItemCatalog.scan`、`AXUIElementCopyActionNames`、`AXUIElementPerformAction` 的观察结果。

### Task P2.1：落版实验协议

- [ ] **Step 1: 写准入**

在进度文档写明：P2 当前不执行；所有 U1–U6 仍为 `unverified`；执行需要 GUI/AX/真实实例的单独授权；不申请屏幕录制。

- [ ] **Step 2: 写问题与判定**

协议至少覆盖：

| ID | 问题 | 需要的证据 | 判定 |
|---|---|---|---|
| U1 | 展开后被刘海遮挡/挤出屏的项，AX 是否返回、身份是否稳定 | 重复 3 次只读扫描的计数、ID 唯一性、屏幕/刘海 frame 布尔值 | 可行/不可行/仍未知 |
| U2 | 对屏内隐藏项执行 `AXPress`/`AXShowMenu` 是否有效，菜单出现在哪里 | 每次只执行一次；记录菜单层 101 出现/位置/能否 Esc 关闭；层 101 只作观察，不作为目标菜单成功的充分证据 | 可行/不可行/仍未知 |
| U3 | 离屏项执行动作后菜单是否可达 | 同 U2，但目标必须在屏外；不得移动图标/指针 | 可行/不可行/仍未知 |
| U4 | 真实菜单栏像素是否可得 | 不申请屏幕录制；记录 AX 是否暴露图像 | 未验证；默认继续用标注替代图 |
| U5 | 刘海几何/锚点是否稳定 | 多屏、合盖、全屏、旋转（若适用）下的 `auxiliaryTopLeftArea`/`auxiliaryTopRightArea` 记录 | 可行/不可行/仍未知 |
| U6 | 非激活面板的 Esc/失焦/点击穿透 | 真机键盘与鼠标操作记录 | 可行/不可行/仍未知 |

- [ ] **Step 3: 记录“菜单跟踪”假说**

明确写：`MenuBarProbe.hasOpenMenu()` 在请求、动作前、动作后、超时时的值都只是相关事实；在重复实验前不得写成根因。P0 已有 `menuOpen` 字段，P2 只复用。

### Task P2.2：取证纪律

- [ ] **Step 1: 不删除守卫**

禁止为了“让实验通过”修改 `NotchPanelActionService` 的 `isOnScreen`/`isUnderNotch`/ordinal/duplicate 检查，禁止改 `NotchPanelView.isAvailable`，禁止加环境变量/隐藏开关绕过。需要放开动作时，只能用单独探针 App 或单独分支，并先取得用户明确同意。

- [ ] **Step 2: 隐私与回滚**

- 只记录计数、布尔值、frame、退出码、时间戳；不记录图标标题、App 名、AX identifier、原始 JSON。
- 不移动真实图标、不写 `AXPosition`、不 warp 光标、不申请屏幕录制。
- 若实验意外留下菜单：只用用户手动 Esc 或目标 App 自己的定时器关闭；不自动合成输入。
- 实验后恢复原折叠状态并复核。

- [ ] **Step 3: 结果写法**

每条写 `observed` / `inferred` / `unknown`；没有原始记录就写 `unverified`，不写“应该可以”。若 U1/U2/U3 不可行，保持“只能展示”，不把降级方案包装成原需求。

**P2 验收 / 未验证边界：**
- 可声明：协议已落版，边界清楚。
- 不可声明：任何刘海/离屏读取或操作已可行；真实像素已可得；菜单跟踪是根因。

---

## 阶段 P3：临时移动 / 光标位移（明确不实现）

**目标：** 记录“临时移动图标/光标位移/屏幕录制/macOS 27 绕过”为什么不进入本轮，以及未来若要做需要什么前置条件。**本阶段不改产品代码。**

**Files:**
- Modify: `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`

### Task P3.1：落版拒绝边界

- [ ] **Step 1: 写不实现清单**

在进度文档写明：

- 不临时移动真实菜单栏图标，不合成 ⌘-拖拽，不写 `AXPosition`。
- 不移动/抢走用户指针，不做光标 warp。
- 不申请屏幕录制；没有屏幕录制授权，也不做像素采集。
- 不实现 macOS 27+ 的私有/未验证引擎；继续 `UnsupportedEngine` 并保持展开。
- 不通过删除 `isUnderNotch`/`isOnScreen`/ordinal/duplicate 守卫来“让面板看起来能操作”。

- [ ] **Step 2: 写未来前置条件**

若未来用户明确要求临时移动，至少需要：单独的用户同意；独立设计与计划；快照 + 失败回滚；只在用户显式操作后执行；不重排已有图标；不改变状态项顺序/预置位置；不新增未批准的权限；真机验证与可读失败原因。

- [ ] **Step 3: 记录结果**

追加“阶段 P3：未实现（按约束）”，说明没有代码改动、没有构建/e2e、没有真机验证；不写成“已完成”或“已验证不可行”。

**P3 验收 / 未验证边界：**
- 可声明：范围已明确拒绝，代码未改。
- 不可声明：临时移动已可用/不可用；光标位移已被验证安全。

---

## 验证与 e2e 边界

| 阶段 | 允许的验证 | 不允许/未验证 |
|---|---|---|
| P0 | `swift build -c debug`；代码路径核对 | 真机 `doctor` 输出、真实超时/空项/权限切换 |
| P1 | `swift build -c debug`；e2e 由主代理在单独授权后处理 | 面板真机 hover/click/hotkey 触发、位置、焦点/Esc、VoiceOver、滚动、菜单互斥、多屏/全屏、AX 动作 |
| P2 | 只写协议；获授权后做受控观察 | 未授权前任何 GUI/AX/真实实例操作 |
| P3 | 只写记录 | 任何图标/指针移动、屏幕录制、macOS 27 绕过 |

**e2e 不是面板验收。** 它覆盖初始展开、collapse/expand、canary、几何、selftest、doctor；面板相关代码没有 e2e 断言。e2e 通过只能说明核心折叠链没有回归。

**不重复跑测试。** 本 subagent 只运行必要的 `swift build -c debug`；不运行 `swift test`、`scripts/e2e.sh`、GUI、真机实验、不新增测试、不做基线/专项评测。e2e 的副作用授权由主代理处理。

---

## 完成后的状态声明模板

只能按实际证据填写：

- P0 编译：是/否；`doctor` 的 `panel` 检查：代码已加/真机已看（未看写 `unverified`）。
- P1 编译：是/否；e2e：`not-run`（由主代理处理退出当前 App/覆盖 release 的副作用授权）。
- 面板真机：悬停显示、位置、焦点、Esc、VoiceOver、滚动、菜单互斥、多屏/全屏：逐项写 `verified` / `unverified`。
- 空结果：仍不弹面板（沿用用户决定）；设置/doctor 可见：是/否。
- P2：刘海/离屏读取与操作：`unverified`；真实像素：`unverified`；菜单跟踪假说：未证实。
- P3：临时移动/光标位移/屏幕录制/macOS 27 绕过：未实现。
- 未提交、未发版、未改依赖、未改 `AGENTS.md`。

---

## 主代理复核清单

- [ ] diff 只包含本阶段列出的文件；没有协议/CLI/设置 key/测试/脚本改动。
- [ ] 没有新增权限、没有屏幕录制、没有指针/图标移动、没有 `AXPosition` 写入。
- [ ] `panelEnabled` 默认仍为 false；空结果始终不弹面板（加载壳已出现也直接关闭）。
- [ ] 面板/状态窗口关闭后没有残留 window、timer、hold。
- [ ] `doctor` 的 `panel` 检查不会把整体 `ok` 拉红。
- [ ] 进度文档有准入与结果；未跑的命令写 `not-run`。
- [ ] 没有提交、发版、更新依赖或创建额外工作树。
