import AppKit
import ApplicationServices
import XCTest
@testable import BarFold

/// When neither AX nor a verified position is available and the
/// request had temporarily expanded the bar, the refusal must keep it expanded
/// and the copy must say so: it is an instruction, not a claim that a menu
/// opened.
@MainActor
final class FoldedPanelRefusalExpansionTests: XCTestCase {
    func testShowMenuUnsupportedKeepsExpandedWhenOwned() {
        let owned = FoldedPanelRefusalExpansion.plan(
            code: "showMenuUnsupported",
            ownsExpansion: true
        )
        XCTAssertTrue(owned.keepsExpanded, "the temporarily expanded bar must not fold back")
        XCTAssertTrue(owned.offersKeepExpanded)

        // The bar was already expanded before the request: nothing folds, and
        // no footer entry is needed because the icons were never hidden by us.
        let notOwned = FoldedPanelRefusalExpansion.plan(
            code: "showMenuUnsupported",
            ownsExpansion: false
        )
        XCTAssertFalse(notOwned.keepsExpanded)
        XCTAssertFalse(notOwned.offersKeepExpanded)

        // An unproven window route has the same only-next-step: the real menu
        // bar. Keep the bar expanded so that step stays available.
        let route = FoldedPanelRefusalExpansion.plan(
            code: "windowRouteUnverified",
            ownsExpansion: true
        )
        XCTAssertTrue(route.keepsExpanded)
        XCTAssertTrue(route.offersKeepExpanded)

        // A cross-display refusal keeps its manual entry but does not own this
        // display's expansion story; it may fold its own bar again.
        let cross = FoldedPanelRefusalExpansion.plan(
            code: "targetOnAnotherDisplay",
            ownsExpansion: true
        )
        XCTAssertFalse(cross.keepsExpanded)
        XCTAssertTrue(cross.offersKeepExpanded)

        // Any other refusal keeps today's fold-back behaviour.
        let other = FoldedPanelRefusalExpansion.plan(code: "menuOpen", ownsExpansion: true)
        XCTAssertFalse(other.keepsExpanded)
        XCTAssertFalse(other.offersKeepExpanded)
    }

    func testShowMenuUnsupportedCopyMatchesActualState() {
        // With the optional synthetic relay off (the default), a source-less
        // showMenu request keeps the pre-feature refusal and copy.
        let selection = FoldedPanelActionSelector.choose(
            intent: .showMenu,
            advertisedActions: []
        )
        guard case .unsupported(let code, let message) = selection else {
            return XCTFail("a missing AXShowMenu must be an unsupported selection")
        }
        XCTAssertEqual(code, "showMenuUnsupported")
        assertDirectiveCopy(message)

        // Only when the optional relay is enabled does a source-less request
        // explain that a new physical right-click is required.
        guard case .unsupported(let enabledCode, let enabledMessage) = FoldedPanelActionSelector.choose(
            intent: .showMenu,
            origin: .tilePress,
            advertisedActions: [],
            syntheticRightClickEnabled: true
        ) else {
            return XCTFail("an enabled source-less request must still be refused")
        }
        XCTAssertEqual(enabledCode, "syntheticRequiresPhysicalRightClick")
        assertPhysicalRightClickCopy(enabledMessage)
        XCTAssertFalse(enabledMessage.contains("菜单已打开"))
        XCTAssertFalse(enabledMessage.contains("menu is open"))

        // A malformed AX target (an AX plan whose action is not AXShowMenu) is
        // refused by the second guard with the directive copy.
        let target = FoldedPanelTarget(
            pid: 1,
            launchDate: nil,
            bundleID: "test.icon",
            intent: .showMenu,
            action: kAXPressAction as String,
            frame: .zero,
            hiddenBoundary: .zero,
            bands: [],
            targetBandDisplayID: 1,
            separatorBandDisplayID: 1,
            element: AXUIElementCreateSystemWide()
        )
        switch FoldedPanelActionService.sendPlan(for: target) {
        case .refuse(let planCode, let planMessage):
            XCTAssertEqual(planCode, "showMenuUnsupported")
            assertDirectiveCopy(planMessage)
        case .perform(let action):
            XCTFail("a show-menu request must never perform \(action)")
        case .syntheticRightClick:
            XCTFail("a source-less show-menu request must never select the synthetic transport")
        }
    }

    /// The source-less refusal must tell the user the one legal next step and
    /// must not claim that anything was sent or opened.
    private func assertPhysicalRightClickCopy(
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if L10n.isChinese {
            XCTAssertTrue(
                message.contains("物理右键"),
                "missing the physical right-click instruction: \(message)",
                file: file,
                line: line
            )
            XCTAssertTrue(
                message.contains("不会合成点击"),
                "the copy must say no click is synthesized: \(message)",
                file: file,
                line: line
            )
        } else {
            XCTAssertTrue(
                message.lowercased().contains("physical right-click"),
                "missing the physical right-click instruction: \(message)",
                file: file,
                line: line
            )
            XCTAssertTrue(
                message.lowercased().contains("never synthesize"),
                "the copy must say no click is synthesized: \(message)",
                file: file,
                line: line
            )
        }
    }

    /// The message must tell the user what to do next *and* be true: the bar is
    /// expanded, nothing was sent, and no menu was proven open.
    private func assertDirectiveCopy(
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if L10n.isChinese {
            XCTAssertTrue(
                message.contains("未提供可访问的右键菜单"),
                "missing the refusal: \(message)",
                file: file,
                line: line
            )
            XCTAssertTrue(
                message.contains("菜单栏已保持展开"),
                "the copy must say the bar stays expanded: \(message)",
                file: file,
                line: line
            )
            XCTAssertTrue(
                message.contains("在真实菜单栏手动打开"),
                "the copy must tell the user what to do: \(message)",
                file: file,
                line: line
            )
        } else {
            XCTAssertTrue(
                message.contains("does not provide an accessible context menu"),
                "missing the refusal: \(message)",
                file: file,
                line: line
            )
            XCTAssertTrue(
                message.contains("menu bar stays expanded"),
                "the copy must say the bar stays expanded: \(message)",
                file: file,
                line: line
            )
            XCTAssertTrue(
                message.contains("open it manually in the real menu bar"),
                "the copy must tell the user what to do: \(message)",
                file: file,
                line: line
            )
        }
        // Honest-copy rule: nothing was sent and no menu was observed, so no
        // success claim may appear.
        XCTAssertFalse(message.contains("菜单已打开"), file: file, line: line)
        XCTAssertFalse(message.contains("已发送"), file: file, line: line)
        XCTAssertFalse(message.contains("menu is open"), file: file, line: line)
        XCTAssertFalse(message.contains("was sent"), file: file, line: line)
    }
}
