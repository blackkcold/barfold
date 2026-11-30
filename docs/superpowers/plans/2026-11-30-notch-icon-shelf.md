# 刘海屏隐藏图标下方面板 — 实施计划（修订版）

> **For agentic workers:** 按任务顺序执行；每个任务开始前先更新进度记录。本文不含测试任务，不新增 CLI。

**Goal:** 在鼠标悬停菜单栏触发展开时，于该屏刘海下方显示隐藏图标横向条；在可行性证实后再决定能否从面板操作这些图标。click/hotkey 展开保持原行为，不显示面板。

**Architecture:** 复用现有 AX 扫描作为只读数据源；新增 `Sources/BarFoldApp/Panel/` 下的窗口、模型、视图与控制器；在 `AppDelegate` 已有的展开路径上挂钩；用现有设置存储做 opt-in；用现有自动收回控制器做“面板可见时不收回”的保护。不新增控制协议、CLI、状态项或触发方式。

**Tech Stack:** Swift 6 编译器 / Swift 5 language mode，SwiftPM，AppKit + SwiftUI，ApplicationServices（AX）；无新依赖。

**Spec:** `docs/superpowers/specs/2026-11-30-notch-icon-shelf-design.md`

---

## 全局约束

- 只在 `hover` 展开成功后显示；启动恢复、CLI expand、设置页、click、hotkey 展开不显示。
- 不新增 ⌥-点击、悬停刘海、菜单项、CLI 命令、控制协议字段。
- 面板默认关闭；开启后需要辅助功能；核心功能零权限不变。
- 不复制菜单、不启动 App 代替菜单项、不把替代图说成原图、不把失败说成成功。
- 面板可见时自动收回不得收起菜单栏；折叠/睡眠/换屏/退出/引擎异常先关面板。
- 不写 `layout.json`；不移动图标；不写 `AXPosition`。
- GUI、AX、真实运行实例的操作需要单独授权；未授权不执行。
- 不做基线评测、专项评测、单元测试或独立评审；只在全部代码完成后做一次必要编译。
- 仓库强制 UI 改动后跑 `scripts/e2e.sh`；该脚本需要真实桌面，本次未授权，不能运行，也不能声称通过。
- 不提交；文档与代码留在工作树，由用户决定后续动作。

---

## 进入实现前的门槛

P0 没有结论前，不写 P1 的面板代码。P0 必须回答：

1. 展开后，被刘海遮挡/挤出可视区的项，AX 是否仍能返回并稳定识别（U1）。
2. 这些项能否被操作；AX 动作、打开菜单、合成点击哪条可行；菜单会在哪里出现（U2/U3）。
3. 真实图标像素是否可得；若不可得，是否只能用明确标注的替代图（U4）。
4. 刘海屏的可用区域/锚点如何取得（U5）。
5. 面板窗口的 Esc、失焦、点击穿透行为（U6）。

任何一项无解，都必须停止并回报；不能自己改成“展开后点原位置”当成满足需求。

---

## 文件结构

### 新建

| 文件 | 职责 |
|---|---|
| `Sources/BarFoldApp/Panel/NotchScreenReader.swift` | 判断屏幕是否属于刘海屏；读取锚点所需的安全区/辅助区域。具体系统接口由 P0 验证后确定，不硬编码数值。 |
| `Sources/BarFoldApp/Panel/NotchPanelModel.swift` | 只读加载隐藏项；加载/失败状态；不写布局。 |
| `Sources/BarFoldApp/Panel/NotchPanelWindow.swift` | 面板窗口：焦点/层级/关闭行为由 U6 决定；关闭后不得吞点击。 |
| `Sources/BarFoldApp/Panel/NotchPanelView.swift` | 列表、空态、失败态；替代图必须标注。 |
| `Sources/BarFoldApp/Panel/NotchPanelController.swift` | 显示/关闭、锚点、焦点与关闭策略、可见性。 |
| `Sources/BarFoldApp/Panel/HiddenItemActionExecutor.swift` | **仅在 P0 证明可行后创建**：执行用户点击的那一项操作；只执行一次。 |

### 修改

| 文件 | 改动 |
|---|---|
| `Sources/BarFoldApp/AppDelegate.swift` | 在 `hover` 展开成功后调用面板；生命周期收敛。 |
| `Sources/BarFoldApp/Core/SettingsStore.swift` | 增加 `panelEnabled`（默认 false）与快照/校验。 |
| `Sources/BarFoldApp/UI/MenuBarItemsView.swift` | 现有「菜单栏」页：面板开关与权限说明；不新增独立页。 |
| `Sources/BarFoldApp/UI/SettingsView.swift` | 把 `SettingsStore` 传给菜单栏页。 |
| `Sources/BarFoldApp/Interaction/AutoCollapseController.swift` | 面板可见时 hold，不改变武装规则。 |

**不修改**：`ControlProtocol.swift`、`BarFoldCLI/`、`StatusItemController.swift`、`MenuController.swift`、`scripts/`、测试目录、`AGENTS.md`。

---

## Task 0（P0）：版本范围确认与受控观察

**Files:**
- Modify: `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`

**Interfaces:**
- 无代码接口。
- 产出：U1–U6 的原始观察记录；明确的“继续 / 停止 / 重新定范围”结论。

- [ ] **Step 1: 更新进度记录**

写明：当前只做文档；用户是否已批准把该能力纳入版本范围；哪些操作需要单独授权。

- [ ] **Step 2: 取得版本范围决定**

向用户说明：这是 v1 排除项里的聚合面板，不能改名绕过；需要明确批准升级范围，并同意后续修订 `README.md` / `AGENTS.md`。**未批准就停在这里。**

- [ ] **Step 3: 在单独授权下做观察**

需要 GUI/AX/真实运行实例时，先取得用户对具体操作的授权。只做观察，不改系统设置，不长期授权，不安装常驻工具。记录原始结果到进度文档；没有记录就写 `unverified`。

- [ ] **Step 4: 写结论**

按 U1–U6 逐项写“可行 / 不可行 / 仍未知”，并说明对功能的影响。若 U1 或 U2/U3 全不可行，停止并回报；不得把降级方案当成原需求。

---

## Task 1（P1）：只读面板（前提：P0 证明可读取）

**Files:**
- Create: `Sources/BarFoldApp/Panel/NotchScreenReader.swift`
- Create: `Sources/BarFoldApp/Panel/NotchPanelModel.swift`
- Create: `Sources/BarFoldApp/Panel/NotchPanelWindow.swift`
- Create: `Sources/BarFoldApp/Panel/NotchPanelView.swift`
- Create: `Sources/BarFoldApp/Panel/NotchPanelController.swift`
- Modify: `Sources/BarFoldApp/AppDelegate.swift`
- Modify: `Sources/BarFoldApp/Core/SettingsStore.swift`
- Modify: `Sources/BarFoldApp/UI/MenuBarItemsView.swift`
- Modify: `Sources/BarFoldApp/UI/SettingsView.swift`
- Modify: `Sources/BarFoldApp/Interaction/AutoCollapseController.swift`

**Interfaces:**
- `NotchScreenReader.isEligible(_ screen: NSScreen) -> Bool`
- `NotchScreenReader.anchor(for screen: NSScreen) -> Rect?`（只返回锚点矩形，不含写死的尺寸）
- `@MainActor final class NotchPanelModel`：`init(scan: @escaping (@escaping ([MenuBarItemSnapshot]) -> Void) -> Void)`、`load()`、`items`、`state`（加载/空/失败）
- `@MainActor final class NotchPanelController`：`present(anchor:notch:arrowMinX:screens:targetScreen:)`、`close(reason:)`、`isActive`；只由 `hover` 展开路径调用
- `SettingsStore.panelEnabled: Bool`（默认 false）
- `AutoCollapseController.isHeld: () -> Bool`

- [ ] **Step 1: 更新进度记录**

写明本阶段范围、依赖的 P0 结论、仍未验证的点；确认不新增 CLI 与触发方式。

- [ ] **Step 2: 屏幕资格与锚点**

用 P0 验证过的系统接口判断刘海屏并取锚点；取不到时不显示面板，不猜坐标。无刘海屏行为未定，不要顺手加一套。

- [ ] **Step 3: 只读数据**

在 `AppDelegate` 内用独立的 `MenuBarItemCatalog` 做只读扫描（读 `statusItems.toggleFrame` 与屏幕，不经过会保存布局的 `refreshItems`）；`MenuBarItemSnapshot.observedGroup` 只用于判断分组，**不调用 `layoutStore.adopt`/`save`**。只列出当前不可见/被遮挡的项；读不到就进入失败态，不展示假数据。

- [ ] **Step 4: 面板壳**

窗口的焦点/层级/关闭方式按 U6 结论选择；关闭后不得残留可点击窗口，不覆盖菜单栏。视图只做列表/空态/失败态；若用 App 图标，必须标为替代图。

- [ ] **Step 5: 接到已有展开路径**

只在 `AppDelegate.setCollapsed(false, reason:)` 的 `hover` 成功后调用 `present`；其余 reason 不调用。AX 未授权时不调用 `present`。折叠、睡眠、换屏、退出、引擎降级时先 `close`。

- [ ] **Step 6: opt-in 与 hold**

`panelEnabled` 默认 false；设置页说明需要辅助功能。面板可见时 `AutoCollapseController.isHeld` 为 true；不改变 `arm()` 语义。

- [ ] **Step 7: 记录结果**

未获真实实例授权时，只能记录“未验证”，不能声称面板已工作。

---

## Task 2（P2）：从面板操作隐藏项（仅在 P0 证明可行时）

> 进入条件：U2 或 U3 至少一条被证实，且不会把菜单开到不可见位置、不会留下无法关闭的菜单。否则本任务取消，向用户回报“只能展示”。

**Files:**
- Create: `Sources/BarFoldApp/Panel/HiddenItemActionExecutor.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelController.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelView.swift`
- Modify: `Sources/BarFoldApp/AppDelegate.swift`

**Interfaces:**
- `HiddenItemActionExecutor.perform(item:) -> Outcome`（`success` / `unavailable` / `failed`，含可读原因）
- `NotchPanelController.onActivate: ((HiddenItem) -> Void)?`

- [ ] **Step 1: 更新进度记录**

写清采用哪条 P0 证据支持的操作路径，以及仍存在的风险。

- [ ] **Step 2: 实现唯一一条已验证路径**

只在用户明确点击某一项后执行一次；不在面板打开时自动执行，不后台重试，不循环。失败返回可读原因，不假装成功。

- [ ] **Step 3: 失败处理**

失败时面板保持可读状态并说明原因；菜单栏不能停在异常状态。若失败会留下不可见菜单，直接禁用该路径并回报。

- [ ] **Step 4: 记录结果**

没有真实实例授权时写“未验证”；不要用推测替代。

---

## Task 3（P3）：生命周期与最终编译

**Files:**
- Modify: `Sources/BarFoldApp/AppDelegate.swift`
- Modify: `Sources/BarFoldApp/Panel/NotchPanelController.swift`
- Modify: `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`

**Interfaces:**
- 无新接口；只收敛已有路径。

- [ ] **Step 1: 更新进度记录**

列出已实现内容、仍未验证内容、与 v1 规则的最终状态。

- [ ] **Step 2: 生命周期收敛**

退出、睡眠、屏幕变化、引擎降级：先关面板，再走现有展开/恢复；不得留下孤儿窗口或折叠残留。

- [ ] **Step 3: 最终必要编译**

```bash
swift build -c debug
```

Expected: 无 error。编译失败就修到通过；不做其他测试。

- [ ] **Step 4: 记录仓库强制 gate**

写明：`AGENTS.md` 要求 UI 改动后跑 `scripts/e2e.sh`；该脚本需要真实桌面与 AX，本次未获授权，未运行。发布前不能声称 e2e 通过。

---

## 完成后的状态声明模板

只能按实际证据写：

- 已编译：是/否。
- 真实实例观察：已做/未做（未授权）。
- e2e：未运行（未授权）/ 已由有授权的人运行。
- 隐藏项读取：可行/不可行/未验证。
- 隐藏项操作：可行/不可行/未验证。
- 真实图标：可得/不可得/未验证；若用替代图，是否已标注。
- 与 v1 规则：已批准修订/未批准，功能不应发布。

---

## 实现记录（2026-11-30）

实际实现与上面计划的对应关系：

- 新增：`NotchScreenReader.swift`、`NotchPanelModel.swift`、`NotchPanelWindow.swift`、`NotchPanelView.swift`、`NotchPanelController.swift`、`NotchPanelActionService.swift`、`NotchPanelCoordinator.swift`。
- 修改：`AppDelegate.swift`、`SettingsStore.swift`、`MenuBarItemsView.swift`、`SettingsView.swift`、`AutoCollapseController.swift`、`MenuBarItemCatalog.swift`。
- 面板默认 `panelEnabled=false`；只在 `hover` 展开且屏幕有刘海时尝试显示；无新 CLI、无新状态项。
- 隐藏项来自独立只读扫描，未调用 `refreshItems`/`scanItems`，不写 `layout.json`。
- 操作路径已实现但未真机验证：唯一 id 解析、屏幕/刘海检查、`AXActionNames` 选择、只执行一次、失败不重试、不合成点击。
- 复核修复：`MenuBarCatalogScan` 私有 `globalXByID` 提供全局坐标；公开 `MenuBarItemSnapshot` 保持原 Codable 字段集；`element(for:)` 与 ActionService 拒绝 `::n:` ordinal ID，稳定 ID 仍要求唯一；离屏项保留展示但标记不可安全打开，不对其发 AX。
- 用户澄清后的简化：面板先只读扫描、确认有隐藏项后再显示；空结果不弹面板；扫描期间 hold 自动收回；继续跟随现有悬停，不新增入口、不做光标 warp。最新 `swift build -c debug` 退出码 0。
- 0.19 修正：112pt 横向图标条 + 水平滚动；不可用项不可点击；触发屏改用鼠标所在 `NSScreen`；设置文案改为仅右侧空白悬停展开；pending 扫描 3s deadline/指针离开取消。
- 验证：`swift build -c debug` 退出码 0；未运行 tests/e2e/GUI/AX。
- 未完成：真实刘海位置/焦点/键盘、AX 动作结果、真实图像、多屏/全屏、自动收回时序均未验证；仓库强制 e2e 未运行，不能发布。
