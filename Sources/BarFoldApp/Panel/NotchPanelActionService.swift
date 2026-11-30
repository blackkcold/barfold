import AppKit
import ApplicationServices
import BarFoldProtocol
import Darwin

enum NotchPanelActionOutcome: Sendable {
    case completed
    case sentUnconfirmed
    case blocked(String)
    case failed(String)
}

/// Executes one user-requested action on one already-identified menu bar item.
///
/// This never synthesises mouse events. It only asks the Accessibility API for
/// the actions the element itself advertises, performs at most one action, and
/// never retries. Items that are off-screen or under the notch are refused so a
/// menu cannot be opened somewhere the user cannot see.
final class NotchPanelActionService: @unchecked Sendable {
    private let catalog = MenuBarItemCatalog()

    func perform(
        _ item: NotchPanelItem,
        screens: [Rect],
        notch: Rect?
    ) -> NotchPanelActionOutcome {
        guard AXIsProcessTrusted() else {
            return .blocked("辅助功能权限不可用，未执行")
        }
        guard item.isOnScreen else {
            return .blocked("该项不在屏幕内，未执行")
        }
        guard !item.isUnderNotch else {
            return .blocked("该项被刘海遮挡，未执行；请使用原生菜单栏")
        }
        guard !MenuBarProbe.hasOpenMenu() else {
            return .blocked("已有菜单打开，未执行")
        }
        guard !MenuBarItemIdentity.isOrdinalID(item.id) else {
            return .blocked("该图标缺少稳定标识，无法安全打开，未执行")
        }
        guard let element = catalog.element(for: item.id) else {
            return .blocked("无法唯一确认目标，未执行")
        }
        guard let currentFrame = frame(of: element) else {
            return .blocked("无法读取目标位置，未执行")
        }
        guard screens.contains(where: {
            currentFrame.minX >= $0.x && currentFrame.maxX <= $0.x + $0.width
        }) else {
            return .blocked("目标当前不在屏幕内，未执行")
        }
        if let notch, currentFrame.minX < notch.maxX, currentFrame.maxX > notch.minX {
            return .blocked("目标当前被刘海遮挡，未执行")
        }

        var rawActions: CFArray?
        guard AXUIElementCopyActionNames(element, &rawActions) == .success,
              let actions = rawActions as? [String] else {
            return .failed("无法读取该图标的可用动作")
        }

        let action: String
        if actions.contains("AXPress") {
            action = "AXPress"
        } else if actions.contains("AXShowMenu") {
            action = "AXShowMenu"
        } else {
            return .blocked("该图标不支持安全打开，未执行")
        }

        let error = AXUIElementPerformAction(element, action as CFString)
        guard error == .success else {
            return .failed("打开失败（AX 错误 \(error.rawValue)）")
        }

        if waitForMenu() {
            return .completed
        }
        return .sentUnconfirmed
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        var rawPosition: CFTypeRef?
        var rawSize: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &rawPosition) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &rawSize) == .success,
              let position = rawPosition, let size = rawSize,
              CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else {
            return nil
        }
        return CGRect(origin: point, size: dimensions)
    }

    private func waitForMenu() -> Bool {
        for _ in 0..<20 {
            if MenuBarProbe.hasOpenMenu() { return true }
            usleep(50_000)
        }
        return false
    }
}
