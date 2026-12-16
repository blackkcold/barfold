import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// While one native surface is unproven, a second icon action is refused
/// before AX. This is the deliberate trade-off: one hold cannot protect two
/// surfaces, so opening a second one waits until the first is declared closed
/// (or the bar is folded).
@MainActor
final class FoldedPanelSurfaceHoldRefusalTests: XCTestCase {
    private let fakeIdentity = SurfaceProcessIdentity(
        pid: 4242,
        bundleID: "test.refusal",
        launchDate: nil
    )

    func testNewActionRefusedWhileSurfaceHoldPending() {
        let controller = testController()
        controller.installSurfaceHoldForTesting(fakeIdentity)
        var events: [String] = []
        controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }

        controller.activateForTesting(item(), intent: .press)

        XCTAssertEqual(controller.model.messageCode, "surfaceHoldBlocksNewAction")
        XCTAssertEqual(events, ["panel_activation_refused:surfaceHoldBlocksNewAction"])
        XCTAssertTrue(controller.model.canRestoreFold)
        XCTAssertTrue(controller.model.canDeclareSurfaceClosed)
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertNil(controller.model.activeItemID)
    }

    func testRefusedActionSendsNoAX() {
        let controller = testController()
        controller.installSurfaceHoldForTesting(fakeIdentity)
        var events: [String] = []
        controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)

        controller.activateForTesting(item(), intent: .showMenu)

        // The refusal path itself was taken: no handoff began and no barrier
        // token was claimed, so no action could have been sent.
        XCTAssertEqual(events, ["panel_activation_refused:surfaceHoldBlocksNewAction"])
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertNil(controller.model.activeItemID)
        XCTAssertFalse(controller.model.isWorking)
    }

    func testDeclaringClosedAllowsNextAction() {
        let controller = testController()
        controller.installSurfaceHoldForTesting(fakeIdentity)
        var events: [String] = []
        controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }
        controller.activateForTesting(item(), intent: .press)
        XCTAssertEqual(controller.model.messageCode, "surfaceHoldBlocksNewAction")

        controller.declareNativeSurfaceClosed()
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertFalse(controller.model.canDeclareSurfaceClosed)

        controller.activateForTesting(item(), intent: .press)

        // The hold gate no longer refuses: normal snapshot validation is the
        // next answer (the test panel has no installed snapshot).
        XCTAssertNotEqual(controller.model.messageCode, "surfaceHoldBlocksNewAction")
        XCTAssertTrue(events.contains("panel_activation_refused:stale"))
    }

    // MARK: - Helpers

    private func testController() -> FoldedPanelController {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .same }
        controller.isAXTrusted = { true }
        controller.model.isAXTrusted = { true }
        controller.model.processStatus = { _, _, _ in .same }
        controller.context = { [self] in context(collapsed: false) }
        return controller
    }

    private func context(collapsed: Bool) -> FoldedPanelRequest {
        let screen = Rect(x: 0, y: 0, width: 1440, height: 900)
        return FoldedPanelRequest(
            screens: [screen],
            bands: [],
            screen: screen,
            screenName: "test",
            selectedDisplayID: 1,
            notch: .zero,
            arrow: CGRect(x: 1200, y: 870, width: 24, height: 24),
            separator: nil,
            collapsed: collapsed
        )
    }

    private func item(id: String = "icon-a") -> FoldedPanelItem {
        panelTestItem(id: id)
    }
}
