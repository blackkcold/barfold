# 面板合成右键中继 / Panel synthetic right-click relay

> 可选，默认关闭。中继会移动指针，按位置发送一次右键。系统不能锁定接收窗口，布局突然变化仍可能误点。尚未通过真机验收。
>
> Optional and off by default. The relay moves the pointer and posts one right-click by position. It cannot lock the receiving window; a sudden layout change could click the wrong icon. Not yet verified on a real desktop.

## 当前状态 / Current status

图标声明 `AXShowMenu` 时只用原生动作，不受中继开关影响。一次完整的物理右键还可使用图标内部明确提供该动作的按钮，条件见下文。两者都不可用时，只有开启 `panelSyntheticRightClickEnabled`，才可尝试中继。

The icon's own `AXShowMenu` takes priority regardless of the setting. A complete physical right-click on a panel tile can also use an eligible button inside the icon, as described below. Only when neither is available and `panelSyntheticRightClickEnabled` is on can the relay be attempted.

中继只接受同一面板图标上配对的、无修饰键的物理右键。目标屏幕由图标和分隔符所在的菜单栏确定，不取面板所在屏，也不取显示器数组中的第一项。图标须与快照属于同一屏、同一进程实例和同一 AX 元素，展开后可见且不与刘海重叠。

Only a matched, unmodified physical right-click on one tile qualifies. The icon and separator determine the target display, not the panel or the first display in a list. The same display, process instance and AX element from the snapshot must still match, with the expanded icon visible and clear of the notch.

## AXShowMenu 与 AXPress / AXShowMenu and AXPress

状态项经常只声明 `AXPress`，但 `AXPress` 是左键语义，不能被当作“探测右键菜单”的动作。`AXShowMenu` 才是应用自己提供的菜单动作；声明了它的目标优先走 AX，尝试不等于成功，失败也不会回退到 `AXPress` 或合成点击。

Status items often advertise only `AXPress`, but `AXPress` is a left-click semantic and is never used to probe a context menu. `AXShowMenu` is the app's own menu action; a target that advertises it has that AX action attempted, which is not a guarantee of success, and an AX failure never falls back to `AXPress` or a synthetic click.

物理右键时，只有图标本身未声明 `AXShowMenu`，才检查其唯一直接子元素。它必须是同进程、启用、父元素指回原图标的 `AXButton` 或 `AXMenuButton`，完全位于图标内、覆盖中心并声明 `AXShowMenu`。两次解析及发送前必须仍是同一目标。图标位置、活动显示器集合或菜单动作不再匹配时不发送。观察的是实际接收动作的元素，不把调用返回当作菜单打开。

Only a physical right-click can select the icon's sole direct child when the icon itself lacks `AXShowMenu`. It must be an enabled `AXButton` or `AXMenuButton` in the same process, point back to the icon, lie within it, cover its centre and advertise `AXShowMenu`. Both resolution reads and the final check must agree on the endpoint. A stale icon position, active display set or action blocks dispatch. The observer watches the actual recipient; a return value does not prove a menu opened.

物理右键找到可用菜单动作后，面板先让位，再读取菜单和窗口的初始状态。读取期间关闭面板会取消请求。发送前复核快照、分隔符、显示器和同一进程中的唯一图标；位置、身份或动作变化则停止。请求被明确拒绝时恢复面板；若可能已发送，不自动重试。

After a physical right-click resolves a menu action, the panel steps aside before sampling the menu and window baselines. Closing during those reads cancels the request. The snapshot, separator, displays and unique icon in the same process are checked again before dispatch. A changed frame, identity or action stops the request. A definite refusal brings the panel back; an uncertain send is never retried automatically.

## 接收窗口与公开 API / Receiving window and public APIs

- 系统级 AX 命中测试可以查询某个点上的命中元素，但“命中了目标 AX 元素”不等于“已经锁定了唯一接收窗口”。
- [`CGEvent.postToPid(_:)`](https://developer.apple.com/documentation/coregraphics/cgevent/posttopid(_:)) 只能指定进程。自有测试图标所在的进程收到事件，但图标控件没有匹配的按下或抬起回执。
- [Thaw 2](https://github.com/thaw-app/Thaw/blob/951fa8f7752c148a2fedf588c5d40f8f6260a445/Thaw/MenuBar/MenuBarItems/MenuBarItemManager/MenuBarItemManager%2BClick.swift#L52-L106) 和 [SaneBar](https://github.com/sane-apps/SaneBar/blob/519c0de107c0200fd5839263b50fea711bdb9cee/Core/Services/AccessibilityClickService.swift#L555-L584) 的思路是由系统按位置分发。`CGEvent.post(tap:)` 指定事件流，不锁定接收窗口。面板不搬动图标、不补发。
- [`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`](https://developer.apple.com/documentation/appkit/nswindow/windownumber(at:belowwindowwithwindownumber:)) 可以查询屏幕点上的窗口号，但它不证明目标 App 会把后续投递的事件路由到那个窗口。
- 两次定位记录相同的最前方鼠标命中窗口。面板让位后，在指针移动前和稳定后分别核对窗口号、系统级 AX 命中、同进程唯一图标、显示器及菜单状态。只比较当前命中，不把窗口号截断或写入事件。窗口不可读或变化时不发送；`windowRouteUnverified` 不再是固定结果。
- 权限和输入检查通过后才创建一对事件，发送前再次检查。只通过 `.cgSessionEventTap` 提交一次按下和抬起。仅当指针仍在目标点且未发现鼠标活动时尝试归位，不抢回用户移动的指针。
- 折叠态快照里的“被刘海遮挡”是**预测**，不是实测；只有当前折叠且这次动作需要展开时，物理右键进入激活后才临时展开并读取 live AX frame。`targetUnderNotch` 只在 live 检查实际执行并判定遮挡时出现；不要把历史日志或预测倒推为本版本实测。预测遮挡、实测遮挡和接收窗口未验证是三个不同的判断。

- A system-wide AX hit test can query the hit element at a point, but hitting the target AX element does not prove a unique receiving window is locked.
- In a test with our own icon, `postToPid` reached its process but neither event was observed at the icon view.
- The session approach used by Thaw 2 and SaneBar relies on system hit testing. `CGEvent.post(tap:)` selects an event stream, not a guaranteed receiving window. The panel neither relocates icons nor retries clicks.
- [`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`](https://developer.apple.com/documentation/appkit/nswindow/windownumber(at:belowwindowwithwindownumber:)) can query a window number at a screen point, but it does not prove the target app routes a later posted event to that window.
- Two resolution reads must agree on the frontmost mouse-hit window. After the panel steps aside, the window, system-wide AX hit, unique pinned icon, displays and menu state are checked before moving the pointer and again after it settles. Window numbers are compared, never truncated or written to events. Missing or changed window hits stop the request; `windowRouteUnverified` is no longer unconditional.
- Permission and input checks precede event creation and run again before posting. One down/up pair goes to `.cgSessionEventTap`. Restoration requires a stationary pointer and unchanged mouse counters, so the relay does not pull the pointer back after user movement.
- A folded snapshot's predicted “under the notch” state is not a live measurement. Only when the panel is currently collapsed and this action needs expansion does a physical right-click enter a temporary expansion and read the live AX frame. `targetUnderNotch` appears only when the live check actually runs and measures occlusion; do not infer a current measurement from an old log or a prediction. Predicted occlusion, measured occlusion and an unverified receiving window are three different judgments.

## 正常请求与诊断/预检边界 / Normal request and diagnostic/preflight boundary

仅在当前折叠且操作需要时临时展开。没有合格的原生动作时，开关关闭返回 `showMenuUnsupported`；开启但来源不合格返回 `syntheticRequiresPhysicalRightClick`。其他检查可能先拒绝。缺少事件合成权限时返回 `eventAccessDenied`，仅在用户点面板按钮时请求权限。授权不会重放原手势。

The bar expands only when collapsed and necessary. With no eligible native action, the selector refuses with `showMenuUnsupported` if the relay is off or `syntheticRequiresPhysicalRightClick` for an ineligible source. Earlier checks may refuse first. Missing event permission returns `eventAccessDenied`. Only the explicit panel button requests access. A grant never replays the gesture.

项目里的 preflight 通常指权限状态查询（辅助功能/事件合成），只在特定诊断或发送路径出现，不是所有启动、左键都会执行。`panel_request` 是另一层只读事件观察；它不改变动作选择、不请求权限、不移动指针、不创建 CGEvent。一次物理右键最多一个 `request` 短标签，可能看到以下阶段，但不是每个请求都齐备四阶段：

The project's “preflight” usually means a permission-state query (Accessibility / event synthesis). It appears only on specific diagnostic or send paths, not on every startup or left click. `panel_request` is a separate read-only event observation; it does not change action selection, request permission, move the pointer or create a CGEvent. One physical right-click has at most one short `request` tag and may show these stages; not every request has all four:

| 阶段 / Stage | 含义 / Meaning |
|---|---|
| `route` | `routed`：已交给 `activate`；`cancelled`/`notStarted`：tile 变了、忙、禁用或面板关闭，未进入激活。`routed` 不代表发送。 |
| `refusal` | 预发送拒绝；`send=notSent`；没有 `transport`/`action`，没有 AX 动作。 |
| `send` | 仅在真正调用发送并完成 settlement 后出现；`send=sent/maybeSent/notSent`。`transport` 是通道（`axAction`/`syntheticRightClick`）；`action` 只记录稳定动作名 `AXShowMenu`/`AXPress`，动态字符串不记录。`sent`/`maybeSent` 不是“菜单已打开”。 |
| `end` | 一次激活交接结束的原因；可能与 send 同时出现，也可能只有 end。 |

- 旧 `panel_activation_refused`、`panel_activation_end`、`panel_activation_timeout` 的字段/语义仍是旧契约；新 `panel_request` 只对物理右键追加关联字段。
- 如果菜单或弹窗可能还开着，仍可浏览图标，但暂停所有图标动作和重新读取，不自动重发。仅当同一次请求观察到原生界面关闭、用户主动折叠且生效、用户确认已关闭，或目标进程实例已改变或退出时，才解除保护。单项未确认不等于其他图标也有故障。
- 日志不是真机验收；模拟/单测不能替代真实菜单。

- The legacy `panel_activation_refused`, `panel_activation_end` and `panel_activation_timeout` events keep their old fields and meaning. The new `panel_request` adds correlation fields only for physical right-clicks.
- While a menu or pop-up may still be open, browsing remains available but icon actions and read retries pause. Nothing is resent automatically. Only a linked close, a successful user-initiated fold, explicit confirmation of closure, or the target process changing or exiting clears the hold. One unconfirmed action does not mark other icons as faulty.
- Logs are not real-device acceptance; simulations and unit tests do not replace the real menu.

## 可复用的本地验证方法 / Reusable local verification

macOS 14+、Swift 6，需已缓存依赖（含 Sparkle）。`--disable-automatic-resolution` 不保证离线。无窗口测试须替换进程、权限、AX 数据、窗口、指针和投递接口，并检查默认参数和异步返回路径。

Use macOS 14+, Swift 6 and cached dependencies including Sparkle. `--disable-automatic-resolution` does not guarantee offline operation. For windowless tests, inject process, permission, AX, window, pointer and posting dependencies, including defaults and asynchronous paths.

```bash
swift build -c debug --disable-automatic-resolution
swift test --disable-automatic-resolution --filter FoldedPanelPredictedNotchEntryTests
```

核对退出码和实际用例集合。`FoldedPanelPredictedNotchEntryTests` 等待控制器的异步请求完成，检查取消、目标变更、明确拒绝时仅一次发送结论，以及关联菜单开闭与恢复的顺序。`FoldedPanelSyntheticSenderTests` 在内存中检查事件，投递使用替身。两者均不证明真实应用收到了右键。

Check the exit status and matched tests. `FoldedPanelPredictedNotchEntryTests` awaits the controller task and checks cancellation, stale targets, a single send verdict on a definite refusal, and the order of linked open, close and restoration. `FoldedPanelSyntheticSenderTests` inspects events in memory and substitutes a recording sink. Neither proves delivery to an app.

### CLI 不是物理右键 / CLI is not a physical right-click

`barfold panel items` 会刷新 surface hold 并读取图标/应用信息，不是零副作用探测；CLI 也不产生物理右键的 `route`/`refusal` 语义。要验证右键路径，使用单测 + 真机门槛；不要把 CLI 的 `panel.activate` 当成 tile 物理右键。

`barfold panel items` refreshes the surface hold and reads icon/app information; it is not a zero-side-effect probe. The CLI also does not produce the physical right-click `route`/`refusal` semantics. Verify the right-click path with unit tests plus the real-device gate; do not treat CLI `panel.activate` as a tile physical right-click.

### 真机门槛 / Real-device gate

单独获得许可的对应安装构建，由用户本人对**面板里的图标**按一次物理右键；确认正确应用的原生菜单可操作、没有错点或双发、没有指针抢夺。可靠观察到菜单关闭后才可自动恢复原折叠态；未确认时菜单栏保持展开。仅隐藏面板不会清除保护，用户手动确认只解除保护，不重发、不自动折叠。日志、模拟、截图和单测都不能替代这一步。当前仓库未声明该项已完成。

A separately permitted installed build, one physical right-click by the user on an icon in the panel; confirm the correct app's native menu is operable, with no misclick or double send and no pointer stealing. Only after the menu is reliably observed closed may the original collapsed state be restored automatically; while unconfirmed, the menu bar stays expanded. Hiding the panel alone does not clear the protection, and manual confirmation only clears the protection: nothing is resent and nothing folds automatically. Logs, simulations, screenshots and unit tests cannot replace this step. This repository does not claim this gate has been completed.

## 如何完全关闭 / How to disable

设置 → 菜单栏 → 刘海下方图标面板 → 关闭「面板右键中继」。关闭后不再发起新的中继或请求事件合成权限。已按下的右键仍会配对抬起，已有的菜单保护不会被开关自动清除。

Settings → Menu Bar → Panel below the notch → turn off “Panel right-click relay”. No new relay or event permission request starts. An already posted down still gets its paired up. Turning the switch off does not clear an existing surface hold.

## 边界 / Boundaries

- 不复制、不绘制原生菜单；不新增屏幕录制、输入监控、私有 API 或后台输入。
- 不在启动、扫描或后台操作；开启开关或授权本身不会触发右键。
- 不移动状态项；面板右键中继不构成移动授权。
- 与 iBar / Hidden Bar / Ice / Bartender 等折叠工具互斥。
- 原生菜单的真实可用性、稳定性与权限行为仍需真机验收。

- No copied or drawn native menus; no screen recording, input monitoring, private APIs or background input.
- No startup, scan or background operation. Enabling the setting or granting permission alone never triggers a click.
- Does not move status items; the relay is not a move authorization.
- Mutually exclusive with iBar / Hidden Bar / Ice / Bartender.
- Real menu availability, stability and permission behavior still require the real-device gate.

## 官方参考 / Official references

- [kAXShowMenuAction](https://developer.apple.com/documentation/applicationservices/kaxshowmenuaction)
- [CGEvent.postToPid(_:)](https://developer.apple.com/documentation/coregraphics/cgevent/posttopid(_:))
- [NSWindow.windowNumber(at:belowWindowWithWindowNumber:)](https://developer.apple.com/documentation/appkit/nswindow/windownumber(at:belowwindowwithwindownumber:))
