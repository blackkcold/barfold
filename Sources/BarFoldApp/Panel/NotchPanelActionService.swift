import AppKit
import ApplicationServices
import BarFoldProtocol

enum NotchPanelActivationOutcome: Sendable {
    /// The activation request was sent once. This does not prove that the
    /// target app actually showed its menu or popup.
    case activated
    case blocked(String)
    case failed(String)
}

/// Activates one real menu bar status item on explicit user click.
///
/// This never synthesises mouse events, moves the pointer, moves an icon or
/// writes an AX position. It only asks the target element for one of the
/// actions it advertises, performs at most one action, and never retries. The
/// target app decides where its own menu or popup appears: that is always the
/// real status item's position, not the panel.
final class NotchPanelActionService: @unchecked Sendable {
    private let catalog = MenuBarItemCatalog()
    private static let frameTolerance: CGFloat = 2

    func activate(
        item: NotchPanelItem,
        screens: [Rect],
        notch: Rect?
    ) -> NotchPanelActivationOutcome {
        let element: AXUIElement
        switch verifiedTarget(for: item, screens: screens, notch: notch) {
        case .blocked(let reason):
            return .blocked(reason)
        case .resolved(let target):
            element = target
        }

        AXUIElementSetMessagingTimeout(element, 0.2)
        var rawActions: CFArray?
        guard AXUIElementCopyActionNames(element, &rawActions) == .success,
              let actions = rawActions as? [String] else {
            return .failed(L10n.t(
                "无法读取该图标的可用动作",
                "Could not read the icon's available actions"
            ))
        }

        let action: String
        if actions.contains(kAXPressAction as String) {
            // The real click behaviour: opens the menu or a custom popup where
            // the target app decides.
            action = kAXPressAction as String
        } else if actions.contains(kAXShowMenuAction as String) {
            action = kAXShowMenuAction as String
        } else {
            return .failed(L10n.t(
                "该图标不支持打开真实菜单/弹窗，未执行",
                "This icon does not support opening its real menu or popup; not executed"
            ))
        }

        // Re-check immediately before the one action so a revocation between
        // enumeration and execution cannot send an unauthorized action.
        guard AXIsProcessTrusted() else {
            return .blocked(L10n.t(
                "辅助功能权限已撤销，未执行",
                "Accessibility was revoked; not executed"
            ))
        }
        let error = AXUIElementPerformAction(element, action as CFString)
        guard error == .success else {
            return .failed(L10n.t(
                "激活失败（AX 错误 \(error.rawValue)）",
                "Activation failed (AX error \(error.rawValue))"
            ))
        }
        return .activated
    }

    // MARK: - Identity and permission

    private enum VerifiedTarget {
        case resolved(AXUIElement)
        case blocked(String)
    }

    private func verifiedTarget(
        for item: NotchPanelItem,
        screens: [Rect],
        notch: Rect?
    ) -> VerifiedTarget {
        guard AXIsProcessTrusted() else {
            return .blocked(L10n.t(
                "辅助功能权限不可用，未执行",
                "Accessibility is unavailable; not executed"
            ))
        }
        guard item.capability.canOpenMenu else {
            return .blocked(item.capability.reason ?? L10n.t(
                "该图标当前不可操作，未执行",
                "This icon is not operable right now; not executed"
            ))
        }
        guard item.isOnScreen else {
            return .blocked(L10n.t("该项不在屏幕内，未执行", "Item is off-screen; not executed"))
        }
        guard !item.isUnderNotch else {
            return .blocked(L10n.t(
                "该项被刘海遮挡，未执行；请使用原生菜单栏",
                "Item is covered by the notch; not executed. Use the native menu bar."
            ))
        }
        guard !item.isDuplicateID else {
            return .blocked(L10n.t(
                "同一 App 有多个无法区分的图标，未执行",
                "This app has multiple indistinguishable icons; not executed"
            ))
        }
        guard !MenuBarProbe.hasOpenMenu() else {
            return .blocked(L10n.t(
                "已有菜单打开，未执行",
                "A menu is already open; not executed"
            ))
        }

        // Re-read the target immediately before acting. Missing AX identifiers
        // and ordinal ids are not a reason to refuse: the bundle + the scanned
        // global frame identify the item, and zero or several matches fail
        // closed inside the resolver.
        let element: AXUIElement
        let identity: MenuBarTargetIdentity
        switch catalog.resolveTarget(for: item.fingerprint, tolerance: Self.frameTolerance) {
        case .blocked(let reason):
            return .blocked(reason)
        case .resolved(let resolved, let found):
            element = resolved
            identity = found
        }

        guard screens.contains(where: {
            identity.frame.minX >= $0.x && identity.frame.maxX <= $0.x + $0.width
        }) else {
            return .blocked(L10n.t(
                "目标当前不在屏幕内，未执行",
                "Target is off-screen; not executed"
            ))
        }
        if let notch, identity.frame.minX < notch.maxX, identity.frame.maxX > notch.minX {
            return .blocked(L10n.t(
                "目标当前被刘海遮挡，未执行",
                "Target is covered by the notch; not executed"
            ))
        }
        guard AXIsProcessTrusted() else {
            return .blocked(L10n.t(
                "辅助功能权限已撤销，未执行",
                "Accessibility was revoked; not executed"
            ))
        }
        return .resolved(element)
    }
}
