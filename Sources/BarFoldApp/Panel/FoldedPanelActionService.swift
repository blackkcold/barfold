import AppKit
import ApplicationServices
import BarFoldProtocol

/// The user's requested interaction with one icon. The intent is chosen once
/// and never widened: a right-click request must not turn into a plain press.
enum FoldedPanelActionIntent: Sendable, Equatable {
    case press
    case showMenu
}

/// Pure action-name choice. The caller separates AX reads from this decision so
/// tests can prove the selection rules without touching a real process.
///
/// The transport is part of the selection: an icon that advertises
/// `AXShowMenu` always uses AX. An icon that does not may use one synthetic
/// paired right click, but only for a physical tile right-click. There is no
/// `AXPress` probe and no fallback between transports.
enum FoldedPanelActionSelection: Equatable {
    case action(String)
    case syntheticRightClick
    case unsupported(code: String, message: String)
}

/// The one copy for a target without `AXShowMenu`. It is a directive, not a
/// status: no action was sent and no menu was observed, so it must not claim
/// either. The bar is expanded because the panel keeps it that way.
enum FoldedPanelActionCopy {
    static var showMenuUnsupported: String {
        L10n.t(
            "该图标未提供可访问的右键菜单；菜单栏已保持展开，你可以在真实菜单栏手动打开。",
            "This icon does not provide an accessible context menu; the menu bar stays expanded, so you can open it manually in the real menu bar."
        )
    }

    /// A menu request that did not come from a complete physical right-click
    /// cannot use the synthetic transport. It must say why and offer the real
    /// menu bar, never a silent left click.
    static var syntheticRequiresPhysicalRightClick: String {
        L10n.t(
            "此操作无法打开该图标的菜单。请在真实菜单栏找到图标，对它使用物理右键。键盘、VoiceOver、Control-click、CLI 和重试都不会合成点击。",
            "This action cannot open the icon’s menu. Use a physical right-click on the icon in the real menu bar. Keyboard, VoiceOver, Control-click, CLI and retry never synthesize a click."
        )
    }

    /// The one refusal that offers the explicit permission button. It never
    /// requests anything by itself.
    static var eventAccessDenied: String {
        L10n.t(
            "没有事件合成权限，未发送任何鼠标事件。你可以在目标屏幕的菜单栏手动打开，或点下方按钮请求权限；授权后需要重新右键该图标。",
            "Event-synthesis permission is unavailable, so no mouse event was sent. Open it manually in the target display's menu bar, or use the button below to request permission; after granting it, right-click the icon again."
        )
    }

    /// Unavailable or changed window hit. Permission cannot fix a bad route.
    static var windowRouteUnverified: String {
        L10n.t(
            "图标位置的窗口已变化或无法确认，未发送右键。请在真实菜单栏中右键该图标。",
            "The window at the icon changed or could not be verified. No click was sent. Right-click the icon in the real menu bar."
        )
    }

    static var syntheticSendInProgress: String {
        L10n.t(
            "正在打开目标屏幕上的原生界面…",
            "Opening the native surface on the target display…"
        )
    }

    /// One stable reason for each action-gate refusal. The codes are used
    /// by diagnostics and tests; the copy never claims a menu opened.
    static func syntheticGateFailure(_ code: String) -> String {
        switch code {
        case "menuOpen":
            return L10n.t("已有菜单打开，未执行", "A menu is already open; not executed")
        case "menuStateUnknown":
            return L10n.t(
                "无法确认是否有菜单打开，未执行",
                "Whether a menu is open could not be confirmed; not executed"
            )
        case "eventAccessDenied":
            return eventAccessDenied
        case "windowRouteUnverified":
            return windowRouteUnverified
        case "permissionDenied":
            return L10n.t("辅助功能权限不可用，未执行", "Accessibility is unavailable; not executed")
        case "cancelled":
            return L10n.t("动作在发送前已取消，未执行", "The action was cancelled before sending; not executed")
        case "advertisedActionsChanged":
            return L10n.t(
                "图标支持的菜单动作已变化，未发送右键。请刷新图标列表。",
                "The icon's menu actions changed. No click was sent. Refresh the icon list."
            )
        case "syntheticDisabled":
            return L10n.t(
                "合成右键已在发送前关闭，未发送任何鼠标事件。你可以在真实菜单栏手动打开。",
                "The synthetic right-click relay was turned off before sending, so no mouse event was sent. Open it manually in the real menu bar."
            )
        case "inputActive":
            return L10n.t(
                "检测到鼠标按钮或修饰键仍按下，未发送任何鼠标事件。",
                "A mouse button or modifier key is still down, so no mouse event was sent."
            )
        case "inputUnreadable":
            return L10n.t(
                "无法读取当前输入状态，未发送任何鼠标事件。",
                "The current input state could not be read, so no mouse event was sent."
            )
        case "pointerMovedBeforeClaim":
            return L10n.t(
                "指针在发送前移动了，未发送任何鼠标事件；请手动在菜单栏打开。",
                "The pointer moved before sending, so no mouse event was sent; open it manually in the menu bar."
            )
        case "processChanged":
            return L10n.t("目标进程已改变，未执行", "The target process changed; not executed")
        case "processUnconfirmed":
            return L10n.t(
                "无法确认目标进程身份；未执行",
                "The target process identity could not be confirmed; not executed"
            )
        case "hiddenMembershipUnproven":
            return L10n.t(
                "无法证明目标属于本次折叠态隐藏组快照，未执行。",
                "The target could not be proven to belong to this folded hidden-group snapshot; not executed."
            )
        case "targetReplaced":
            return L10n.t(
                "目标 AX 元素已被替换或无法复核，未执行",
                "The target AX element was replaced or cannot be verified; not executed"
            )
        case "stale":
            return L10n.t("图标列表已变化；请重新读取。", "The icon list changed; read again.")
        case "panelVisible":
            return L10n.t("面板未能让出菜单位置，未执行。", "The panel could not yield to the menu. Nothing was sent.")
        case "identityUnstable":
            return L10n.t(
                "目标图标身份或位置尚未稳定，未执行",
                "The target icon identity or position is not stable; not executed"
            )
        case "topologyChanged":
            return L10n.t(
                "显示拓扑已改变，目标菜单栏带不再可用，未执行。",
                "The display topology changed and the target menu bar band is no longer available; not executed."
            )
        case "targetBandChanged":
            return L10n.t(
                "目标图标已换到另一条菜单栏带，未执行",
                "The target moved to another menu bar band; not executed"
            )
        case "targetMoved":
            return L10n.t("目标图标身份或位置已改变，未执行", "The target icon changed; not executed")
        case "targetUnderNotch":
            return L10n.t("目标仍被刘海遮挡，未执行", "The target is still covered by the notch; not executed")
        case "tokenInvalid":
            return L10n.t("请求已失效，未执行", "The request is no longer valid; not executed")
        case "handoffPending":
            return L10n.t(
                "菜单交接尚未结束；不会同时发送第二个动作。",
                "A menu handoff is still pending; no second action is sent."
            )
        case "surfaceHoldPending":
            return L10n.t(
                "上一个图标的原生界面可能仍打开；未发送新的动作。",
                "The previous icon's native surface may still be open; nothing new was sent."
            )
        case "targetUnreadable":
            return L10n.t(
                "暂时无法读取该图标支持的动作，未执行",
                "The actions this icon supports cannot be read right now; not executed"
            )
        case "syntheticRequiresPhysicalRightClick":
            return syntheticRequiresPhysicalRightClick
        case "eventCreationFailed":
            return L10n.t(
                "未能创建这次右键事件，未发送任何鼠标事件。",
                "The right-click events could not be created, so nothing was sent."
            )
        case "pointerUnreadable", "pointerWarpFailed", "pointerMovedDuringWarp":
            return L10n.t(
                "无法安全放置指针，未发送任何鼠标事件；请手动在菜单栏打开。",
                "The pointer could not be placed safely, so nothing was sent; open it manually in the menu bar."
            )
        case "nearestAmbiguous":
            return L10n.t(
                "目标图标不是唯一最近的候选，未发送任何鼠标事件；请手动在菜单栏打开。",
                "The target icon is not the unique nearest candidate, so nothing was sent; open it manually in the menu bar."
            )
        case "hitNoElement", "hitUnavailable", "hitUnreadable",
             "hitAncestorUnreadable", "hitNotTarget", "hitNoTargetAncestor",
             "hitDepthExceeded":
            return L10n.t(
                "系统级命中测试无法证明命中的是目标图标，未发送任何鼠标事件；请手动在菜单栏打开。",
                "The system-wide hit test could not prove the target icon was hit, so nothing was sent; open it manually in the menu bar."
            )
        default:
            return L10n.t(
                "右键安全检查未通过（\(code)），未执行。",
                "The right-click safety check failed (\(code)); not executed."
            )
        }
    }
}

enum FoldedPanelActionSelector {
    /// An unspecified origin is never a physical tile right-click.
    static func choose(
        intent: FoldedPanelActionIntent,
        origin: FoldedPanelActionOrigin = .tilePress,
        advertisedActions: [String],
        syntheticRightClickEnabled: Bool = false
    ) -> FoldedPanelActionSelection {
        switch intent {
        case .press:
            if advertisedActions.contains(kAXPressAction as String) {
                return .action(kAXPressAction as String)
            }
            // A status item that only exposes AXShowMenu still responds to a
            // plain click by opening its menu; keep that existing fallback.
            if advertisedActions.contains(kAXShowMenuAction as String) {
                return .action(kAXShowMenuAction as String)
            }
            return .unsupported(
                code: "noAdvertisedAction",
                message: L10n.t(
                    "该图标不支持打开真实原生界面，未执行",
                    "This icon does not support opening its real native surface; not executed"
                )
            )
        case .showMenu:
            // An advertised AXShowMenu always wins: no synthetic event.
            if advertisedActions.contains(kAXShowMenuAction as String) {
                return .action(kAXShowMenuAction as String)
            }
            guard syntheticRightClickEnabled else {
                // The optional relay is off: exactly the pre-feature refusal,
                // with no permission preflight and no event construction.
                return .unsupported(
                    code: "showMenuUnsupported",
                    message: FoldedPanelActionCopy.showMenuUnsupported
                )
            }
            // Without AXShowMenu the only legal transport is one physical
            // paired right click. AXPress is not used as a probe: it is a
            // left-click semantic and may open a different surface.
            if origin.allowsSyntheticRightClick {
                return .syntheticRightClick
            }
            return .unsupported(
                code: "syntheticRequiresPhysicalRightClick",
                message: FoldedPanelActionCopy.syntheticRequiresPhysicalRightClick
            )
        }
    }
}

/// What one resolved target is allowed to send. This is a pure structural
/// guard: `send` cannot fall back to a different action after resolution, and
/// a synthetic target can never become an AX action (or the reverse).
enum FoldedPanelSendPlan: Equatable {
    case perform(String)
    case syntheticRightClick
    case refuse(code: String, message: String)
}

struct FoldedPanelTarget: @unchecked Sendable {
    var pid: Int32
    var launchDate: Date?
    var bundleID: String
    var intent: FoldedPanelActionIntent
    /// Empty for the synthetic transport; the AX action name otherwise.
    var action: String
    var frame: CGRect
    var hiddenBoundary: CGRect
    var bands: [MenuBarBand]
    var targetBandDisplayID: UInt32
    var separatorBandDisplayID: UInt32
    /// Send and observe the same element. Geometry belongs to the pinned icon,
    /// which can expose its menu on a single direct button instead.
    var element: AXUIElement
    var menuParent: FoldedPanelElementIdentity? = nil
    /// Source of the request. The synthetic transport requires
    /// `.tilePhysicalRightClick`.
    var origin: FoldedPanelActionOrigin = .tilePress
    var transport: FoldedPanelTransport = .axAction
    /// AppKit's frontmost mouse hit, not a local status-item window ID or a
    /// destination to encode in the event. Never persist it across requests.
    var positionWindowNumber: Int? = nil
}

enum FoldedPanelTargetResolution: @unchecked Sendable {
    case ready(FoldedPanelTarget)
    case retry(code: String, message: String)
    /// The target is readable but its frame has not returned to its menu bar
    /// band yet. This is retried read-only for a bounded budget.
    case notReturned(code: String, message: String)
    case blocked(code: String, message: String)
}

enum FoldedPanelSendOutcome: Sendable, Equatable {
    case sent
    /// The AX call was invoked but did not prove whether the target acted.
    /// Callers must observe and keep the bar expanded; they must not retry.
    case maybeSent(code: String, message: String)
    case notSent(code: String, message: String)

    /// Barrier settlement for this outcome. Only a proven no-op may release
    /// the gate as not-sent; every invoked call stays unknown until the hold
    /// and observation settle.
    var dispatchOutcome: AXDispatchOutcome {
        if case .notSent = self { return .notSent }
        return .sentOrUnknown
    }
}

/// One send attempt, including whether it claimed the dispatch gate.
///
/// A claimed execution must not release the gate inside the sender: the caller
/// records the surface hold on the main actor first, then settles the gate.
/// This is the same contract for the AX and the synthetic right-click sender.
struct FoldedPanelSendExecution: Sendable, Equatable {
    var outcome: FoldedPanelSendOutcome
    var transport: FoldedPanelTransport
    var barrierClaimed: Bool
}

final class FoldedPanelActionService: @unchecked Sendable {
    /// One action send gets a longer AX messaging budget than the read scan.
    /// First contact with a cold app can take 40–200 ms; the old 0.2 s budget
    /// produced .cannotComplete (-25204) before the target could answer. This
    /// value is used only around AXUIElementPerformAction, never by scanning.
    static let actionMessagingTimeout: Float = 0.7

    private let catalog = MenuBarItemCatalog()
    /// The shared gate in production; tests inject a local lifecycle.
    var lifecycle: AXDispatchLifecycle = .shared

    // Safety-gate adapters. Defaults use public system APIs; tests replace
    // them so every decision can be proven without AX or a real desktop.
    var isAXTrusted: () -> Bool = { AXIsProcessTrusted() }
    var menuChildren: (AXUIElement) -> FoldedPanelMenuChildrenRead = AXMenuSurfaceObserver.menuChildren
    var menuState: () -> MenuBarMenuState = { MenuBarProbe.menuPresence() }
    var processStatus: (Int32, String, Date?) -> MenuBarItemCatalog.ProcessInstanceStatus = {
        pid, bundleID, launchDate in
        MenuBarItemCatalog.processInstanceStatus(
            pid: pid,
            bundleID: bundleID,
            launchDate: launchDate
        )
    }
    var activeDisplayIDs: () -> Set<UInt32>? = { SystemDisplayTopology.activeDisplayIDs() }
    var positionWindow: (CGPoint, MenuBarBand) -> Int? = SystemDisplayTopology.positionWindow
    var frameReader: (AXUIElement) -> CGRect? = { MenuBarProbe.axFrame(of: $0) }
    var menuAttribute: (AXUIElement, String) -> CFTypeRef? = { element, key in
        AXUIElementSetMessagingTimeout(element, 0.15)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }
    var elementPID: (AXUIElement) -> Int32? = { element in
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }
    var hitTester: SyntheticHitTesting = AXSyntheticHitTester()
    var syntheticSender: FoldedPanelSyntheticSending = FoldedPanelSyntheticSender()
    /// Best-effort geometry event for a notch refusal. Called from the action
    /// task; the controller hops to the main actor before touching UI state.
    var onGeometryRejected: ((FoldedPanelGeometryRejection) -> Void)?
    var advertisedActionsReader: (AXUIElement) -> [String]? = { element in
        AXUIElementSetMessagingTimeout(element, 0.2)
        var raw: CFArray?
        guard AXUIElementCopyActionNames(element, &raw) == .success,
              let actions = raw as? [String] else { return nil }
        return actions
    }
    /// Same-process candidates used for the unique-nearest check and the
    /// anchor re-verification. Nil means the adapter is not injected and the
    /// real catalog is used.
    var candidatesProvider: ((String, Int32) -> MenuBarItemCatalog.MenuBarPinnedExtras)?

    private func pinnedExtras(_ bundleID: String, _ pid: Int32) -> MenuBarItemCatalog.MenuBarPinnedExtras {
        candidatesProvider?(bundleID, pid) ?? catalog.pinnedExtras(bundleID: bundleID, pid: pid)
    }

    private func uniqueIcon(
        _ icon: AXUIElement, pid: Int32, bundleID: String,
        in candidates: [MenuBarItemCatalog.MenuBarExtraTarget]
    ) -> Int? {
        let matches = candidates.indices.filter { CFEqual(candidates[$0].element, icon) }
        guard matches.count == 1, let index = matches.first,
              candidates[index].pid == pid, candidates[index].bundleID == bundleID else { return nil }
        return index
    }

    /// Read afresh for both resolution and send. Unknown is not closed.
    private func menuRefusal() -> String? {
        switch menuState() {
        case .closed: return nil
        case .open: return "menuOpen"
        case .unknown: return "menuStateUnknown"
        }
    }

    func resolveStable(
        item: FoldedPanelItem,
        request: FoldedPanelRequest,
        boundary: CGRect,
        intent: FoldedPanelActionIntent,
        origin: FoldedPanelActionOrigin = .tilePress,
        syntheticRightClickEnabled: Bool = false
    ) async -> FoldedPanelTargetResolution {
        guard isAXTrusted() else {
            return .blocked(
                code: "permissionDenied",
                message: L10n.t("辅助功能权限不可用，未执行", "Accessibility is unavailable; not executed")
            )
        }
        guard item.generation > 0 else {
            return .blocked(
                code: "noSnapshot",
                message: L10n.t("没有可信的图标列表，未执行", "No trustworthy icon list; not executed")
            )
        }
        if let code = menuRefusal() {
            return .blocked(code: code, message: FoldedPanelActionCopy.syntheticGateFailure(code))
        }
        switch processStatus(item.hostPID, item.bundleID, item.launchDate) {
        case .same:
            break
        case .exited:
            return .blocked(
                code: "processChanged",
                message: L10n.t(
                    "目标 App 的进程实例已改变，未执行",
                    "The target app's process instance changed; not executed"
                )
            )
        case .unknown:
            return .blocked(
                code: "processUnconfirmed",
                message: L10n.t(
                    "无法确认目标进程身份；未执行",
                    "The target process identity could not be confirmed; not executed"
                )
            )
        }

        func readTarget() -> FoldedPanelTargetResolution {
            resolveOnce(
                item: item, request: request, boundary: boundary, intent: intent,
                origin: origin, syntheticRightClickEnabled: syntheticRightClickEnabled
            )
        }
        let first = readTarget()
        guard case .ready(let targetOne) = first else { return first }
        try? await Task.sleep(for: .milliseconds(70))
        let second = readTarget()
        guard case .ready(let targetTwo) = second else { return second }
        guard targetOne.pid == targetTwo.pid,
              targetOne.launchDate == targetTwo.launchDate,
              targetOne.intent == targetTwo.intent,
              targetOne.action == targetTwo.action,
              targetOne.transport == targetTwo.transport,
              targetOne.positionWindowNumber == targetTwo.positionWindowNumber,
              targetOne.origin == targetTwo.origin,
              framesEqual(targetOne.frame, targetTwo.frame),
              targetOne.hiddenBoundary == targetTwo.hiddenBoundary,
              targetOne.targetBandDisplayID == targetTwo.targetBandDisplayID,
              targetOne.separatorBandDisplayID == targetTwo.separatorBandDisplayID,
              targetOne.menuParent == targetTwo.menuParent,
              CFEqual(targetOne.element, targetTwo.element) else {
            return .retry(
                code: "identityUnstable",
                message: L10n.t(
                    "目标图标身份或位置尚未稳定，未执行",
                    "The target icon identity or position is not stable; not executed"
                )
            )
        }
        return .ready(targetTwo)
    }

    private func resolveOnce(
        item: FoldedPanelItem,
        request: FoldedPanelRequest,
        boundary: CGRect,
        intent: FoldedPanelActionIntent,
        origin: FoldedPanelActionOrigin,
        syntheticRightClickEnabled: Bool
    ) -> FoldedPanelTargetResolution {
        guard let anchor = item.anchor else {
            return .blocked(
                code: "noAnchor",
                message: L10n.t(
                    "缺少可复核的 AX 目标，未执行",
                    "No verifiable AX target; not executed"
                )
            )
        }
        switch pinnedExtras(item.bundleID, item.hostPID) {
        case .permissionDenied:
            return .blocked(
                code: "permissionDenied",
                message: L10n.t("辅助功能权限不可用，未执行", "Accessibility is unavailable; not executed")
            )
        case .processMissing:
            return .blocked(
                code: "processChanged",
                message: L10n.t("目标进程已改变，请刷新", "The target process changed; refresh")
            )
        case .unavailable:
            return .retry(
                code: "targetUnreadable",
                message: L10n.t("暂时无法读取目标图标", "The target icon cannot be read right now")
            )
        case .items(let candidates):
            guard let index = uniqueIcon(anchor.element, pid: item.hostPID, bundleID: item.bundleID, in: candidates) else {
                return .blocked(
                    code: "targetReplaced",
                    message: L10n.t(
                        "目标 AX 元素已被替换或无法复核，未执行",
                        "The target AX element was replaced or cannot be verified; not executed"
                    )
                )
            }
            let candidate = candidates[index]
            let frame = candidate.frame
            switch FoldedPanelTargetPolicy.check(
                target: frame,
                separator: boundary,
                bands: request.bands
            ) {
            case .reachable:
                break
            case .invalidGeometry:
                return .blocked(
                    code: "invalidGeometry",
                    message: L10n.t(
                        "目标图标几何无效，未执行",
                        "The target icon geometry is invalid; not executed"
                    )
                )
            case .targetUnassigned, .outsideBand:
                return .notReturned(
                    code: "targetNotReturned",
                    message: L10n.t(
                        "目标图标尚未回到它的菜单栏位置",
                        "The target icon has not returned to its menu bar position"
                    )
                )
            case .separatorUnassigned:
                return .blocked(
                    code: "separatorBandUnassigned",
                    message: L10n.t(
                        "无法确定分隔符所在的菜单栏带，未执行",
                        "The separator's menu bar band could not be determined; not executed"
                    )
                )
            case .differentBand(let targetDisplayID, let separatorDisplayID):
                return .blocked(
                    code: "targetOnAnotherDisplay",
                    message: crossDisplayMessage(
                        targetDisplayID: targetDisplayID,
                        separatorDisplayID: separatorDisplayID,
                        bands: request.bands
                    )
                )
            case .underNotch:
                reportGeometryRejected(
                    target: frame,
                    separator: boundary,
                    bands: request.bands,
                    liveFrameSource: "pinnedExtras"
                )
                return .blocked(
                    code: "targetUnderNotch",
                    message: L10n.t(
                        "目标仍被刘海遮挡，未执行",
                        "The target is still covered by the notch; not executed"
                    )
                )
            }
            // Hidden-group membership was proven by the folded read that
            // produced this row and is carried by the AX element identity.
            // After the intentional expansion the icon is supposed to be
            // visible again; checking its expanded frame against the collapsed
            // boundary would reject every valid target.
            guard let targetBand = MenuBarBandLocator.locate(frame, among: request.bands),
                  let separatorBand = MenuBarBandLocator.locateBoundary(
                      boundary,
                      among: request.bands
                  ) else {
                return .blocked(
                    code: "bandUnassigned",
                    message: L10n.t(
                        "无法确定目标或分隔符的菜单栏带，未执行",
                        "The target or separator menu bar band could not be determined; not executed"
                    )
                )
            }
            guard let actions = advertisedActionsReader(candidate.element) else {
                return .blocked(code: "targetUnreadable", message: FoldedPanelActionCopy.syntheticGateFailure("targetUnreadable"))
            }
            let button = intent == .showMenu && origin == .tilePhysicalRightClick
                ? menuButton(of: candidate.element, actions: actions, pid: item.hostPID, frame: frame)
                : nil
            let selection = FoldedPanelActionSelector.choose(
                intent: intent,
                origin: origin,
                advertisedActions: button == nil ? actions : [kAXShowMenuAction as String],
                syntheticRightClickEnabled: syntheticRightClickEnabled
            )
            let action: String
            let positionWindowNumber: Int?
            switch selection {
            case .action(let selected):
                action = selected
                positionWindowNumber = nil
            case .syntheticRightClick:
                guard request.hiddenBoundary == boundary, item.identityConfirmed, !item.isDuplicateID,
                      item.bandDisplayID == targetBand.displayID else {
                    return .blocked(code: "stale", message: FoldedPanelActionCopy.syntheticGateFailure("stale"))
                }
                let point = SyntheticClickGeometry.center(of: frame)
                guard let number = positionWindow(point, targetBand), number > 0 else {
                    return .blocked(code: "windowRouteUnverified", message: FoldedPanelActionCopy.windowRouteUnverified)
                }
                action = ""
                positionWindowNumber = number
            case .unsupported(let code, let message):
                return .blocked(code: code, message: message)
            }
            return .ready(FoldedPanelTarget(
                pid: item.hostPID,
                launchDate: item.launchDate,
                bundleID: item.bundleID,
                intent: intent,
                action: action,
                frame: frame,
                hiddenBoundary: boundary,
                bands: request.bands,
                targetBandDisplayID: targetBand.displayID,
                separatorBandDisplayID: separatorBand.displayID,
                element: button ?? candidate.element,
                menuParent: button == nil ? nil : anchor,
                origin: origin,
                transport: positionWindowNumber == nil ? .axAction : .syntheticRightClick,
                positionWindowNumber: positionWindowNumber
            ))
        }
    }

    /// Emits the live geometry that made the notch gate refuse. The frames are
    /// already in hand at every call site; this only names the bands.
    private func reportGeometryRejected(
        target: CGRect,
        separator: CGRect,
        bands: [MenuBarBand],
        liveFrameSource: String
    ) {
        guard let onGeometryRejected else { return }
        let targetBand = MenuBarBandLocator.locate(target, among: bands)
        let separatorBand = MenuBarBandLocator.locateBoundary(separator, among: bands)
        let notch = targetBand?.notchRect.map {
            CGRect(
                x: CGFloat($0.x),
                y: CGFloat($0.y),
                width: CGFloat($0.width),
                height: CGFloat($0.height)
            )
        }
        onGeometryRejected(FoldedPanelGeometryRejection(
            targetFrame: target,
            separatorFrame: separator,
            targetBandDisplayID: targetBand?.displayID,
            separatorBandDisplayID: separatorBand?.displayID,
            notchRect: notch,
            liveFrameSource: liveFrameSource
        ))
    }

    /// Performs the one AX action. Injectable so unit tests prove the chosen
    /// action and call count without touching a real process.
    var performAX: (AXUIElement, String) -> AXError = { element, action in
        AXUIElementSetMessagingTimeout(element, FoldedPanelActionService.actionMessagingTimeout)
        return AXUIElementPerformAction(element, action as CFString)
    }

    /// One send attempt. A claimed result leaves the dispatch gate held; the
    /// controller installs the hold and then calls `settleBarrier`.
    func send(
        _ target: FoldedPanelTarget,
        token: UUID,
        syntheticRightClickEnabled: Bool = false,
        syntheticAuthorization: (() -> Bool)? = nil
    ) -> FoldedPanelSendExecution {
        func reject(_ code: String, _ message: String) -> FoldedPanelSendExecution {
            // A pre-claim refusal proves nothing was sent; release the
            // validating token if it is still this one.
            lifecycle.rejectClaim(token)
            return FoldedPanelSendExecution(
                outcome: .notSent(code: code, message: message),
                transport: target.transport,
                barrierClaimed: false
            )
        }

        guard isAXTrusted() else {
            return reject(
                "permissionDenied",
                L10n.t("辅助功能权限已撤销，未执行", "Accessibility was revoked; not executed")
            )
        }
        if let code = menuRefusal() {
            return reject(code, FoldedPanelActionCopy.syntheticGateFailure(code))
        }
        switch processStatus(target.pid, target.bundleID, target.launchDate) {
        case .same:
            break
        case .exited:
            return reject(
                "processChanged",
                L10n.t("目标进程已改变，未执行", "The target process changed; not executed")
            )
        case .unknown:
            return reject(
                "processUnconfirmed",
                L10n.t(
                    "无法确认目标进程身份；未执行",
                    "The target process identity could not be confirmed; not executed"
                )
            )
        }
        let icon = target.menuParent?.element ?? target.element
        guard let frame = frameReader(icon),
              framesEqual(frame, target.frame) else {
            return reject(
                "targetMoved",
                L10n.t("目标图标身份或位置已改变，未执行", "The target icon changed; not executed")
            )
        }
        let targetCheck = FoldedPanelTargetPolicy.check(
            target: frame,
            separator: target.hiddenBoundary,
            bands: target.bands
        )
        switch targetCheck {
        case .reachable:
            break
        case .differentBand(let targetDisplayID, let separatorDisplayID):
            return reject(
                "targetOnAnotherDisplay",
                crossDisplayMessage(
                    targetDisplayID: targetDisplayID,
                    separatorDisplayID: separatorDisplayID,
                    bands: target.bands
                )
            )
        case .targetUnassigned, .outsideBand:
            return reject(
                "targetMoved",
                L10n.t("目标图标已离开菜单栏，未执行", "The target icon left the menu bar; not executed")
            )
        case .underNotch:
            reportGeometryRejected(
                target: frame,
                separator: target.hiddenBoundary,
                bands: target.bands,
                liveFrameSource: "send.axFrame"
            )
            return reject("targetUnderNotch", FoldedPanelActionCopy.syntheticGateFailure("targetUnderNotch"))
        case .invalidGeometry:
            return reject(
                "invalidGeometry",
                L10n.t("目标图标几何无效，未执行", "The target icon geometry is invalid; not executed")
            )
        case .separatorUnassigned:
            return reject(
                "separatorBandUnassigned",
                L10n.t(
                    "无法确定分隔符所在的菜单栏带，未执行",
                    "The separator's menu bar band could not be determined; not executed"
                )
            )
        }
        guard let band = MenuBarBandLocator.locate(frame, among: target.bands),
              band.displayID == target.targetBandDisplayID else {
            return reject(
                "targetMoved",
                L10n.t("目标图标已换到另一条菜单栏带，未执行", "The target moved to another menu bar band; not executed")
            )
        }
        // The expanded frame is checked against the target's own band above.
        // Hidden-group membership is the folded read's identity proof; it is
        // deliberately not re-tested against the expanded boundary.
        switch Self.sendPlan(for: target) {
        case .refuse(let code, let message):
            return reject(code, message)
        case .syntheticRightClick:
            // The boolean is the snapshot taken when the send was invoked; the
            // closure is the live setting, re-read at the claim instant. Either
            // one saying "off" refuses before any event is constructed.
            guard syntheticRightClickEnabled else {
                // The optional relay was turned off after resolution. Refuse
                // with the pre-feature copy; constructing no event, checking
                // no warp and requesting no permission.
                return reject(
                    "showMenuUnsupported",
                    FoldedPanelActionCopy.showMenuUnsupported
                )
            }
            if let syntheticAuthorization, !syntheticAuthorization() {
                return reject(
                    "syntheticDisabled",
                    FoldedPanelActionCopy.syntheticGateFailure("syntheticDisabled")
                )
            }
            let clickPoint = SyntheticClickGeometry.center(of: frame)
            // The panel has yielded. Check the live route before acquiring
            // pointer/event access, then repeat after the pointer stabilizes.
            if let code = relayRefusal(target, frame: frame, band: band, point: clickPoint) {
                return reject(code, FoldedPanelActionCopy.syntheticGateFailure(code))
            }
            let plan = FoldedPanelSyntheticPlan(
                token: token,
                clickPoint: clickPoint,
                lifecycle: lifecycle,
                finalValidation: { [self] in
                    syntheticFinalValidation(target: target, clickPoint: clickPoint)
                },
                isStillAuthorized: { syntheticAuthorization?() ?? syntheticRightClickEnabled }
            )
            switch syntheticSender.send(plan) {
            case .notSent(let code, let message):
                return FoldedPanelSendExecution(
                    outcome: .notSent(code: code, message: message),
                    transport: .syntheticRightClick,
                    barrierClaimed: false
                )
            case .claimedSent:
                return FoldedPanelSendExecution(
                    outcome: .sent,
                    transport: .syntheticRightClick,
                    barrierClaimed: true
                )
            }
        case .perform(let action):
            if target.intent == .showMenu && target.origin == .tilePhysicalRightClick {
                // A cached AX handle may still answer after leaving the menu bar.
                // Re-read this process, not every application or a nearby icon.
                guard case .items(let candidates) = pinnedExtras(target.bundleID, target.pid),
                      let index = uniqueIcon(icon, pid: target.pid, bundleID: target.bundleID, in: candidates),
                      framesEqual(candidates[index].frame, target.frame) else {
                    return reject("targetReplaced", FoldedPanelActionCopy.syntheticGateFailure("targetReplaced"))
                }
                guard let actions = advertisedActionsReader(icon) else {
                    return reject("targetUnreadable", FoldedPanelActionCopy.syntheticGateFailure("targetUnreadable"))
                }
                if target.menuParent != nil {
                    guard let button = menuButton(of: icon, actions: actions, pid: target.pid, frame: frame),
                          CFEqual(button, target.element) else {
                        return reject("targetReplaced", FoldedPanelActionCopy.syntheticGateFailure("targetReplaced"))
                    }
                } else if !actions.contains(action) {
                    return reject("advertisedActionsChanged", L10n.t(
                        "该图标的菜单动作已失效，未发送请求。请刷新图标列表。",
                        "The icon's menu action is no longer available. Nothing was sent. Refresh the icon list."
                    ))
                }
                guard activeDisplayIDs() == Set(target.bands.map(\.displayID)) else {
                    return reject("topologyChanged", FoldedPanelActionCopy.syntheticGateFailure("topologyChanged"))
                }
                if let code = menuRefusal() {
                    return reject(code, FoldedPanelActionCopy.syntheticGateFailure(code))
                }
            }
            // The one claim. All validation above is before it; after this
            // point the gate stays held until the controller records the
            // surface hold.
            guard lifecycle.barrier.claim(token) else {
                return FoldedPanelSendExecution(
                    outcome: .notSent(
                        code: "cancelled",
                        message: L10n.t(
                            "动作在发送前已取消，未执行",
                            "The action was cancelled before sending; not executed"
                        )
                    ),
                    transport: .axAction,
                    barrierClaimed: false
                )
            }
            let error = performAX(target.element, action)
            return FoldedPanelSendExecution(
                outcome: Self.outcome(for: error),
                transport: .axAction,
                barrierClaimed: true
            )
        }
    }

    /// The last live checks, run after the warp stabilized and immediately
    /// before the claim. No network, logging, UI or actor hop happens between
    /// this returning `.valid` and the two posts.
    private func syntheticFinalValidation(
        target: FoldedPanelTarget,
        clickPoint: CGPoint
    ) -> FoldedPanelSyntheticValidation {
        func invalid(_ code: String) -> FoldedPanelSyntheticValidation {
            .invalid(code: code, message: FoldedPanelActionCopy.syntheticGateFailure(code))
        }

        guard isAXTrusted() else { return invalid("permissionDenied") }
        guard processStatus(target.pid, target.bundleID, target.launchDate) == .same else {
            return invalid("processChanged")
        }
        guard let liveFrame = frameReader(target.element) else {
            return invalid("targetMoved")
        }
        switch FoldedPanelTargetPolicy.check(
            target: liveFrame,
            separator: target.hiddenBoundary,
            bands: target.bands
        ) {
        case .reachable:
            break
        case .underNotch:
            reportGeometryRejected(
                target: liveFrame,
                separator: target.hiddenBoundary,
                bands: target.bands,
                liveFrameSource: "finalValidation.axFrame"
            )
            return invalid("targetUnderNotch")
        case .differentBand, .targetUnassigned, .outsideBand,
             .separatorUnassigned, .invalidGeometry:
            return invalid("targetMoved")
        }
        guard let band = MenuBarBandLocator.locate(liveFrame, among: target.bands),
              band.displayID == target.targetBandDisplayID else {
            return invalid("targetBandChanged")
        }
        if let code = relayRefusal(target, frame: liveFrame, band: band, point: clickPoint) {
            return invalid(code)
        }
        return .valid
    }

    /// Public AX hit testing uses window z-order. Check the frontmost mouse
    /// window at that same position as well: a PID, local NSStatusItem window
    /// number or a match somewhere in the menu bar is not a position route.
    private func relayRefusal(
        _ target: FoldedPanelTarget, frame: CGRect, band: MenuBarBand, point: CGPoint
    ) -> String? {
        guard let window = target.positionWindowNumber, window > 0 else { return "windowRouteUnverified" }
        guard band.displayID == target.separatorBandDisplayID else { return "targetBandChanged" }
        guard frame.contains(point), framesEqual(frame, target.frame),
              SyntheticClickGeometry.isWithinDrift(
                referenceCenter: SyntheticClickGeometry.center(of: target.frame), liveFrame: frame
              ) else { return "targetMoved" }
        guard case .items(let candidates) = pinnedExtras(target.bundleID, target.pid) else {
            return "targetUnreadable"
        }
        guard let index = uniqueIcon(target.element, pid: target.pid, bundleID: target.bundleID, in: candidates),
              elementPID(target.element) == target.pid else {
            return "targetReplaced"
        }
        let candidate = candidates[index].frame
        guard framesEqual(candidate, frame), candidate.contains(point),
              SyntheticClickGeometry.isWithinDrift(referenceCenter: point, liveFrame: candidate),
              band.contains(candidate), !band.intersectsNotch(candidate) else { return "targetMoved" }
        guard SyntheticClickGeometry.isUniqueNearest(
            clickPoint: point,
            candidateCenters: candidates.map { SyntheticClickGeometry.center(of: $0.frame) },
            targetIndex: index
        ) else { return "nearestAmbiguous" }

        guard let actions = advertisedActionsReader(target.element) else { return "targetUnreadable" }
        let native = actions.contains(kAXShowMenuAction as String)
            || menuButton(of: target.element, actions: actions, pid: target.pid, frame: frame) != nil
        if native { return "advertisedActionsChanged" }
        switch hitTester.chain(at: point, target: target.element) {
        case .noElement:
            return "hitNoElement"
        case .unreadable(let code):
            return code
        case .resolved(let hit, let ancestors):
            if case .refused(let code) = SyntheticHitPolicy.evaluate(hit: hit, ancestors: ancestors) {
                return code
            }
        }
        let facts = SyntheticSendFacts(
            menuState: menuState(),
            topologySame: activeDisplayIDs() == Set(target.bands.map(\.displayID)),
            originIsPhysicalRightClick: target.origin.allowsSyntheticRightClick,
            windowRouteProven: positionWindow(point, band) == window
        )
        switch SyntheticSendGate.decide(facts) {
        case .syntheticRightClick: return nil
        case .axShowMenu: return "advertisedActionsChanged"
        case .refuse(let code): return code
        }
    }

    /// Releases a claimed gate after the caller installed (or declined) the
    /// surface hold. Never called before the hold settlement.
    func settleBarrier(token: UUID, outcome: FoldedPanelSendOutcome, claimed: Bool) {
        guard claimed else { return }
        lifecycle.settleClaimed(token, outcome.dispatchOutcome)
    }

    /// An invoked AX action can remain uncertain even if the call timed out.
    static func outcome(for error: AXError) -> FoldedPanelSendOutcome {
        switch AXActionDelivery.classify(error) {
        case .performed:
            return .sent
        case .unknown:
            return .maybeSent(
                code: "axError\(error.rawValue)",
                message: L10n.t(
                    "请求已发出，但系统没有及时确认结果；不会重试。",
                    "The request was sent, but the system did not confirm it in time; it will not be retried."
                )
            )
        case .notPerformed:
            return .notSent(
                code: "axError\(error.rawValue)",
                message: L10n.t(
                    "AX 拒绝执行该动作（错误 \(error.rawValue)），未执行。",
                    "AX refused the action (error \(error.rawValue)); not executed."
                )
            )
        }
    }

    static func sendPlan(for target: FoldedPanelTarget) -> FoldedPanelSendPlan {
        switch target.transport {
        case .syntheticRightClick:
            guard target.intent == .showMenu,
                  target.origin.allowsSyntheticRightClick,
                  target.menuParent == nil,
                  target.action.isEmpty else {
                return .refuse(
                    code: "invalidSyntheticTransport",
                    message: L10n.t(
                        "右键合成与请求来源或动作不一致，未执行。",
                        "The synthetic right click does not match the request source or action; not executed."
                    )
                )
            }
            return .syntheticRightClick
        case .axAction:
            break
        }
        switch target.intent {
        case .press:
            guard target.action == kAXPressAction as String
                || target.action == kAXShowMenuAction as String else {
                return .refuse(
                    code: "invalidAction",
                    message: L10n.t("动作与请求不一致，未执行", "The action does not match the request; not executed")
                )
            }
        case .showMenu:
            guard target.action == kAXShowMenuAction as String else {
                return .refuse(
                    code: "showMenuUnsupported",
                    message: FoldedPanelActionCopy.showMenuUnsupported
                )
            }
        }
        return .perform(target.action)
    }

    private func crossDisplayMessage(
        targetDisplayID: UInt32,
        separatorDisplayID: UInt32,
        bands: [MenuBarBand]
    ) -> String {
        let targetName = bands.first { $0.displayID == targetDisplayID }?.displayName
            ?? "display \(targetDisplayID)"
        let separatorName = bands.first { $0.displayID == separatorDisplayID }?.displayName
            ?? "display \(separatorDisplayID)"
        return FoldedPanelSurfaceCopy.crossDisplay(
            targetName: targetName,
            targetDisplayID: targetDisplayID,
            separatorName: separatorName,
            separatorDisplayID: separatorDisplayID
        )
    }

    /// Do not search descendants or neighbouring extras. Require both sides
    /// of the parent relation and a button covering the icon's centre.
    private func menuButton(
        of icon: AXUIElement, actions: [String], pid: Int32, frame: CGRect
    ) -> AXUIElement? {
        guard !actions.contains(kAXShowMenuAction as String),
              let children = menuAttribute(icon, kAXChildrenAttribute) as? [AXUIElement],
              children.count == 1, let child = children.first, !CFEqual(child, icon),
              elementPID(child) == pid,
              let parent = menuAttribute(child, kAXParentAttribute),
              CFGetTypeID(parent) == AXUIElementGetTypeID(), CFEqual(parent, icon),
              let role = menuAttribute(child, kAXRoleAttribute) as? String,
              role == kAXButtonRole || role == kAXMenuButtonRole,
              menuAttribute(child, kAXEnabledAttribute) as? Bool == true,
              let bounds = frameReader(child), frame.contains(bounds),
              bounds.contains(CGPoint(x: frame.midX, y: frame.midY)),
              advertisedActionsReader(child)?.contains(kAXShowMenuAction as String) == true
        else { return nil }
        return child
    }

    private func framesEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 2
            && abs(lhs.minY - rhs.minY) <= 2
            && abs(lhs.width - rhs.width) <= 2
            && abs(lhs.height - rhs.height) <= 2
    }
}
