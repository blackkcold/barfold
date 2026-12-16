import AppKit
import ApplicationServices
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The synthetic relay is an independent opt-in. With it off there is no
/// CGEvent, no warp and no permission request; with it on but missing event
/// permission the send still refuses before any event is constructed.
@MainActor
final class FoldedPanelSyntheticSettingTests: XCTestCase {
    func testSyntheticRightClickDisabledByDefault() {
        let suiteName = "barfold.tests.synthetic.default.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("could not create test defaults")
        }
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = SettingsStore(defaults: defaults)
        XCTAssertFalse(settings.panelSyntheticRightClickEnabled)

        // The selector keeps the pre-feature refusal when the relay is off.
        guard case .unsupported(let code, _) = FoldedPanelActionSelector.choose(
            intent: .showMenu,
            origin: .tilePhysicalRightClick,
            advertisedActions: [kAXPressAction as String]
        ) else {
            return XCTFail("the disabled relay must not select the synthetic transport")
        }
        XCTAssertEqual(code, "showMenuUnsupported")

        let harness = PanelSendHarness()
        let execution = harness.service.send(
            harness.target,
            token: harness.token,
            syntheticRightClickEnabled: settings.panelSyntheticRightClickEnabled
        )
        guard case .notSent(let sendCode, _) = execution.outcome else {
            return XCTFail("the disabled relay must refuse, got \(execution.outcome)")
        }
        XCTAssertEqual(sendCode, "showMenuUnsupported")
        XCTAssertEqual(harness.sender.callCount, 0)
        XCTAssertFalse(execution.barrierClaimed)
        XCTAssertEqual(harness.barrier.foldDecision(), .allowed)
    }

    func testSyntheticRightClickSettingOffSendsNoEvents() {
        let harness = PanelSendHarness()
        let execution = harness.service.send(
            harness.target,
            token: harness.token,
            syntheticRightClickEnabled: false
        )
        guard case .notSent(let code, _) = execution.outcome else {
            return XCTFail("setting off must refuse, got \(execution.outcome)")
        }
        XCTAssertEqual(code, "showMenuUnsupported")
        XCTAssertEqual(harness.sender.callCount, 0)
        XCTAssertEqual(harness.sender.preflights, 0)
        XCTAssertEqual(harness.sender.inputReads, 0)
        XCTAssertFalse(execution.barrierClaimed)
    }

    func testSyntheticRightClickEnabledRefusesUnprovenWindowRouteBeforePermission() {
        let harness = PanelSendHarness()
        let execution = harness.service.send(
            harness.target,
            token: harness.token,
            syntheticRightClickEnabled: true
        )
        guard case .notSent(let code, _) = execution.outcome else {
            return XCTFail("an unproven window route must refuse, got \(execution.outcome)")
        }
        XCTAssertEqual(code, "windowRouteUnverified")
        XCTAssertEqual(
            harness.sender.preflights,
            0,
            "an unproven window route must not lead the user to event permission"
        )
        XCTAssertEqual(harness.sender.callCount, 0)
        XCTAssertEqual(harness.sender.inputReads, 0)
        XCTAssertFalse(execution.barrierClaimed)
        XCTAssertEqual(harness.barrier.foldDecision(), .allowed)
        // The exact event-permission refusal stays covered by the pure gate
        // and the independent sender-protocol tests.
    }

    func testSettingsRoundTripSyntheticRightClick() throws {
        let suiteName = "barfold.tests.synthetic.roundtrip.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("could not create test defaults")
        }
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        XCTAssertFalse(store.panelSyntheticRightClickEnabled)
        XCTAssertEqual(
            store.snapshot.objectValue?["panelSyntheticRightClickEnabled"]?.boolValue,
            false
        )

        store.panelSyntheticRightClickEnabled = true
        XCTAssertTrue(store.panelSyntheticRightClickEnabled)
        XCTAssertEqual(
            store.snapshot.objectValue?["panelSyntheticRightClickEnabled"]?.boolValue,
            true
        )

        // The same UserDefaults suite reads the persisted value back.
        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertTrue(reloaded.panelSyntheticRightClickEnabled)

        // `settings set` uses this exact apply(path) and must report the key.
        let changed = try reloaded.apply(
            patch: .object(["panelSyntheticRightClickEnabled": .bool(false)])
        )
        XCTAssertEqual(changed, ["panelSyntheticRightClickEnabled"])
        XCTAssertFalse(reloaded.panelSyntheticRightClickEnabled)
        XCTAssertEqual(
            reloaded.snapshot.objectValue?["panelSyntheticRightClickEnabled"]?.boolValue,
            false
        )
        XCTAssertFalse(SettingsStore(defaults: defaults).panelSyntheticRightClickEnabled)
    }

    func testPermissionRequestRequiresExplicitButton() {
        let controller = FoldedPanelController()
        // The explicit entry only exists while the optional relay is enabled;
        // that is the production precondition for this button.
        controller.isSyntheticRightClickEnabled = { true }
        controller.setSyntheticRightClickEnabled(true)
        var requests = 0
        controller.requestEventAccess = {
            requests += 1
            return true
        }
        // The one request entry is the explicit button's action.
        controller.requestEventSynthesisPermission()
        XCTAssertEqual(requests, 1)
    }

    func testPermissionGrantDoesNotReplayOriginalGesture() {
        let controller = FoldedPanelController()
        controller.isSyntheticRightClickEnabled = { true }
        controller.setSyntheticRightClickEnabled(true)
        controller.model.setScopedUnresolved(itemID: "icon-a", intent: .showMenu)
        var requests = 0
        controller.requestEventAccess = {
            requests += 1
            return true
        }
        controller.requestEventSynthesisPermission()

        XCTAssertEqual(requests, 1)
        // Granting permission must not start a handoff, a send or a retry.
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertFalse(controller.model.isWorking)
        XCTAssertEqual(controller.model.unresolvedItemID, "icon-a")
    }

    func testPermissionButtonHiddenWhenSettingTurnedOffMidflight() {
        let controller = FoldedPanelController()
        var enabled = true
        controller.isSyntheticRightClickEnabled = { enabled }
        controller.setSyntheticRightClickEnabled(true)

        // The resolution started while the relay was on and its permission
        // entry is shown.
        controller.showEventSynthesisPermissionEntryForTesting()
        XCTAssertTrue(controller.model.canRequestEventSynthesisPermission)

        // The user turns the relay off before the old resolution returns.
        enabled = false
        controller.setSyntheticRightClickEnabled(false)

        // The late `eventAccessDenied` result must re-read the live setting:
        // it must not bring the permission button back.
        controller.showEventSynthesisPermissionEntryForTesting()
        XCTAssertFalse(controller.model.canRequestEventSynthesisPermission)
    }

    func testPermissionRequestRefusedWhenSettingOff() {
        let controller = FoldedPanelController()
        controller.isSyntheticRightClickEnabled = { false }
        controller.setSyntheticRightClickEnabled(false)
        var requests = 0
        controller.requestEventAccess = {
            requests += 1
            return true
        }

        controller.requestEventSynthesisPermission()
        XCTAssertEqual(requests, 0)

        // The panel's own disabled state is the second half of the same check.
        controller.setDisplayEnabled(false)
        controller.isSyntheticRightClickEnabled = { true }
        controller.requestEventSynthesisPermission()
        XCTAssertEqual(requests, 0)
    }

    func testDiagnosticsSkipsEventPreflightWhenSettingOff() {
        let controller = FoldedPanelController()
        var preflights = 0
        controller.isEventAccessTrusted = {
            preflights += 1
            return true
        }

        let value = controller.eventSynthesisDiagnostic(enabled: false)
        XCTAssertEqual(value, .string("notChecked"))
        XCTAssertEqual(
            preflights,
            0,
            "diagnostics must not call CGPreflightPostEventAccess while the relay is off"
        )
    }

    func testDiagnosticsReportsPreflightWhenSettingOn() {
        let controller = FoldedPanelController()
        var preflights = 0
        controller.isEventAccessTrusted = {
            preflights += 1
            return true
        }

        let value = controller.eventSynthesisDiagnostic(enabled: true)
        XCTAssertEqual(value, .bool(true))
        XCTAssertEqual(preflights, 1)
    }

    func testSyntheticRetryRequiresNewPhysicalGesture() {
        XCTAssertFalse(FoldedPanelActionOrigin.retry.allowsSyntheticRightClick)
        guard case .unsupported(let code, _) = FoldedPanelActionSelector.choose(
            intent: .showMenu,
            origin: .retry,
            advertisedActions: [kAXPressAction as String],
            syntheticRightClickEnabled: true
        ) else {
            return XCTFail("retry must not select the synthetic transport")
        }
        XCTAssertEqual(code, "syntheticRequiresPhysicalRightClick")
    }
}
