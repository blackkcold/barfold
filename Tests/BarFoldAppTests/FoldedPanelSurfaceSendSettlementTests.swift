import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The surface hold comes from the AX outcome itself, never from the liveness
/// of the UI transaction that started the send. A transaction cancelled after
/// the AX claim must still record the protection.
@MainActor
final class FoldedPanelSurfaceSendSettlementTests: XCTestCase {
    func testCancelledAfterClaimStillSetsSurfaceHold() {
        let controller = makeController()
        // The handoff exists in `dispatched` but the hold has not been applied
        // yet: exactly the instant between the AX call returning and its
        // outcome being settled.
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .dispatched,
            ownsExpansion: false,
            withHold: false
        ))

        let settlement = controller.settleSendOutcome(
            .sent,
            itemID: "icon-a",
            identity: .currentProcess,
            intent: .press,
            transactionAlive: false
        )

        XCTAssertEqual(settlement, .orphanedUnproven)
        XCTAssertTrue(controller.hasSurfaceHold)
        // The unconfirmed notice is scoped to the icon that was sent and the
        // bar stays expanded.
        XCTAssertEqual(controller.model.unresolvedItemID, "icon-a")
        XCTAssertTrue(controller.model.awaitsUserResolution)
        XCTAssertTrue(controller.model.canDeclareSurfaceClosed)
    }

    func testCancelledSendDoesNotTouchNewGenerationUI() {
        let controller = makeController()
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .dispatched,
            ownsExpansion: false,
            unresolvedItemID: "old-icon",
            withHold: false
        ))
        controller.userOverride()
        XCTAssertFalse(controller.hasActiveHandoff)

        // A new transaction already owns the panel when the old send returns.
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .dispatched,
            ownsExpansion: false,
            unresolvedItemID: "new-icon",
            withHold: false
        ))
        controller.model.setMessage("new owner message", code: "newOwner")

        let settlement = controller.settleSendOutcome(
            .maybeSent(code: "axError25204", message: "not confirmed"),
            itemID: "old-icon",
            identity: .currentProcess,
            intent: .showMenu,
            transactionAlive: false
        )

        XCTAssertEqual(settlement, .orphanedUnproven)
        // Protection first: the hold is recorded even though the old
        // transaction is gone.
        XCTAssertTrue(controller.hasSurfaceHold)
        // The new transaction's UI must not be overwritten by the old action.
        XCTAssertEqual(controller.model.message, "new owner message")
        XCTAssertEqual(controller.model.unresolvedItemID, "new-icon")
    }

    func testNotSentOutcomeNeverSetsHold() {
        let controller = makeController()
        let live = controller.settleSendOutcome(
            .notSent(code: "axError25202", message: "not executed"),
            itemID: "icon-a",
            identity: .currentProcess,
            intent: .press,
            transactionAlive: true
        )
        XCTAssertEqual(live, .failedNotSent)
        XCTAssertFalse(controller.hasSurfaceHold)

        let orphaned = controller.settleSendOutcome(
            .notSent(code: "axError25202", message: "not executed"),
            itemID: "icon-a",
            identity: .currentProcess,
            intent: .press,
            transactionAlive: false
        )
        XCTAssertEqual(orphaned, .orphanedNotSent)
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertNil(controller.model.unresolvedItemID)
    }

    private func makeController() -> FoldedPanelController {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .same }
        return controller
    }
}
