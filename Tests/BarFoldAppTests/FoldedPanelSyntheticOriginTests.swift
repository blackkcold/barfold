import AppKit
import ApplicationServices
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The synthetic right-click transport is chosen once, before any send, and
/// only for a complete physical right-click on one enabled tile. An advertised
/// `AXShowMenu` always wins; an AX failure never falls back.
@MainActor
final class FoldedPanelSyntheticOriginTests: XCTestCase {
    func testPhysicalTileRightClickPreservesTrustedOrigin() {
        var router = FoldedPanelInputRouter()
        XCTAssertEqual(
            router.handle(event(.rightDown), hit: enabledHit()),
            .consume
        )
        XCTAssertEqual(
            router.handle(event(.rightUp), hit: enabledHit()),
            .showMenu(itemID: "icon-a", origin: .tilePhysicalRightClick)
        )

        XCTAssertEqual(
            FoldedPanelActionSelector.choose(
                intent: .showMenu,
                origin: .tilePhysicalRightClick,
                advertisedActions: [kAXPressAction as String],
                syntheticRightClickEnabled: true
            ),
            .syntheticRightClick
        )
    }

    func testControlKeyboardVoiceOverAndCLIExcludeSyntheticTransport() {
        // The router recognizes a Control-click as showMenu, but its origin is
        // not the physical right-button path.
        var router = FoldedPanelInputRouter()
        XCTAssertEqual(router.handle(event(.leftDown, control: true), hit: enabledHit()), .consume)
        XCTAssertEqual(
            router.handle(event(.leftUp, control: false), hit: enabledHit()),
            .showMenu(itemID: "icon-a", origin: .tileControlClick)
        )

        for origin in [
            FoldedPanelActionOrigin.tileControlClick,
            .keyboard,
            .voiceOver,
            .controlCLI,
            .retry,
            .tilePress,
        ] {
            guard case .unsupported(let code, let message) = FoldedPanelActionSelector.choose(
                intent: .showMenu,
                origin: origin,
                advertisedActions: [kAXPressAction as String],
                syntheticRightClickEnabled: true
            ) else {
                return XCTFail("\(origin) must not select the synthetic transport")
            }
            XCTAssertEqual(code, "syntheticRequiresPhysicalRightClick")
            XCTAssertTrue(message.contains(L10n.t("真实菜单栏", "real menu bar")))
            XCTAssertFalse(message.contains(L10n.t("才能打开它的菜单", "can open its menu")))
        }
        XCTAssertFalse(FoldedPanelActionOrigin.controlCLI.allowsSyntheticRightClick)
        XCTAssertTrue(FoldedPanelActionOrigin.tilePhysicalRightClick.allowsSyntheticRightClick)
    }

    func testAdvertisedAXShowMenuWinsWithoutSyntheticSend() {
        let harness = PanelSendHarness(axAction: kAXShowMenuAction)
        XCTAssertEqual(
            FoldedPanelActionSelector.choose(
                intent: .showMenu,
                origin: .tilePhysicalRightClick,
                advertisedActions: [kAXShowMenuAction as String]
            ),
            .action(kAXShowMenuAction as String)
        )
        XCTAssertEqual(FoldedPanelActionService.sendPlan(for: harness.target), .perform(kAXShowMenuAction as String))
        XCTAssertEqual(harness.target.transport, .axAction)
        var actions: [String] = []
        harness.service.performAX = { _, action in actions.append(action); return .success }
        let result = harness.service.send(harness.target, token: harness.token, syntheticRightClickEnabled: true)
        XCTAssertEqual(result.outcome, .sent)
        XCTAssertEqual(actions, [kAXShowMenuAction as String])
        XCTAssertTrue(result.barrierClaimed)
        XCTAssertEqual(harness.sender.callCount, 0)
        harness.service.settleBarrier(token: harness.token, outcome: result.outcome, claimed: result.barrierClaimed)
        XCTAssertEqual(harness.barrier.foldDecision(), .allowed)
    }

    func testAXFailureNeverFallsBackToSynthetic() {
        let harness = PanelSendHarness(axAction: kAXShowMenuAction)
        var actions: [String] = []
        harness.service.performAX = { _, action in actions.append(action); return .actionUnsupported }
        let result = harness.service.send(harness.target, token: harness.token, syntheticRightClickEnabled: true)
        XCTAssertEqual(actions, [kAXShowMenuAction as String])
        XCTAssertTrue(result.barrierClaimed)
        XCTAssertEqual(harness.sender.callCount, 0)
        XCTAssertEqual(harness.sender.preflights, 0)
        harness.service.settleBarrier(token: harness.token, outcome: result.outcome, claimed: result.barrierClaimed)
        XCTAssertEqual(harness.barrier.foldDecision(), .allowed)
        guard case .notSent(let code, _) = result.outcome else {
            return XCTFail("AX failure must stay notSent, got \(result.outcome)")
        }
        XCTAssertEqual(code, "axError-25206")
        // The plan stays the AX plan: there is no second transport to try.
        XCTAssertEqual(FoldedPanelActionService.sendPlan(for: harness.target), .perform(kAXShowMenuAction as String))
    }

    private func event(
        _ kind: FoldedPanelInputEventKind,
        control: Bool = false
    ) -> FoldedPanelInputEvent {
        FoldedPanelInputEvent(kind: kind, windowNumber: 1, controlPressed: control, physicalRightNumber: 11)
    }

    private func enabledHit() -> FoldedPanelInputHit {
        FoldedPanelInputHit(
            windowNumber: 1,
            panelVisible: true,
            busy: false,
            itemID: "icon-a",
            itemEnabled: true
        )
    }
}
