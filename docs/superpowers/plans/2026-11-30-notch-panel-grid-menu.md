# 刘海面板：紧凑网格与真实菜单激活 — 分阶段实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. 本轮只写计划；执行阶段按 P1 → P3 → P2 → P4 顺序推进，每阶段开始前先落版。

**Goal:** 把现有横向滚动、带常驻文字的单行图标条，改成像菜单栏延伸的紧凑多行图标网格；常规情况下所有隐藏图标可见，无滚动、无翻页；点击图标时在图标旁打开目标 App 的真实菜单，达不到时如实说明并安全降级。

**Architecture:** P1 用纯几何 `NotchPanelGridLayout` 计算列/行/容量，`NotchScreenReader` 负责屏幕内边界，`NotchPanelView` 用固定网格替代 `ScrollView`，`NotchPanelController` 按真实内容尺寸重设窗口。P3 先把“可操作能力”从静态布尔改为带原因的 `NotchPanelCapability`，并在动作前重验目标身份与权限。P2 采用用户已确认的真实菜单激活：点击合格图标后对真实状态项执行一次 `AXPress`/`AXShowMenu`，由目标 App 自己弹出真实菜单/弹窗；真实菜单位置只能是真实图标位置，不再追求面板旁代理菜单。P4 只做最终编译、范围与禁令核对。

**Tech Stack:** Swift 6 编译器 / Swift 5 language mode，SwiftPM，AppKit + SwiftUI，ApplicationServices（AX），现有 `CGWindowListCopyWindowInfo`；无新依赖、无新权限、无新 CLI/协议。

**Spec:** `docs/superpowers/specs/2026-11-30-notch-icon-shelf-design.md`（设计约束）与本次用户要求。旧计划 `docs/superpowers/plans/2026-11-30-notch-panel-ux-diagnostics.md` 中关于横向滚动、单行、常驻 caption、112/148/168pt 固定高度的段落，在本轮被下面的要求取代；旧文档不替代新要求。

---

## 0. 本轮范围与旧方案差异

**本轮必须实现**

1. **P1 紧凑网格**：多行图标网格；常规情况全部图标可见；严格无滚动、无翻页、无分页控件；去掉大卡片、常驻文字和滚动条。
2. **P2 真实菜单激活**：点击合格图标后对真实状态项执行一次真实 `AXPress`/`AXShowMenu`，由目标 App 自己弹出真实菜单/弹窗；真实菜单位置只能是真实图标位置。
3. **P3 身份/权限/不可用降级**：目标身份重验；权限撤销、重复 ID、ordinal ID、屏幕外/刘海遮挡按真实可靠能力给出可读原因，不伪装可操作。
4. **P4 最终核查**：只做必要编译、范围核对、禁令核对和人工验收清单；不重复基线/专项评测/独立评审。

**旧方案中作废的部分**

- 横向 `ScrollView`、左右滚动按钮、固定 `>9`/宽度阈值溢出判断。
- 每个瓦片下方常驻 caption、64×58 tile、112/148/168pt 固定面板高度。
- “图标多时水平滚动”作为默认方案。
- 以“先展开、再点原位置”冒充满足刘海/离屏场景。

**本轮明确不做**

- 不修改 `AGENTS.md`、`README.md`、`CHANGELOG.md`、`Package.swift`、`ControlProtocol.swift`、`BarFoldCLI/`、`scripts/`、测试目录。
- 不申请屏幕录制、不拖动真实图标、不写 `AXPosition`、不写 `layout.json`、不调用 `layoutStore.adopt/save/refreshItems/scanItems`。
- 不启动 App、不做 GUI/AX 真机操作、不跑 `swift test`、不跑 `scripts/e2e.sh`、不提交。
- 不因为本计划新增工作树；保留工作树中已有的用户修改。

---

## 1. Global Constraints

- **触发沿用现状**：只复用现有 `hover` / `click` / `hotkey` 三种用户主动展开；不新增第四种入口、CLI、状态项或控制协议字段。
- **面板默认关闭**：`SettingsStore.panelEnabled` 默认 `false`；核心折叠/悬停/热键/自动收回仍零 TCC 权限；面板读取需要辅助功能。
- **无滚动/无翻页**：`NotchPanelView` 中不得出现 `ScrollView`、`ScrollViewReader`、`scrollTo`、左右翻页按钮或分页状态。
- **常规全显**：按可用宽高计算列/行；使用接近菜单栏密度的紧凑单元（约 34×34 点击区、约 20pt 图标，允许 32–36 / 18–22 范围），不采用 52×52 大卡片；仍放不下时只显示可容纳数量，并在面板内明确写出“还有 N 个未显示”，不得静默裁切，也不得为凑一行而越界。
- **名称呈现**：瓦片不常驻文字；名称只在 hover、键盘聚焦时于单行 footer 出现并在 VoiceOver 读出；hover 同时保留 `.help` 提示。名称不额外占用网格高度。
- **四向键与 Esc**：左右上下按网格移动；边界处停住，不循环；Esc 关闭面板；关闭后不得留下透明可点击窗口。
- **边界几何**：面板顶边在菜单栏下方（默认 4pt 间隙），左右和底部都夹在目标屏可用区域内；面板不得覆盖菜单栏，不得落到屏幕外。
- **真实性**：现有 App 替代图保留“App 替代图，非实时图标”的说明；不得把替代图说成菜单栏原图；不得伪造菜单、启动 App 代替菜单项、或把“已发送”说成“菜单已出现”。
- **安全守卫不删除**：屏幕外、刘海遮挡、ordinal ID、重复 ID 的现有拦截不得为了“让功能看起来可用”而删除或放宽；P2/P3 只能把它们改成带原因的 fail-closed 能力判断，P2 的真实节点代理不得因此放宽这些守卫。
- **不改仓库规则**：`AGENTS.md` 第 9 条的面板只读扫描、不写布局、不移动图标、不伪造离屏/刘海项可操作，本阶段不修改 `AGENTS.md`。`README.md:102` 的“不复刻菜单”只做精确措辞同步（保留其已有未提交修改），由本阶段执行；不扩写其他 README 段落。
- **验证边界**：每阶段只运行必要的 `swift build -c debug` 与只读静态检查；不运行测试、e2e、GUI、AX 真机实验；未跑过的层级只能写 `unverified` / `not-run`。

---

## 2. Review Focus

以下是最容易被真实使用击中的输入/状态。计划不新增自动化测试（用户限制），每条都在对应阶段给出人工验收点；未执行时只能写 `unverified`。

1. **极端数量/极矮可用高度**：图标很多或屏幕可用高度很小时，面板必须缩小单元、增加行数，仍放不下时明确写出未显示数量；不能出现滚动条、分页或静默裁切。→ P1.2/P1.3。
2. **只用键盘或 VoiceOver**：四向键在网格边界停住；不可用项也能被聚焦读出原因，但 Enter/Space 不得执行；Esc 随时关闭；焦点不能落在被省略的项上。→ P1.2/P1.4。
3. **权限在面板显示中被撤销**：旧行必须立即清空并转权限说明，不能继续显示可点击的过期瓦片，不能发送未授权 AX。→ P3.3。
4. **重复/ordinal/屏幕外/刘海遮挡身份**：不得猜目标、不得按错项；不可用项要能区分并给出可读原因；不能因为“看起来能点”就执行。→ P3.1/P3.2。
5. **菜单打开或另一个菜单栏管理器运行**：面板不得和菜单抢焦点/叠放；动作必须被拒绝或如实标记未确认；不得自动重试。→ P2.2/P3.3。
6. **多屏/全屏/换屏**：面板只出现在触发屏的菜单栏下方；换屏、睡眠、折叠、退出时先关面板，不能留下孤儿窗口。→ P1.3/P3.3。

---

## 3. File Structure

### 新建

| 文件 | 阶段 | 责任 |
|---|---|---|
| `Sources/BarFoldApp/Panel/NotchPanelGridLayout.swift` | P1 | 纯几何：根据数量与可用宽高计算列/行/单元尺寸/容量/未显示数量；不持有 UI、不读 AX。 |
| `Sources/BarFoldApp/Panel/NotchPanelMenuProbe.swift` | P2-A（未实现） | 本轮不创建；只有未来需要观察 layer-101 原生菜单时才使用。 |
| `Sources/BarFoldApp/Panel/NotchPanelProxyMenu.swift` | P2 修订删除 | 旧代理菜单实现作废；用 `mv` 移入 `~/.Trash/`，不保留死代码。 |

### 修改

| 文件 | 阶段 | 改动 |
|---|---|---|
| `Sources/BarFoldApp/Panel/NotchScreenReader.swift` | P1 | 增加 `NotchPanelGeometry`、可用内容尺寸、按内容尺寸夹取面板 frame；保留现有刘海判断。 |
| `Sources/BarFoldApp/Panel/NotchPanelView.swift` | P1/P3 | 用固定网格替换 `ScrollView`；去掉常驻 caption/滚动按钮；增加 hover/focus 名称栏、四向键、容量不足提示、不可用态。 |
| `Sources/BarFoldApp/Panel/NotchPanelController.swift` | P1/P2/P3 | 按真实内容尺寸重设窗口；加载/状态尺寸；菜单动作流程；权限撤销与动作 token。 |
| `Sources/BarFoldApp/Panel/NotchPanelCoordinator.swift` | P1 | 把 `NotchPanelGeometry` 传给控制器；不再只传固定 anchor。 |
| `Sources/BarFoldApp/UI/MenuBarItemsView.swift` | P1 | 设置页文案改为“多行网格、无滚动、名称悬停/聚焦显示、空间不足会明示”。 |
| `Sources/BarFoldApp/Panel/NotchPanelModel.swift` | P3 | `NotchPanelCapability`、原因顺序、身份字段与显示顺序；不新增设置 key。 |
| `Sources/BarFoldApp/Panel/NotchPanelActionService.swift` | P2/P3 | 动作前身份重验、能力检查、菜单读取/动作结果；保留现有拒绝守卫。 |
| `Sources/BarFoldApp/MenuBar/MenuBarItemCatalog.swift` | P3 | 增加只读 `resolveTarget`，返回唯一元素与身份元数据；不改 `MenuBarItemSnapshot` 的 Codable 字段集。 |
| `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md` | 全部 | 每阶段开始前追加“准入”，结束后追加“结果”；只追加，不改写历史。 |

**明确不改**：`AGENTS.md`、`README.md`、`CHANGELOG.md`、`Package.swift`、`ControlProtocol.swift`、`BarFoldCLI/`、`scripts/`、`Tests/`、`NotchPanelWindow.swift`（Esc 已由 `cancelOperation` 处理）。

### 依赖

| 依赖 | 用途 | 是否新增 |
|---|---|---|
| `AppKit` / `SwiftUI` | 窗口、网格、焦点、无障碍 | 否 |
| `ApplicationServices`（AX） | 扫描、唯一元素解析、动作 | 否 |
| `CGWindowListCopyWindowInfo` | 只读观察菜单层窗口，不截屏 | 否（现有 `MenuBarProbe` 已用） |
| `MenuBarItemCatalog` / `MenuBarProbe` / `MenuBarGeometry` / `ScreenMapping` | 现有扫描、菜单状态、菜单栏几何、屏幕描述 | 否 |
| `L10n` / `EventLog` / `SettingsStore` / `AutoCollapseController` | 文案、诊断、开关、自动收回 hold | 否 |
| P2-A 原生菜单证据（不实现） | 仅未来 P2-A | 本轮不需要 |
| README 精确同步 / `AGENTS.md` 不改 | P2 真实菜单激活 | README 仅第 102 行；AGENTS 不动 |

无新 SwiftPM 依赖、无新 TCC 权限、无新 CLI/协议。

---

## 4. 计划接口

> 以下为计划接口；实现时若改名，必须同步所有消费方。`AXUIElement` 保持现有 `@unchecked Sendable` 使用方式，不新增强制并发假设。

```swift
// NotchScreenReader.swift
struct NotchPanelGeometry: Equatable {
    var metrics: NotchMetrics
    var notchRect: NSRect
    var screenFrame: NSRect
    var usableFrame: NSRect          // NSScreen.visibleFrame
    var availableContentSize: CGSize // 已扣除菜单栏、底部边距
}

extension NotchScreenReader {
    static func availableContentSize(for metrics: NotchMetrics, on screen: NSScreen) -> CGSize
    static func panelFrame(for geometry: NotchPanelGeometry, contentSize: CGSize) -> NSRect
}

// NotchPanelGridLayout.swift
struct NotchPanelGridLayout: Equatable {
    struct Result: Equatable {
        var columns: Int
        var rows: Int
        var cellSize: CGSize
        var iconSize: CGFloat
        var spacing: CGFloat
        var padding: CGFloat
        var footerHeight: CGFloat
        var panelSize: CGSize
        var capacity: Int
        var hiddenCount: Int
    }
    static func make(itemCount: Int, available: CGSize) -> Result
}

// NotchPanelController.swift
func present(
    geometry: NotchPanelGeometry,
    arrowMinX: Double?,
    screens: [Rect],
    targetScreen: Rect,
    trigger: String
)

// NotchPanelView.swift
init(
    model: NotchPanelModel,
    layout: NotchPanelGridLayout.Result?,
    onActivate: @escaping (NotchPanelItem) -> Void,
    onClose: @escaping () -> Void,
    onRetry: @escaping () -> Void,
    onOpenAccessibilitySettings: @escaping () -> Void
)

// NotchPanelModel.swift / NotchPanelActionService.swift（P3）
struct NotchPanelCapability: Sendable, Equatable {
    var canOpenMenu: Bool
    var reason: String?
    static let supported: Self
    static func unverified(_ reason: String) -> Self
    static func blocked(_ reason: String) -> Self
}

struct MenuBarTargetIdentity: Sendable, Equatable {
    var sourceID: String
    var bundleID: String
    var identifier: String?
    var frame: CGRect
}

enum MenuBarTargetResolution {
    case resolved(AXUIElement, MenuBarTargetIdentity)
    case blocked(String)
}

extension MenuBarItemCatalog {
    func resolveTarget(for item: NotchPanelItem, tolerance: CGFloat) -> MenuBarTargetResolution
}

// P2 真实状态项激活；旧原生菜单/代理菜单接口不再使用
enum NotchPanelActionOutcome: Sendable {
    case menuPresented(frame: CGRect)          // layer-101 + AX 菜单元素都指向图标旁的在屏窗口
    case menuPresentedElsewhere(frame: CGRect) // 菜单在屏内，但不在图标旁；不满足“图标旁”
    case sentUnconfirmed                       // 动作已发送；不能证明菜单出现/位置/归属
    case blocked(String)
    case failed(String)
}

struct NotchPanelMenuWindow: Sendable, Equatable {
    var ownerPID: pid_t
    var frame: CGRect
    var isOnScreen: Bool
}

enum NotchPanelMenuProbe {
    static func layer101Windows() -> [NotchPanelMenuWindow]
    static func newMenuWindow(ownerPID: pid_t, excluding: [NotchPanelMenuWindow]) -> NotchPanelMenuWindow?
}
```

---

## 5. 落版规则（所有阶段）

1. **阶段准入**：在 `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md` 追加“阶段 PX 准入（网格/菜单）”，写明：目标、允许修改文件、接口、验收层级、e2e 决策、仍为 `unverified` 的项。
2. **未落版不动代码**。落版后若必须扩大范围（新文件、新权限、新 CLI、新设置 key），先改文档并回报，不得直接改。
3. **阶段结果**：完成后追加“阶段 PX 结果”，只写实际跑过的命令、退出码和关键输出；未跑写 `not-run: 原因`。
4. **主代理复核**：每阶段结束后检查 diff 是否只含本阶段文件、是否新增权限/协议/设置、是否删除安全守卫；subagent 不做独立评审。
5. **完成声明**：只能声明已跑到的层级。编译通过不等于真机网格/菜单/键盘通过。

---

## 6. 阶段 P1：紧凑多行网格（无滚动）

**目标：** 把单行横向滚动条改成多行图标网格；常规情况全部图标可见；名称只在 hover/聚焦/VoiceOver 出现；四向键与 Esc 可用；边界不越界；极端高度明确提示未显示数量。

**进入条件：** 无。P1 是本轮第一实现阶段。

**Files:**
- Create: `Sources/BarFoldApp/Panel/NotchPanelGridLayout.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchScreenReader.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelView.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelController.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelCoordinator.swift`
- Modify: `Sources/BarFoldApp/UI/MenuBarItemsView.swift`
- Modify: `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`

**Interfaces:**
- 产出：`NotchPanelGeometry`、`NotchPanelGridLayout.Result`、`NotchScreenReader.availableContentSize/panelFrame`、`NotchPanelController.present(geometry:...)`、`NotchPanelView.init(model:layout:...)`。
- 消费：现有 `NotchPanelModel.items/state/message`、`NotchPanelItem.caption/appName/unavailableReason`、`NotchPanelWindow.cancelOperation`、`L10n.t`。

### Task P1.0：落版

- [ ] **Step 1: 写准入**

在进度文档追加：本阶段只改网格/几何/键盘，不改触发集合、不改权限、不加 CLI/设置 key；验收层级为 L0 编译 + 静态检查，L4 真机网格为 `unverified`；e2e `not-run`；旧计划中的滚动/caption/固定高度段落作废。

- [ ] **Step 2: 记录工作树**

运行 `git status --short`，记录已有修改文件；不得回滚或覆盖既有用户改动。

### Task P1.1：纯网格几何

- [ ] **Step 1: 新建 `NotchPanelGridLayout.swift`**

实现 `NotchPanelGridLayout.make(itemCount:available:)`，固定常量（用户本轮口径：紧凑、接近菜单栏密度）：

```swift
static let cell = CGSize(width: 34, height: 34)
static let iconSize: CGFloat = 20      // 18–22 范围内
static let spacing: CGFloat = 4
static let padding: CGFloat = 8
static let footerHeight: CGFloat = 18
static let maxWidth: CGFloat = 640
static let maxColumns: Int = 10         // 保持菜单式紧凑块，不做超宽单行
static let minimumPanelWidth: CGFloat = 160
```

算法：

1. `width = min(maxWidth, max(0, available.width))`；`contentWidth = width - padding * 2`。
2. `widthColumns = contentWidth >= cell.width ? Int((contentWidth + spacing) / (cell.width + spacing)) : 0`；`columns = min(maxColumns, widthColumns)`（宽度不足时为 0，不强行一列）。
3. `chrome = padding * 2 + footerHeight`；`contentHeight = max(0, available.height - chrome)`；`rows = contentHeight >= cell.height ? Int((contentHeight + spacing) / (cell.height + spacing)) : 0`（高度不足时为 0，不强行一行）。
4. `capacity = columns * rows`；`itemCount == 0` 返回 `capacity = 0`、`hiddenCount = 0`，不建网格。
5. `itemCount <= capacity`：`visibleRows = ceil(itemCount / columns)`，`hiddenCount = 0`；宽度只用实际用到的列（`min(columns, itemCount)`），保持像菜单一样窄。
6. 放不下或 `capacity == 0`：使用全部 `rows`，`hiddenCount = itemCount - capacity`；`capacity == 0` 时视图显示“空间不足，还有 N 个未显示”，不渲染网格。
7. `panelSize.width = min(width, max(minimumPanelWidth, padding * 2 + 实际列宽))`；`panelSize.height = min(available.height, padding * 2 + footerHeight + 行高总和)`，`capacity == 0` 时额外留一小段提示高度，但始终不超过 `available.height`。

- [ ] **Step 2: 编译检查**

```bash
swift build -c debug
```

Expected: exit 0。此时只新增纯类型，不改视图。

### Task P1.2：屏幕边界与窗口尺寸

- [ ] **Step 1: 扩展 `NotchScreenReader`**

增加 `availableContentSize(for:on:)`：

- 宽度：`min(640, screen.frame.width - 24)`；
- 高度：`max(0, metrics.bottom - 4 - max(screen.visibleFrame.minY, screen.frame.minY + 12))`；
- 不读取屏幕录制，不截图。

增加 `panelFrame(for:contentSize:)`：

- `width = min(max(1, contentSize.width), max(1, screenFrame.width - 24))`；
- `height = min(max(1, contentSize.height), availableContentSize.height)`；
- 水平中心取刘海中心，左右夹在 `screenFrame.minX + 12 ... screenFrame.maxX - width - 12`；
- 顶边 `metrics.bottom - 4`，底边不低于 `usableFrame.minY + 12`；
- 返回的 frame 不得覆盖菜单栏（`maxY <= metrics.bottom`）。

- [ ] **Step 2: 控制器改用 geometry**

`NotchPanelController.present` 改为接收 `NotchPanelGeometry`，`Request` 保存 geometry；删除固定 `contentHeight = 148` / `statusHeight = 168` 作为 ready 尺寸的做法。

- 加载壳：`CGSize(width: 240, height: 56)`。
- 权限/超时/失败：`CGSize(width: 340, height: 148)`。
- ready：`layout = NotchPanelGridLayout.make(itemCount: model.items.count, available: geometry.availableContentSize)`；`frame = NotchScreenReader.panelFrame(for: geometry, contentSize: layout.panelSize)`。
- 窗口已存在时更新 frame，并用同一 layout 重建 `NotchPanelView`；窗口不存在时创建。
- 指针命中区域继续用 geometry 的菜单栏/面板区域，不使用固定 anchor。
- `close` 清理逻辑不变；`isActive` 仍覆盖 pending 与窗口。

- [ ] **Step 3: 协调器传 geometry**

`NotchPanelCoordinator.presentAfterExpansion` 在取得 `metrics` 后构造：

```swift
let geometry = NotchPanelGeometry(
    metrics: metrics,
    notchRect: NotchScreenReader.notchRect(metrics),
    screenFrame: screen.frame,
    usableFrame: screen.visibleFrame,
    availableContentSize: NotchScreenReader.availableContentSize(for: metrics, on: screen)
)
```

传给 controller；不再传旧 `anchor`。保留 `toggleFrame` 的 `arrowMinX`、`screens`、`targetScreen` 与现有触发守卫。

### Task P1.3：视图改为固定网格

- [ ] **Step 1: 删除滚动结构**

在 `NotchPanelView.swift` 中删除：`PanelViewportWidthKey`、`PanelContentWidthKey`、`ScrollView`、`ScrollViewReader`、`scrollButton`、`scroll`、`hasOverflow`、左右 chevron 按钮。确保文件内不再出现 `ScrollView` / `scrollTo`。

- [ ] **Step 2: 固定网格**

`body` 用 `VStack(spacing: 0)`：

1. 顶部不再常驻名称栏；不预留 `nameStripHeight`。名称只在 hover/键盘聚焦时显示在单行 footer 中，不抢网格高度。
2. 网格：`LazyVGrid(columns: Array(repeating: GridItem(.fixed(layout.cellSize.width), spacing: layout.spacing), count: layout.columns), spacing: layout.spacing)`；`ForEach(displayedItems)`。
3. footer：固定 `footerHeight`，左侧常驻“App 替代图”，有 hover/聚焦项时追加该项名称（单行截断）；右侧显示 `N 项不可用`、`还有 N 个未显示`、关闭按钮 + `Esc`。

`displayedItems = Array(model.items.prefix(layout.capacity))`；`layout.capacity == 0` 时显示“空间不足，未显示图标”状态，不渲染网格。

- [ ] **Step 3: 瓦片与名称**

- 瓦片只显示图标，不显示常驻 caption；尺寸 `layout.cellSize`（34×34），图标使用 `layout.iconSize`（20pt）；聚焦时用描边表示，不再加文字。
- 保留“App 替代图”说明；不可用项显示角标并置灰，不伪装成可点击。
- 可操作项用 `Button`；不可操作项用可聚焦静态视图，不添加 button trait。
- 每项 `.onHover { hoveredID = item.id }`，离开时清空；`.help(helpText)`。
- 名称栏在 hover/focus 变化时更新，显示 `appName` + `title/detail`，有 `unavailableReason` 时追加原因。
- VoiceOver：`.accessibilityLabel` 包含 App 名、标题/描述、同 App 序号；不可用项追加“不可用：原因”，并设置 `.accessibilityValue`。
- 保留 `.regularMaterial`、圆角 12、细描边；去掉大标题/说明段/常驻 caption。

- [ ] **Step 4: 四向键与焦点**

- `@FocusState private var focusedID: String?`；就绪时优先聚焦第一个可操作项，没有可操作项则聚焦第一项。
- `availableItems` 用于激活判断；`displayedItems` 用于网格导航。
- `.onMoveCommand`：
  - 左：同列且 `col > 0` → `index - 1`，否则停住；
  - 右：同列且 `col + 1 < columns` 且 `index + 1 < count` → `index + 1`，否则停住；
  - 上：`row > 0` → `index - columns`，否则停住；
  - 下：`index + columns < count` → `index + columns`；否则若还有下一行，落到 `count - 1`；否则停住。
- 不可用项可聚焦但不能激活；Enter/Space 只在可操作 `Button` 上生效。
- Esc 继续由 `NotchPanelWindow.cancelOperation` 关闭；关闭后 `model.reset()`、取消 timer、释放 window。

### Task P1.4：编译、静态检查与记录

- [ ] **Step 1: 必要编译**

```bash
swift build -c debug
```

Expected: exit 0；只修本阶段文件内的编译问题。

- [ ] **Step 2: 静态核对**

```bash
git diff --check
rg -n "ScrollView|ScrollViewReader|scrollTo|scrollButton|chevron\.left|chevron\.right" Sources/BarFoldApp/Panel/NotchPanelView.swift
```

Expected: `git diff --check` exit 0；`rg` 无匹配。若有匹配，说明滚动未删干净，回到 P1.3。

- [ ] **Step 3: 更新进度**

追加“阶段 P1 结果”：改动文件、编译退出码、静态检查结果；逐条写 `unverified`：真机网格列/行、全部图标可见、极端高度提示、hover/focus 名称、四向键边界、Esc、浅/深色、VoiceOver、多屏/全屏。

**P1 验收边界：**
- 可声明：代码可编译；视图不再使用滚动/翻页；网格容量与边界计算存在；名称/四向键/Esc 代码路径存在。
- 不可声明：真机网格已正确显示、所有图标已可见、键盘/VoiceOver 已通过；这些必须 L4 人工确认。

---

## 7. 阶段 P3：身份、权限与不可用安全降级

**目标：** 在 P1 的网格上，把“能不能操作”从静态布尔改为带原因的能力判断；动作前重验目标身份和权限；不可用项可见、可读、不可误点；不删除现有安全守卫。

**进入条件：** P1 已落版并通过编译；P3 开始前再次落版。

**Files:**
- Modify: `Sources/BarFoldApp/Panel/NotchPanelModel.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelActionService.swift`
- Modify: `Sources/BarFoldApp/MenuBar/MenuBarItemCatalog.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelView.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelController.swift`
- Modify: `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`

**Interfaces:**
- 产出：`NotchPanelCapability`、`MenuBarTargetIdentity`、`MenuBarItemCatalog.resolveTarget(for:tolerance:)`、`NotchPanelItem.capability/isAvailable`。
- 消费：P1 的网格/名称栏/焦点；现有 `AXIsProcessTrusted()`、`MenuBarItemIdentity`、`MenuBarProbe.hasOpenMenu()`。

### Task P3.0：落版

- [ ] **Step 1: 写准入**

写明：本阶段不新增权限/CLI/设置 key；不删除离屏/刘海/ordinal/重复守卫；屏幕外/刘海改为“默认未证明，证据可提升”，不是天然永久不可用；验收为 L0 编译 + L4 人工权限/身份检查（未做写 `unverified`）。

### Task P3.1：能力与身份模型

- [ ] **Step 1: 增加能力类型**

`NotchPanelCapability` 三态：`supported` / `unverified(reason)` / `blocked(reason)`。`NotchPanelItem` 增加 `capability`，`isAvailable` 改为 `capability.canOpenMenu`，`unavailableReason` 优先返回 `capability.reason`。

原因顺序（从高到低）：权限不可用 → 目标身份不唯一/重复 → ordinal/无稳定 ID → 屏幕外 → 刘海遮挡 → 菜单证据未确认 → 元素无可用动作。

- [ ] **Step 2: 计算能力**

**范围修订（2026-11-30，用户新增约束）**：动作不得把菜单开在原生菜单栏顶部。原计划“合格项 → `.supported` → 发送一次 AXPress”作废；`.supported` 只表示“身份/屏幕守卫通过，允许进入动作前身份重验”，不表示已证明能在图标旁打开。

`NotchPanelModel` 在扫描后按现有字段计算：

- 权限不可用 → 模型直接转 `permissionDenied` 并清空旧行（复用现有 `setPermissionDenied`/`tickPointer`），不再为每一行重复存权限原因；
- `!isStableID`、`isDuplicateID` → `.blocked(原因)`；
- 屏幕外/刘海遮挡 → `.unverified("屏幕外/被刘海遮挡；尚未证明菜单会出现在可交互位置")`，保留展示，不可点；
- `isOnScreen && !isUnderNotch` 且稳定/唯一 → `.supported`（仅表示可进入动作前身份重验；动作服务不得发送 AX 动作）；
- P2 若取得证据，只能把对应类别提升为可执行，不得全局放宽，也不得回退到顶部菜单栏打开。

- [ ] **Step 3: 编译检查**

```bash
swift build -c debug
```

Expected: exit 0。此时不改视图，确认模型可编译。

### Task P3.2：动作前身份重验

- [ ] **Step 1: 增加 `resolveTarget`**

在 `MenuBarItemCatalog` 增加只读 `resolveTarget(for:tolerance:)`：

- 复用现有 `element(for:)` 的唯一匹配规则（ordinal 直接拒绝；0 个或多个匹配拒绝）；
- 读取元素当前 `kAXIdentifierAttribute`、`kAXPositionAttribute`、`kAXSizeAttribute`；
- 返回 `MenuBarTargetIdentity(sourceID, bundleID, identifier, frame)`；
- 0 个或多个匹配 → `.blocked("无法唯一确认目标")`；
- bundle 不一致，或当前 frame 与扫描时的 `globalX/width` 相差超过容差 → `.blocked("目标已变化，未执行")`。

- [ ] **Step 2: 动作服务接入**

**范围修订（2026-11-30）**：本阶段不再执行任何 AX 动作。用户禁止“自动在顶部菜单栏打开”；在 P2 真机证据证明菜单会出现在图标旁之前，点击只能给出明确“未验证/未执行”提示，不能发送无法定位的 `AXPress`/`AXShowMenu`。

`NotchPanelActionService.perform` 保留现有顺序，插入：

1. `AXIsProcessTrusted()` 检查；
2. 现有离屏/刘海/重复/ordinal/菜单打开检查（不删除、不放宽）；
3. `resolveTarget`；比较 `sourceID`、`bundleID`、`identifier`，并把 `item.globalX/width` 与当前 frame 的 `minX/width` 比较（容差 2pt）；不一致 → `.blocked("目标已变化，未执行")`；
4. 用重验后的 frame 再确认当前屏幕/刘海状态；
5. 不读取 `AXActionNames`，不调用 `AXUIElementPerformAction`，不返回 `.sent`；
6. 返回 `.unsupported("尚未证明菜单会出现在图标旁；本次未执行，也不会退回顶部菜单栏")`；
7. 只执行一次、不重试、不合成点击、不写 `AXPosition`、不移动图标、不启动 App。

P2 通过后只允许在证据覆盖的类别内重新接入一次动作，并保留本步骤的身份/权限重验。

### Task P3.3：权限撤销与不可用 UI

- [ ] **Step 1: 权限撤销**

- `tickPointer` 每 0.25s 检查 `AXIsProcessTrusted()`；撤销时作废 load/action token、清空旧行、转 `permissionDenied`。
- `activate` 前再检查一次；失败不重试。
- 网格中的不可用项：可聚焦、可读原因、无 button trait、不发送 AX；footer 显示 `N 项不可用`；全部不可用时显示 `0 可操作，N 项不可用`。
- 空间不足时仍显示 `hiddenCount` 提示；不可用项与未显示项分开计数，不能混写。

### Task P3.4：编译与记录

- [ ] **Step 1: 必要编译**

```bash
swift build -c debug
```

Expected: exit 0。

- [ ] **Step 2: 静态核对**

```bash
git diff --check
rg -n "AXPosition|CGEvent|CGDisplayStream|CGWindowListCreateImage|NSAppleScript" Sources/BarFoldApp/Panel Sources/BarFoldApp/MenuBar
```

Expected: `git diff --check` exit 0；`rg` 无新增命中（现有注释/无关命中需逐条说明）。

- [ ] **Step 3: 更新进度**

追加“阶段 P3 结果”：能力矩阵、身份重验字段、权限撤销路径；写 `unverified`：真机权限撤销、重复/ordinal/离屏/刘海项、目标移动、VoiceOver 原因、菜单打开互斥。

**P3 验收边界：**
- 可声明：能力判断有原因；动作前重验身份；权限撤销清空旧行；守卫未删除。
- 不可声明：真实目标已正确识别、权限撤销 UI 已通过、离屏/刘海项已可操作。

---

## 8. 阶段 P2：真实菜单激活（用户已确认取舍）

**目标：** 用户点击面板中的合格图标 → 对真实状态项执行**一次** `AXPress`（优先；真实点击行为，可打开菜单或自定义弹窗），否则 `AXShowMenu`；由目标 App 自己弹出真实菜单/弹窗。成功只表示“激活请求已发送”，不表示目标动作已完成。

**用户已确认的取舍（2026-11-30 修订）：**

- 真实原生菜单只能出现在真实状态项所在位置；**不再追求“面板瓦片旁”的菜单**，也不复制/模拟菜单内容。
- 旧“代理菜单 / P2-B / 读取目标 AXMenu 节点”路径**作废**；上一版代理文件与引用全部删除。
- 用户明确本轮不做新的基线/专项评测/独立复核；因此不设置“先做真机专项评测”的前置门禁。
- 仓库 `AGENTS.md` 继续不改：面板扫描保持只读、不写布局、不移动图标、不伪造屏幕外/刘海遮挡图标可操作、不新增权限。
- 唯一写侧动作：用户点击合格图标后，对**真实状态项**发送一次真实 `AXPress`/`AXShowMenu`。不写 `AXPosition`、不合成鼠标/键盘、不移动光标、不重试、不启动 App。
- `README.md:102` 只做精确同步（仅改这一处措辞，保留其已有未提交修改）；`AGENTS.md` 不改。

**进入条件：**

1. P1 与 P3 已落版并通过编译。
2. 用户已确认“真实菜单只能出现在真实图标位置”的取舍。
3. 不依赖 layer-101 原生菜单证据，也不读取目标菜单树。

**Files：**
- Modify: `Sources/BarFoldApp/Panel/NotchPanelActionService.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelController.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelView.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelModel.swift`（仅删除代理专用方法，如需要）
- Modify: `README.md`（仅第 102 行）
- Modify: `docs/superpowers/plans/2026-11-30-notch-panel-grid-menu.md`
- Modify: `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`
- Delete: `Sources/BarFoldApp/Panel/NotchPanelProxyMenu.swift`（用 `mv` 移入 `~/.Trash/`）
- 不创建 `NotchPanelMenuProbe.swift`

### Task P2.0：落版与边界

- [ ] **Step 1: 写准入**

在进度文档写：用户已确认取舍；不再追求面板瓦片旁菜单；旧代理路径作废；`AGENTS.md` 不改；只读扫描、不写布局、不移动图标、不伪造离屏/刘海项；唯一写侧动作是对真实状态项的一次激活；README 只精确同步一处。验收为 L0 编译 + 固定身份构建/签名检查，真机菜单位置为 `unverified`。

### Task P2.1：真实状态项激活

- [ ] **Step 1: 保留全部守卫**

`NotchPanelActionService` 保留：权限、`capability`、`onScreen`、`underNotch`、`duplicate`、`ordinal`、菜单互斥、`resolveTarget` 唯一匹配、bundle/frame ≤2pt、当前屏幕内、动作前权限复查。

- [ ] **Step 2: 一次真实激活**

新增 `activate(item:screens:notch:)`：读取状态项 `AXActionNames`；优先 `kAXPressAction`，否则 `kAXShowMenuAction`；只执行一次。无可用动作/失败返回可读原因；成功返回“已激活/请求已发送”，不写成目标动作成功。不重试、不合成鼠标、不移动光标、不写 `AXPosition`。

### Task P2.2：控制器与视图

- [ ] **Step 1: 控制器**

`activate(item)` 重验后执行一次激活；成功立即 `close(reason:"menu")`，让目标 App 的菜单/弹窗获得焦点；失败保留面板并在信息区显示原因，不 `markUnavailable`。删除全部 proxy 状态、`presentProxyMenu`、`performProxySelection`、`proxyMenuAnchor`、`isProxyMenuOpen` 分支，恢复 `tickPointer`/`windowDidResignKey` 常规逻辑；保留 `isPerformingAction` 防重复点击。

- [ ] **Step 2: 视图**

`.supported` 行用 Button，help/VoiceOver 写“打开该图标的真实菜单/弹窗”；删除所有“代理菜单/真实 AX 节点/非原生”文案；受限行保持可聚焦只读；信息区首行仍是容量/受限数量，第二行显示最近失败反馈或“点击图标打开真实菜单”；footer/替代图说明保留；严格无滚动/翻页。

### Task P2.3：编译与固定身份

- [ ] **Step 1: 编译**

```bash
swift build -c debug
```

Expected: exit 0。

- [ ] **Step 2: 固定身份构建与签名**

```bash
scripts/build.sh --local-signed
scripts/signing-check.sh
```

Expected: 构建/签名退出码 0；Authority `BarFold Code Signing`、Bundle ID `com.haoran.BarFold`、非 ad-hoc、Sparkle 嵌套签名完整。若失败，保留 debug 结果并如实报告，不改用 ad-hoc 冒充。

- [ ] **Step 3: 静态核对**

```bash
git diff --check
grep -rn "NotchPanelProxyMenu\|proxyMenu\|readMenu\|performMenuItem" Sources
```

Expected: `git diff --check` exit 0；无代理菜单残留引用。

- [ ] **Step 4: 更新进度**

追加“阶段 P2 修订结果”：实际命令、退出码、固定身份/签名结果；写 `unverified`：菜单是否在真实图标处出现、popover 行为、刘海/离屏、权限撤销、多屏。

**P2 验收边界：**
- 可声明：代码只保留“点击 → 一次真实状态项 AXPress/AXShowMenu → 目标 App 自己弹出真实菜单/弹窗”；代理文件与引用已删除；守卫未删除；固定身份构建/签名结果如实记录。
- 不可声明：真实菜单一定出现、一定在真实图标处、所有 App 兼容、AX 请求等于目标动作成功、真机已通过。

---

## 9. 阶段 P4：最终核查

**目标：** 在全部阶段完成后，只做一次必要编译、范围核对、禁令核对和人工验收清单；不重复基线/专项评测/独立评审。

**Files:**
- Modify: `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`

### Task P4.1：最终编译与范围

- [ ] **Step 1: 编译**

```bash
swift build -c debug
```

Expected: exit 0；无新增 error。只修本计划文件内的编译问题。

- [ ] **Step 2: 范围核对**

```bash
git status --short
git diff --check
```

Expected: 只包含本计划列出的文件；`git diff --check` exit 0；`AGENTS.md` 不得改动；`README.md` 只允许第 102 行的精确同步；没有 `Package.swift`、`ControlProtocol.swift`、`BarFoldCLI/`、`scripts/`、`Tests/` 改动。

- [ ] **Step 3: 禁令核对**

```bash
rg -n "ScrollView|ScrollViewReader|scrollTo|scrollButton|Paging|pageCount" Sources/BarFoldApp/Panel/NotchPanelView.swift
rg -n "AXPosition|CGEvent|CGDisplayStream|CGWindowListCreateImage|NSAppleScript" Sources/BarFoldApp/Panel Sources/BarFoldApp/MenuBar
```

Expected: 第一条无匹配；第二条无新增违规命中。若命中，逐条说明是否既有代码/注释，不能用“新功能需要”解释。

### Task P4.2：人工验收清单（由用户/主代理执行，subagent 不代跑）

- [ ] 常规数量：所有隐藏图标在网格内可见，无滚动条、无翻页、无分页。
- [ ] 极端数量/极矮屏幕：单元缩小后仍放不下时，面板明确显示“还有 N 个未显示”，没有静默裁切。
- [ ] hover/聚焦：名称只在 hover/聚焦/VoiceOver 出现，不常驻；名称不截断关键身份。
- [ ] 四向键：上下左右按网格移动，边界停住不循环；Esc 随时关闭；关闭后无透明窗口。
- [ ] 不可用项：屏幕外/刘海/重复/ordinal 项显示原因，不可误点；VoiceOver 能读出原因。
- [ ] 权限撤销：面板显示中撤销辅助功能，旧行清空并转权限说明，不发送 AX。
- [ ] 菜单：若 P2 通过，点击后菜单出现在图标旁并可关闭；若未通过，界面如实说明“未确认”，不假装成功。
- [ ] 浅色/深色、降低动态、多屏/全屏：无不可读、无越界、无孤儿窗口。
- [ ] 替代图说明仍在，且没有被说成实时图标。

### Task P4.3：e2e 决策与记录

- [ ] **Step 1: 记录 e2e 不运行**

在进度文档写：`scripts/e2e.sh` `not-run`；原因见第 11 节。仓库 `AGENTS.md` 要求 UI 改动后跑 e2e，本轮用户只要求必要编译/类型检查，二者冲突由主代理决定；subagent 不运行。

- [ ] **Step 2: 写最终状态**

追加“阶段 P4 结果”：编译退出码、静态检查结果、人工验收哪些 `verified` / 哪些 `unverified`、e2e `not-run`、是否提交（否）。

**P4 验收边界：**
- 可声明：代码可编译；范围未越界；无新增滚动/录屏/图标移动/布局写入；人工清单未跑项已标注。
- 不可声明：e2e 通过、真机 UX 通过、所有 App 菜单兼容、可以发布。

---

## 10. 可并行执行边界

| 工作 | 可并行？ | 说明 |
|---|---|---|
| P1.1 网格数学 + `NotchScreenReader` | 可与 P3.1 并行 | 文件不重叠：P1.1 只碰 `NotchPanelGridLayout.swift` / `NotchScreenReader.swift`；P3.1 只碰 `NotchPanelModel.swift` / `MenuBarItemCatalog.swift`。 |
| P1.2 视图/控制器 | 不与 P3.3 并行 | 两者都改 `NotchPanelView.swift` / `NotchPanelController.swift`，必须串行。 |
| P3.2 动作服务 | 可与 P1.2 部分并行 | `NotchPanelActionService.swift` 与 P1.2 文件不重叠，但依赖 P3.1 的 `capability`；建议 P3.1 完成后再开。 |
| P2 | 不与 P1/P3 并行 | 依赖 P1 网格与 P3 能力矩阵；真实菜单激活不设专项评测门禁。 |
| P4 | 必须最后 | 依赖全部阶段。 |

**推荐执行顺序：** P1.0 → P1.1 ∥ P3.0/P3.1 → P1.2/P1.3 → P3.2/P3.3 → P2 → P4。若不想管理并行冲突，全部串行也可；并行只节省 P1.1/P3.1 的少量时间。

---

## 11. 关键冲突与验证风险

### 11.1 冲突

| # | 冲突 | 证据 | 计划处理 |
|---|---|---|---|
| 1 | 仓库要求 UI 改动后跑 `scripts/e2e.sh`，用户只要求必要编译/类型检查 | `AGENTS.md` 命令段；`scripts/e2e.sh` | 本轮 `e2e not-run`；主代理决定是否在单独授权后运行；不声称 e2e 通过。 |
| 2 | 用户要“点击图标得到真实菜单”，`README.md:102` 写明“不复刻菜单” | `README.md:102` | 用户已确认：真实菜单只能出现在真实图标位置，不再追求面板旁代理菜单。README 仅精确同步第 102 行措辞并保留已有未提交修改；`AGENTS.md` 不改。 |
| 3 | `AGENTS.md` 第 9 条“面板只读扫描”，P2 要发送 AX 动作 | `AGENTS.md` 第 9 条 | 扫描保持只读；不写布局、不移动图标、不伪造离屏/刘海项。唯一写侧动作是用户点击合格图标后，对真实状态项发送一次 `AXPress`/`AXShowMenu`；不读取/复制目标菜单树。不修改 AGENTS。 |
| 4 | 旧计划要求横向滚动/常驻 caption/固定高度，新要求禁止滚动、去文字 | `docs/superpowers/plans/2026-11-30-notch-panel-ux-diagnostics.md` P1.3 | 本计划取代旧布局段落；旧文档不替代新要求。 |
| 5 | 用户说屏幕外/刘海“不天然不可用”，现有代码直接拒绝 | `NotchPanelActionService.swift:30-38`；`NotchPanelItem.isAvailable` | 不直接删守卫；P3 改为带原因的 `capability`；P2 代理只读取真实节点，不放宽离屏/刘海/重复/ordinal 守卫。 |
| 6 | 不申请屏幕录制，但要证明菜单位置 | `README.md:91-95`；现有 `MenuBarProbe` | 只用 layer-101 窗口元数据与 AX；不足以证明时写 `unverified`，不申请录屏。 |
| 7 | 不修改 `AGENTS.md`，但 P2 需要动作路径 | 用户任务约束 | 本阶段不改 AGENTS；只按用户确认的真实菜单激活实现一次 `AXPress`/`AXShowMenu`；README 只精确同步一处。 |

### 11.2 验证风险

- **编译通过 ≠ 网格正确**：SwiftUI 实际列/行、缩放、材质、名称栏截断都可能与计算不一致；必须 L4 人工确认。
- **极限容量**：不同屏幕缩放、Dock、菜单栏高度、刘海宽度会让 `availableContentSize` 与预期不同；`hiddenCount` 可能比预估多，必须真机看提示。
- **P2 运行时风险**：目标可能不提供 `AXPress`/`AXShowMenu`；菜单/弹窗会出现在真实图标位置，可能被刘海、多屏或全屏遮挡；popover 与焦点行为未验证；失败只显示原因，不重试、不伪造。
- **e2e 副作用**：见 11.3；未运行意味着核心折叠链回归未知。
- **无自动化测试**：键盘/焦点/VoiceOver/权限撤销/身份竞态只能人工验证；未跑即 `unverified`。
- **Swift 6 并发**：AX 元素与 detached task 的现有模式不变，但新增菜单观察可能引入时序问题；编译只能发现类型问题，不能证明无竞态。

### 11.3 `scripts/e2e.sh` 只读风险结论（未运行）

已读脚本，确认它会：

1. 运行 `scripts/build.sh --debug --adhoc`，重建并覆盖 `release/<version>/BarFold.app` 的 `Contents/MacOS`、`Contents/Helpers`、`Contents/Frameworks`（`e2e.sh:22-23`）。
2. 用共享 socket 的 `barfold quit` **退出当前运行的 BarFold**（`e2e.sh:25-27`；`Sources/BarFoldProtocol/Paths.swift` 使用真实 support 目录）。
3. `open -n ... --args --test-mode` 启动真实 App；脚本未设置隔离的 `BARFOLD_SUPPORT_DIR`，按现有 `Paths` 实现与旧进度文档记录，test-mode 实例会使用真实 support/socket（`e2e.sh:29-30`；本轮未重新运行验证）。
4. 执行 collapse/expand/wait/probe/selftest/doctor，会移动真实菜单栏图标（折叠/展开）、可能写 `state.json`/偏好（`e2e.sh:64-95`）。
5. `trap cleanup` 只退出 test-mode 实例，**不恢复**运行前的实例和折叠状态（`e2e.sh:16-20`）。

结论：e2e 会打断用户当前 App、覆盖 release 产物、短暂改变菜单栏状态，且不覆盖面板断言。本轮不运行；若主代理要运行，必须先取得对上述副作用的明确授权，并记录/恢复原 PID、折叠状态与 `layoutSettled`。

---

## 12. 验证矩阵

| 阶段 | agent 可运行 | 不可声明 |
|---|---|---|
| P1 | `swift build -c debug`；`git diff --check`；`rg` 无滚动结构 | 真机网格、全显、名称、四向键、Esc、浅/深色、VoiceOver |
| P3 | `swift build -c debug`；`git diff --check`；禁令 `rg` | 权限撤销、身份重验、离屏/刘海/重复项真机行为 |
| P2 | `swift build -c debug`；`scripts/build.sh --local-signed`；`scripts/signing-check.sh`；`git diff --check` | 真机菜单是否在真实图标处出现、popover、刘海/离屏、多屏、权限撤销 |
| P4 | 最终 `swift build -c debug`；范围/禁令核对 | e2e 通过、发布可用、真机 UX 通过 |

**不做**：`swift test`、`scripts/e2e.sh`、GUI/App 启动、AX 真机实验、截图、基线评测、专项评测、独立评审、提交。

---

## 13. 完成后的状态声明模板

只能按实际证据填写：

- P1 编译：是/否；无滚动结构：是/否；真机网格/全显/名称/四向键/Esc：逐项 `verified` / `unverified`。
- P3 编译：是/否；能力矩阵：已加/未加；身份重验：已加/未加；权限撤销清空旧行：代码存在/真机 `unverified`。
- P2：真实菜单激活代码路径存在；固定身份构建/签名结果如实记录；菜单是否在真实图标处出现、popover、刘海/离屏、多屏、权限撤销均为 `unverified`；AGENTS 未改，README 仅第 102 行同步。
- P4 编译：是/否；范围核对：通过/有偏差；e2e：`not-run`（原因）；提交：否。
- 替代图说明：仍在/已改；真实图标：未验证/已获得（本计划默认未获得）。
- 仓库规则：`AGENTS.md` / `README.md` 未修改（除非主代理另行批准）。
