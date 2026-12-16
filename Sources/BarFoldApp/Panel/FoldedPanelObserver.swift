import AppKit
import ApplicationServices
import BarFoldProtocol

/// What one AX children read proved about the target's menu relation.
enum FoldedPanelMenuChildrenRead: Equatable {
    case readable(hasMenu: Bool)
    case unreadable
}

/// Pure role classification for one children array. An unknown role is never
/// treated as "not a menu": that would turn an unreadable child into a false
/// "menu closed" report.
enum FoldedPanelMenuChildrenClassifier {
    static func classify(
        childrenReadable: Bool,
        roles: [String?]
    ) -> FoldedPanelMenuChildrenRead {
        guard childrenReadable else { return .unreadable }
        guard roles.allSatisfy({ $0 != nil }) else { return .unreadable }
        return .readable(hasMenu: roles.contains { $0 == (kAXMenuRole as String) })
    }
}

/// Best-effort public AX relation: the clicked status item's own AX children
/// must expose an AXMenu element that appears after the action and disappears
/// later. If the target app does not expose that relation, the observer reports
/// unavailable instead of guessing from PID/proximity/focus.
///
/// The observer is an actor: AX reads never run on the main actor, and a later
/// handoff creates a fresh instance instead of mutating this one.
actor AXMenuSurfaceObserver {
    /// One cold AX read can take 40–200 ms. The old 0.15 s budget reported
    /// unreadable before the target could answer; this is the same 0.7 s budget
    /// the action send uses, pending real-device calibration.
    static let surfaceMessagingTimeout: Float = 0.7
    /// Every role read is bounded too. A child that cannot answer is unknown,
    /// not "not a menu".
    static let roleMessagingTimeout: Float = 0.15

    private var machine = NativeSurfaceObservationMachine()
    private let service: FoldedPanelActionService

    init(service: FoldedPanelActionService) {
        self.service = service
    }

    /// Establish the baseline before the AX action. A menu already present at
    /// baseline means this handoff cannot attribute a new native surface; it is
    /// reported as unavailable rather than observed.
    func start(target: FoldedPanelTarget) -> NativeSurfaceObservationMachine.StartResult {
        guard service.isAXTrusted() else {
            return .unavailable(.accessibilityUnavailable)
        }
        switch service.menuChildren(target.element) {
        case .readable(let hasMenu):
            return machine.start(
                token: UUID().uuidString,
                baselineMenuPresent: hasMenu
            )
        case .unreadable:
            return .unavailable(.baselineUnreadable)
        }
    }

    func poll(token: String, target: FoldedPanelTarget) -> NativeSurfaceEvent {
        guard service.isAXTrusted() else {
            return .unavailable(.accessibilityUnavailable)
        }
        // Nil means the AX children could not be read this poll. That is not
        // "menu closed"; the machine keeps the open state until a readable
        // empty poll confirms the linked surface closed.
        switch service.menuChildren(target.element) {
        case .readable(let hasMenu):
            return machine.poll(token: token, menuPresent: hasMenu)
        case .unreadable:
            return .unavailable(.targetChildrenUnreadable)
        }
    }

    static func menuChildren(of element: AXUIElement) -> FoldedPanelMenuChildrenRead {
        AXUIElementSetMessagingTimeout(element, surfaceMessagingTimeout)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &raw) == .success,
              let raw, let values = raw as? [AXUIElement] else {
            return .unreadable
        }
        let roles: [String?] = values.map { value in
            AXUIElementSetMessagingTimeout(value, roleMessagingTimeout)
            var roleRaw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(value, kAXRoleAttribute as CFString, &roleRaw) == .success,
                  let roleRaw, CFGetTypeID(roleRaw) == CFStringGetTypeID() else {
                return nil
            }
            return ((roleRaw as! CFString) as String)
        }
        return FoldedPanelMenuChildrenClassifier.classify(
            childrenReadable: true,
            roles: roles
        )
    }
}

/// User-facing copy for the observation result. Nothing here may claim the
/// menu opened; only a linked AX relation may say that.
enum FoldedPanelSurfaceCopy {
    static var candidate: String {
        L10n.t(
            "检测到可能的原生界面；请在目标屏幕的菜单栏查看。关闭后可手动恢复折叠。",
            "A possible native surface was detected; check the target display's menu bar. Restore folding manually after closing it."
        )
    }

    static var unconfirmed: String {
        L10n.t(
            "未能确认菜单是否打开；请求不会自动重发。请查看目标屏幕的菜单栏。",
            "Could not confirm whether the menu opened; the request is not resent automatically. Check the target display's menu bar."
        )
    }

    /// Only a linked AX relation may use this copy. It names the target
    /// display because the menu appears on that display's real menu bar, not
    /// under the shelf.
    static func syntheticLinked(displayName: String) -> String {
        L10n.t(
            "已检测到目标的原生界面；请在「\(displayName)」菜单栏查看。",
            "The target's native surface was detected; check the \"\(displayName)\" menu bar."
        )
    }

    /// Observation was available but the window did not prove a linked
    /// surface. It says exactly that; it does not claim the menu opened.
    static func syntheticUnobserved(displayName: String) -> String {
        L10n.t(
            "请求已发送，尚未检测到原生界面；请查看「\(displayName)」菜单栏。",
            "The request was sent, but no native surface has been detected yet; check the \"\(displayName)\" menu bar."
        )
    }

    /// Observation could not run at all (for example the target exposes no AX
    /// children). Honest about the missing evidence.
    static func syntheticObservationUnavailable(displayName: String) -> String {
        L10n.t(
            "请求已发送，无法确认目标是否响应；请查看「\(displayName)」菜单栏。",
            "The request was sent, but whether the target responded cannot be confirmed; check the \"\(displayName)\" menu bar."
        )
    }

    /// A new window is a candidate at most; it never proves a menu opened.
    static func syntheticCandidateWindow(displayName: String) -> String {
        L10n.t(
            "检测到目标进程的新窗口候选，但不能证明是菜单；请查看「\(displayName)」菜单栏。",
            "A new window candidate from the target process was detected, but it does not prove a menu opened; check the \"\(displayName)\" menu bar."
        )
    }

    /// A new global layer-101 window whose owner cannot be proven. The copy
    /// deliberately does not attribute it to the target process.
    static func syntheticUnattributedMenuWindow(displayName: String) -> String {
        L10n.t(
            "检测到新的菜单类窗口；无法确认是否属于该图标。请查看「\(displayName)」菜单栏。",
            "A new menu-class window was detected, but it cannot be confirmed to belong to this icon; check the \"\(displayName)\" menu bar."
        )
    }

    static func crossDisplay(
        targetName: String,
        targetDisplayID: UInt32,
        separatorName: String,
        separatorDisplayID: UInt32
    ) -> String {
        L10n.t(
            "目标图标出现在另一块屏幕「\(targetName)」的菜单栏（display \(targetDisplayID)），分隔符在「\(separatorName)」（display \(separatorDisplayID)）；无法证明它由当前隐藏组控制，未发送动作。可保持展开后在该菜单栏手动打开。",
            "The target icon appeared in another display's menu bar (\"\(targetName)\", display \(targetDisplayID)); the separator is on \"\(separatorName)\" (display \(separatorDisplayID)). It cannot be proven to belong to this hidden group, so no action was sent. Keep the bar expanded and open it manually in that menu bar."
        )
    }
}
