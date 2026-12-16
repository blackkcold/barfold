import AppKit
import ApplicationServices
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The action intent is chosen once. A right-click request may only become
/// AXShowMenu; it must never silently turn into a plain AXPress.
@MainActor
final class FoldedPanelActionIntentTests: XCTestCase {
    func testPressPrefersPressAndPreservesShowMenuFallback() {
        XCTAssertEqual(
            FoldedPanelActionSelector.choose(
                intent: .press,
                advertisedActions: [kAXPressAction as String, kAXShowMenuAction as String]
            ),
            .action(kAXPressAction as String)
        )
        XCTAssertEqual(
            FoldedPanelActionSelector.choose(
                intent: .press,
                advertisedActions: [kAXShowMenuAction as String]
            ),
            .action(kAXShowMenuAction as String)
        )
    }

    func testShowMenuNeverFallsBackToPress() {
        XCTAssertEqual(
            FoldedPanelActionSelector.choose(
                intent: .showMenu,
                advertisedActions: [kAXPressAction as String, kAXShowMenuAction as String]
            ),
            .action(kAXShowMenuAction as String)
        )

        guard case .unsupported(let code, _) = FoldedPanelActionSelector.choose(
            intent: .showMenu,
            advertisedActions: [kAXPressAction as String]
        ) else {
            return XCTFail("AXShowMenu absence must not fall back to AXPress")
        }
        // A source-less request cannot use the synthetic transport; with the
        // optional relay off (the default) it keeps the pre-feature refusal.
        XCTAssertEqual(code, "showMenuUnsupported")

        let harness = PanelSendHarness(axAction: kAXShowMenuAction, origin: .tilePress)
        var actions: [String] = []
        harness.service.performAX = { _, action in actions.append(action); return .success }
        let result = harness.service.send(harness.target, token: harness.token)
        XCTAssertEqual(actions, [kAXShowMenuAction as String])
        XCTAssertEqual(result.outcome, .sent)
        XCTAssertTrue(result.barrierClaimed)
        XCTAssertEqual(harness.barrier.foldDecision(), .blocked)
        harness.service.settleBarrier(token: harness.token, outcome: result.outcome, claimed: result.barrierClaimed)
        XCTAssertEqual(harness.barrier.foldDecision(), .allowed)
    }

    func testUnsupportedShowMenuSendsNothing() {
        var calls = 0
        let harness = PanelSendHarness(axAction: kAXPressAction, origin: .tilePress)
        harness.service.performAX = { _, _ in calls += 1; return .success }
        let outcome = harness.service.send(harness.target, token: harness.token).outcome

        XCTAssertEqual(calls, 0, "a refused showMenu request must not invoke any AX action")
        XCTAssertEqual(harness.barrier.foldDecision(), .allowed, "a refusal must release validation")
        guard case .notSent(let code, _) = outcome else {
            return XCTFail("expected a refusal, got \(outcome)")
        }
        XCTAssertEqual(code, "showMenuUnsupported")
    }

    func testRetryPreservesShowMenuIntent() {
        let model = FoldedPanelModel()
        model.setScopedUnresolved(itemID: "icon-a", intent: .showMenu)

        XCTAssertEqual(model.intentForRetry(itemID: "icon-a"), .showMenu)
        XCTAssertNil(model.intentForRetry(itemID: "icon-b"))
        XCTAssertEqual(model.unresolvedIntent, .showMenu)
    }

    func testClearAndResetClearUnresolvedIntent() {
        let model = FoldedPanelModel()

        model.setScopedUnresolved(itemID: "icon-a", intent: .showMenu)
        model.clearUnresolvedItem()
        XCTAssertNil(model.unresolvedIntent)
        XCTAssertNil(model.unresolvedItemID)

        model.setScopedUnresolved(itemID: "icon-a", intent: .showMenu)
        model.setAwaitingUserResolution(false)
        XCTAssertNil(model.unresolvedIntent)

        model.setScopedUnresolved(itemID: "icon-a", intent: .showMenu)
        model.reset()
        XCTAssertNil(model.unresolvedIntent)

        model.setScopedUnresolved(itemID: "icon-a", intent: .showMenu)
        model.invalidateSnapshot()
        XCTAssertNil(model.unresolvedIntent)

        model.setScopedUnresolved(itemID: "icon-a", intent: .showMenu)
        model.setPermissionDenied()
        XCTAssertNil(model.unresolvedIntent)
    }
}
