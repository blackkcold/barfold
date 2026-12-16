import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The arrow menu is the surface-hold exit that survives the shelf window.
/// It must appear only while the hold is pending and share the footer's
/// declare-closed semantics: clear the hold, never fold, never resend.
@MainActor
final class MenuControllerSurfaceHoldTests: XCTestCase {
    private static let suiteName = "BarFoldTests.MenuControllerSurfaceHold"

    func testMenuShowsDeclareClosedOnlyWhileHoldPending() throws {
        let controller = makeController()
        var pending = true
        controller.canDeclareSurfaceClosed = { pending }
        let selector = NSSelectorFromString("declareSurfaceClosedAction")

        let withHold = controller.buildMenu()
        let item = try XCTUnwrap(withHold.items.first { $0.action == selector })
        XCTAssertEqual(
            item.title,
            L10n.t("确认原生界面已关闭", "Confirm the native surface is closed")
        )

        pending = false
        let withoutHold = controller.buildMenu()
        XCTAssertNil(withoutHold.items.first { $0.action == selector })
    }

    func testMenuDeclareClosedClearsHoldWithoutFolding() throws {
        _ = NSApplication.shared
        let controller = makeController()
        let panel = FoldedPanelController()
        panel.processStatus = { _ in .same }
        var folds: [Bool] = []
        panel.setTemporaryCollapsed = { folds.append($0); return true }
        XCTAssertNotNil(panel.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: true
        ))
        XCTAssertTrue(panel.hasSurfaceHold)

        controller.canDeclareSurfaceClosed = { panel.hasSurfaceHold }
        controller.onDeclareSurfaceClosed = { panel.declareNativeSurfaceClosed() }

        let menu = controller.buildMenu()
        let index = try XCTUnwrap(menu.items.firstIndex {
            $0.action == NSSelectorFromString("declareSurfaceClosedAction")
        })
        menu.performActionForItem(at: index)

        XCTAssertFalse(panel.hasSurfaceHold)
        XCTAssertFalse(panel.hasActiveHandoff)
        XCTAssertTrue(folds.isEmpty)
        XCTAssertEqual(panel.model.messageCode, "surfaceHoldCleared")
        XCTAssertFalse(panel.model.canDeclareSurfaceClosed)
    }

    private func makeController() -> MenuController {
        let defaults = UserDefaults(suiteName: Self.suiteName)!
        defaults.removePersistentDomain(forName: Self.suiteName)
        return MenuController(settings: SettingsStore(defaults: defaults))
    }
}
