import AppKit
import ApplicationServices
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The control surface (CLI) must expose the production activation result
/// without ever sending AX from a parallel path. These tests drive the
/// controller's real entry points and the pure JSON builders; they never send
/// a real AX action.
@MainActor
final class FoldedPanelControlTests: XCTestCase {
    // MARK: - panel.items

    func testPanelItemsListsActionableAndDisabledWithReasons() {
        let actionable = item(id: "icon-a")
        let disabled = item(id: "icon-b", identityConfirmed: false)

        let json = FoldedPanelControlReport.itemsJSON(
            windowVisible: true,
            state: "ready",
            generation: 4,
            axTrusted: true,
            surfaceHold: "none",
            items: [
                FoldedPanelControlReport.ItemListing(
                    item: actionable,
                    blockReason: nil,
                    advertisedActions: ["AXPress", "AXShowMenu"]
                ),
                FoldedPanelControlReport.ItemListing(
                    item: disabled,
                    blockReason: "identityUnreliable",
                    advertisedActions: nil
                ),
            ]
        )

        XCTAssertEqual(json["counts"]?["total"]?.intValue, 2)
        XCTAssertEqual(json["counts"]?["actionable"]?.intValue, 1)
        XCTAssertEqual(json["counts"]?["disabled"]?.intValue, 1)

        let items = json["items"]?.arrayValue ?? []
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0]["id"]?.stringValue, "icon-a")
        XCTAssertEqual(items[0]["bundleID"]?.stringValue, "com.example.app")
        XCTAssertEqual(items[0]["hostPID"]?.intValue, 1)
        XCTAssertEqual(items[0]["canRequestOpen"]?.boolValue, true)
        XCTAssertEqual(items[0]["canOpenDirectly"]?.boolValue, true)
        XCTAssertEqual(items[0]["opensAfterExpansion"]?.boolValue, false)
        XCTAssertEqual(items[0]["actionable"]?.boolValue, true)
        XCTAssertNil(items[0]["reason"]?.stringValue)
        XCTAssertEqual(
            items[0]["advertisedActions"]?.arrayValue?.compactMap(\.stringValue),
            ["AXPress", "AXShowMenu"]
        )
        XCTAssertEqual(items[0]["advertisesShowMenu"]?.boolValue, true)
        // The report never carries a window title field.
        XCTAssertNil(items[0]["title"])

        XCTAssertEqual(items[1]["id"]?.stringValue, "icon-b")
        XCTAssertEqual(items[1]["actionable"]?.boolValue, false)
        XCTAssertEqual(items[1]["reason"]?.stringValue, "identityUnreliable")
        XCTAssertNil(items[1]["advertisedActions"]?.arrayValue)
        XCTAssertNil(items[1]["advertisesShowMenu"]?.boolValue)
    }

    // MARK: - panel.activate refusals

    func testPanelActivateRejectsWhenSurfaceHoldPending() {
        let controller = testController()
        var events: [String] = []
        controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }
        controller.model.installItemsForTesting([item(id: "icon-a")])
        controller.installSurfaceHoldForTesting(
            SurfaceProcessIdentity(pid: 4242, bundleID: "test.control", launchDate: nil)
        )
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)

        let refused = controller.controlActivate(
            itemID: "icon-a",
            intent: .showMenu,
            requestID: "req-hold"
        )

        guard case .refused(let code, let message)? = refused else {
            return XCTFail("expected a refusal, got \(String(describing: refused))")
        }
        XCTAssertEqual(code, "surfaceHoldBlocksNewAction")
        XCTAssertFalse(message.isEmpty)
        // The same refusal is what the polled status reports.
        XCTAssertEqual(controller.controlActionRecord?.id, "req-hold")
        XCTAssertEqual(controller.controlActionRecord?.outcome, refused)

        // No AX action could have been sent: no handoff began, the dispatch
        // gate is still free, and the refusal event is the production one.
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertNil(controller.model.activeItemID)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
        XCTAssertTrue(events.contains("panel_activation_refused:surfaceHoldBlocksNewAction"))
        XCTAssertTrue(events.contains("panel_control_action:surfaceHoldBlocksNewAction"))

        // The polled status stays read-only and reports the same refusal.
        let status = controller.controlActionStatusJSON(requestID: "req-hold")
        XCTAssertEqual(status["state"]?.stringValue, "done")
        XCTAssertEqual(status["result"]?["refused"]?.boolValue, true)
        XCTAssertEqual(status["result"]?["code"]?.stringValue, "surfaceHoldBlocksNewAction")
    }

    func testPanelActivateUnknownItemIsRefused() {
        let controller = testController()
        var events: [String] = []
        controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }
        controller.model.installItemsForTesting([item(id: "icon-a")])

        let refused = controller.controlActivate(
            itemID: "missing-icon",
            intent: .press,
            requestID: "req-missing"
        )

        guard case .refused(let code, let message)? = refused else {
            return XCTFail("expected a refusal for an unknown item id")
        }
        XCTAssertEqual(code, "itemNotFound")
        XCTAssertFalse(message.isEmpty)
        XCTAssertNil(controller.controlActionRecord)
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
        XCTAssertTrue(events.isEmpty, "an unknown item id must not touch the UI or the event log")
    }

    // MARK: - panel.activate intent

    func testPanelActivateShowMenuUsesShowMenuIntent() {
        // The CLI spelling maps to the one production intent type and back.
        XCTAssertEqual(FoldedPanelControlIntent.press.rawValue, "press")
        XCTAssertEqual(FoldedPanelControlIntent.showMenu.rawValue, "showMenu")
        XCTAssertEqual(FoldedPanelControlIntent(rawValue: "press")?.actionIntent, .press)
        XCTAssertEqual(FoldedPanelControlIntent(rawValue: "showMenu")?.actionIntent, .showMenu)
        XCTAssertNil(FoldedPanelControlIntent(rawValue: "menu")?.actionIntent)

        // For showMenu the selector can only pick AXShowMenu, and the send
        // plan keeps that action.
        let selection = FoldedPanelActionSelector.choose(
            intent: .showMenu,
            advertisedActions: [kAXPressAction as String, kAXShowMenuAction as String]
        )
        XCTAssertEqual(selection, .action(kAXShowMenuAction as String))
        let harness = PanelSendHarness(axAction: kAXShowMenuAction, origin: .controlCLI)
        XCTAssertEqual(FoldedPanelActionService.sendPlan(for: harness.target), .perform(kAXShowMenuAction as String))

        // The send layer receives the showMenu target and exactly AXShowMenu;
        // the injected perform closure proves it without a real AX action.
        var actions: [String] = []
        harness.service.performAX = { _, action in actions.append(action); return .success }
        let result = harness.service.send(harness.target, token: harness.token)
        XCTAssertEqual(actions, [kAXShowMenuAction as String])
        XCTAssertEqual(result.outcome, .sent)
        XCTAssertEqual(result.transport, .axAction)
        XCTAssertTrue(result.barrierClaimed)
        harness.service.settleBarrier(token: harness.token, outcome: result.outcome, claimed: result.barrierClaimed)
        XCTAssertEqual(harness.barrier.foldDecision(), .allowed)

        // A showMenu request whose target only advertises AXPress is refused
        // before claiming the barrier; no action is invoked.
        let invalid = PanelSendHarness(axAction: kAXPressAction, origin: .controlCLI)
        invalid.service.performAX = { _, action in actions.append(action); return .success }
        let refused = invalid.service.send(invalid.target, token: invalid.token, syntheticRightClickEnabled: true).outcome
        XCTAssertEqual(actions, [kAXShowMenuAction as String])
        XCTAssertEqual(invalid.sender.callCount, 0)
        XCTAssertEqual(invalid.barrier.foldDecision(), .allowed)
        guard case .notSent(let code, _) = refused else {
            return XCTFail("expected showMenuUnsupported, got \(refused)")
        }
        XCTAssertEqual(code, "showMenuUnsupported")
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

    private func item(
        id: String,
        identityConfirmed: Bool = true,
        canOpenDirectly: Bool = true,
        opensAfterExpansion: Bool = false
    ) -> FoldedPanelItem {
        panelTestItem(
            id: id,
            identityConfirmed: identityConfirmed,
            canOpenDirectly: canOpenDirectly,
            opensAfterExpansion: opensAfterExpansion
        )
    }
}
