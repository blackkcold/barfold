# 鼠标接管与新图标身份：复核后实施计划

> 2026-12-03。用户已确认方案 A+B：移除自动拖拽，保留非阻断提示与显式一键移动；同时修复“缺少稳定标识”的过度拦截。执行按 P0+P2 → P1 → 构建安装 → 复核。

## 目标

1. **P0**：任何 App 启动、任何后台扫描都不得移动真实光标或合成鼠标事件；只有用户显式点击“移入隐藏组”才允许一次可恢复的拖拽。
2. **P2**：新图标以非阻断提示出现在 BarFold 菜单，用户点一次才移动；移动前有准备、失败有说明、结束后光标归位。
3. **P1**：面板不再依赖 `AXIdentifier` 才能操作；用 bundle + 全局 frame + title/detail/identifier 的唯一指纹解析真实目标，失败关闭。
4. **P3**：必要编译、固定身份构建、签名检查、安装、最终复核。

## 全局约束

- 不新增权限、不加录屏、不合成点击、不写 `AXPosition`、不写 `layout.json`（除既有显式移动的布局记录）。
- 不改 CLI/协议 schema；`autoHideNewItems` 保留键但默认 false，设为 true 返回明确错误。
- 任何移动都必须在用户显式操作后执行；不存在后台自动移动。
- 失败关闭：0/多候选、位置变化、权限撤销、刘海/屏幕外都不执行。
- 不改 `Package.swift`、`scripts/`、`BarFoldCLI/`、`ControlProtocol.swift`。

## 阶段 1：移除自动拖拽 + 新图标提示（P0+P2）

### 文件

- Modify `Sources/BarFoldApp/AppDelegate.swift`
- Modify `Sources/BarFoldApp/Control/CommandRouter.swift`
- Modify `Sources/BarFoldApp/MenuBar/MenuBarItemMover.swift`
- Modify `Sources/BarFoldApp/MenuBar/MenuBarItems.swift`（拖拽几何的全局坐标）
- Modify `Sources/BarFoldApp/UI/MenuController.swift`
- Modify `Sources/BarFoldApp/Core/SettingsStore.swift`
- Modify `Sources/BarFoldApp/UI/SettingsView.swift`
- Modify `AGENTS.md`（不变量 15）、`README.md`、`CHANGELOG.md`
- Modify `docs/superpowers/progress/2026-11-30-notch-icon-shelf.md`

### 行为

1. 删除 `handleAppLaunched` / `startNewItemWatcher` / `autoHideNewItems` 的自动移动路径；`didLaunchApplicationNotification` 只用于更新提示状态，不移动。
2. `autoHideNewItems` 默认 false；读取时忽略历史 true；`settings set autoHideNewItems=true` 返回“自动移动已移除”的错误。
3. `MenuBarNewItemDetector` 保留；新图标提示需要连续两次观察确认，只统计当前可见组，避免扫描漏读造成假提示。
4. `MenuController` 在 `showNewIconHint` 开启且有待处理新图标时显示：
   - “新图标（N 个未隐藏）”；
   - 子菜单“移入隐藏组（短暂接管鼠标）”；
   - “暂时忽略”。
5. 显式移动：点击后走既有 `startItemMove`；`startItemMove`/`startMove` 增加 safeMode、鼠标按键按下、已有菜单打开的拒绝；移动结束后光标回到原位置；失败保留可读错误与 undo。
6. 拖拽几何使用全局 x（`scan.globalXByID`），修复非主屏把光标送到错误位置；`MenuBarDragGeometry.plan` 增加全局 x 映射参数。
7. 文档：不再宣称自动移动；AGENTS 不变量 15 改为“任何移动都必须由用户显式触发，不存在后台自动移动”。

### 验收

- 启动任意 App：光标零移动、零合成事件。
- 新图标出现：菜单出现提示，不移动。
- 点击“移入隐藏组”：一次可预期的移动；结束后光标归位；失败有原因、可 undo。
- 非主屏移动：光标落在正确屏幕。

## 阶段 2：指纹身份解析（P1）

### 文件

- Modify `Sources/BarFoldProtocol/MenuBarItems.swift`
- Modify `Sources/BarFoldApp/MenuBar/MenuBarItemCatalog.swift`
- Modify `Sources/BarFoldApp/Panel/NotchPanelModel.swift`
- Modify `Sources/BarFoldApp/Panel/NotchPanelActionService.swift`
- Modify `Sources/BarFoldApp/Panel/NotchPanelView.swift`
- Modify `Tests/BarFoldTests/MenuBarItemsTests.swift`
- Add tests（matcher）
- Modify progress doc

### 接口

```swift
public struct MenuBarItemFingerprint: Equatable, Sendable {
    public var bundleID: String
    public var frame: CGRect
    public var title: String
    public var detail: String
    public var identifier: String
}

public enum MenuBarTargetMatch: Equatable, Sendable {
    case unique(Int)
    case ambiguous
    case none
}

public enum MenuBarTargetMatcher {
    public static func match(
        snapshot: MenuBarItemFingerprint,
        candidates: [MenuBarItemFingerprint],
        tolerance: CGFloat = 2
    ) -> MenuBarTargetMatch
}
```

规则：bundle 相等；frame 的 minX/minY/width 差 ≤ 容差；title/detail/identifier 仅在双方都非空时要求一致；恰好一个候选才 unique。

### 行为

1. `MenuBarCatalogScan` 增加与 `items` 对齐的全局 frame 数组，修复重复 identifier 时 `globalXByID` 覆盖。
2. `NotchPanelModel` 使用每项自己的全局 frame；`NotchPanelItem` 增加全局 frame（或 x/y/width/height）与 identifier；重复检测改为对整次扫描的同 bundle 指纹分组，不再只统计隐藏行。
3. `NotchPanelCapability.evaluate` 删除 `isStableID` 硬拦截；blocked 仅保留：重复指纹、屏幕外、刘海、权限。
4. `NotchPanelActionService` 删除 ordinal 拦截；用指纹解析目标，0/多候选拒绝；保留权限、菜单打开、屏幕、刘海守卫。
5. 文案：移除“缺少稳定标识”；解析失败时给“图标位置已变化，请重新打开面板”等可执行原因。
6. 测试：唯一匹配、零候选、多候选、title 不一致、identifier 不一致、同 bundle 多图标。

### 验收

- 之前 15 项锁定的常规图标在有唯一指纹时变为可操作；点击打开真实菜单。
- 两个无法区分的候选仍锁定；位置变化后拒绝并提示重开面板。
- 多屏使用全局坐标，不跨屏误配。

## 阶段 3：构建、安装、复核（P3）

1. `swift build -c debug`。
2. `scripts/build.sh --local-signed`、`scripts/signing-check.sh`。
3. 退出旧实例、备份到废纸篓、安装、启动、`barfold doctor`。
4. 静态核对：无后台 `CGEvent` 自动路径、无 `AXPosition` 写入、无代理菜单残留、无 `autoHideNewItems` 自动消费者。
5. 进度文档记录实际命令与未验证项。

## 明确不做

- 不恢复自动拖拽，即使加 idle 守卫。
- 不把 frame 写进 `layout.json` 的 key。
- 不放松重复/刘海/屏幕外/权限守卫。
- 不合成点击、不在后台注入输入。
- 不把 AX 请求写成“目标动作已完成”。
