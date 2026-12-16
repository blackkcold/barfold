import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The dispatch gate must stay claimed until the main actor recorded the
/// surface hold. A `complete` inside the sender created a window where a fold
/// could slip in between the AX return and the hold.
@MainActor
final class FoldedPanelBarrierHoldTests: XCTestCase {
    func testFoldBlockedUntilSentHoldInstalled() {
        let barrier = AXDispatchBarrier()
        let lifecycle = AXDispatchLifecycle(barrier: barrier)
        let token = UUID()
        XCTAssertTrue(lifecycle.begin(token))
        XCTAssertEqual(
            lifecycle.dispatchDeferred(token: token) { .sentOrUnknown },
            .completed(.sentOrUnknown)
        )
        // The sender returned, but the hold is not installed yet: folding is
        // still blocked.
        XCTAssertEqual(barrier.foldDecision(), .blocked)
        // The main actor installs the hold, then releases the gate.
        lifecycle.settleClaimed(token, .sentOrUnknown)
        XCTAssertEqual(barrier.foldDecision(), .allowed)

        // The production controller order: settle creates the hold first,
        // then releases the claimed token.
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .same }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .dispatched,
            ownsExpansion: false,
            withHold: false
        ))
        let controllerToken = UUID()
        XCTAssertTrue(AXDispatchLifecycle.shared.begin(controllerToken))
        XCTAssertTrue(AXDispatchLifecycle.shared.barrier.claim(controllerToken))
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .blocked)

        let execution = FoldedPanelSendExecution(
            outcome: .sent,
            transport: .axAction,
            barrierClaimed: true
        )
        let settlement = controller.settleClaimedSendForTesting(
            execution,
            token: controllerToken,
            transactionAlive: true
        )
        XCTAssertEqual(settlement, .observing)
        XCTAssertTrue(controller.hasSurfaceHold)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testCancelledClaimedSendStillInstallsHold() {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .same }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .dispatched,
            ownsExpansion: false,
            withHold: false
        ))
        let token = UUID()
        XCTAssertTrue(AXDispatchLifecycle.shared.begin(token))
        XCTAssertTrue(AXDispatchLifecycle.shared.barrier.claim(token))
        // Cancellation cannot release a claimed token.
        XCTAssertEqual(AXDispatchBarrier.shared.cancel(token), .inFlight)

        let execution = FoldedPanelSendExecution(
            outcome: .sent,
            transport: .axAction,
            barrierClaimed: true
        )
        let settlement = controller.settleClaimedSendForTesting(
            execution,
            token: token,
            transactionAlive: false
        )
        XCTAssertEqual(settlement, .orphanedUnproven)
        // The transaction is gone, but the hold (and the gate settlement) must
        // still happen from the send outcome.
        XCTAssertTrue(controller.hasSurfaceHold)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testNotSentCompletesWithoutSurfaceHold() {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .same }
        let token = UUID()
        XCTAssertTrue(AXDispatchLifecycle.shared.begin(token))
        XCTAssertTrue(AXDispatchLifecycle.shared.barrier.claim(token))

        let execution = FoldedPanelSendExecution(
            outcome: .notSent(code: "axError-25202", message: "not executed"),
            transport: .axAction,
            barrierClaimed: true
        )
        let settlement = controller.settleClaimedSendForTesting(
            execution,
            token: token,
            transactionAlive: true
        )
        XCTAssertEqual(settlement, .failedNotSent)
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)

        // A pre-claim refusal releases the validating token as notSent.
        let local = AXDispatchBarrier()
        let lifecycle = AXDispatchLifecycle(barrier: local)
        let rejected = UUID()
        XCTAssertTrue(lifecycle.begin(rejected))
        lifecycle.rejectClaim(rejected)
        XCTAssertEqual(local.foldDecision(), .allowed)
    }

    func testLateOldTokenCannotReleaseNewClaim() {
        let barrier = AXDispatchBarrier()
        let lifecycle = AXDispatchLifecycle(barrier: barrier)
        let oldToken = UUID()
        let newToken = UUID()

        XCTAssertTrue(lifecycle.begin(oldToken))
        XCTAssertEqual(
            lifecycle.dispatchDeferred(token: oldToken) { .sentOrUnknown },
            .completed(.sentOrUnknown)
        )
        lifecycle.settleClaimed(oldToken, .sentOrUnknown)

        XCTAssertTrue(lifecycle.begin(newToken))
        XCTAssertEqual(
            lifecycle.dispatchDeferred(token: newToken) { .sentOrUnknown },
            .completed(.sentOrUnknown)
        )
        XCTAssertTrue(barrier.isClaimed(newToken))

        // A late settlement for the old token must not release the new claim.
        lifecycle.settleClaimed(oldToken, .notSent)
        XCTAssertEqual(barrier.foldDecision(), .blocked)

        lifecycle.settleClaimed(newToken, .notSent)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }
}
