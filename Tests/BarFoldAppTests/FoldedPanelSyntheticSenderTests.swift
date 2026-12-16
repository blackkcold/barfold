import AppKit
import ApplicationServices
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The synthetic sender is one shot: pre-create both events, warp, re-validate,
/// claim, post one down and one paired up, then restore the pointer only when
/// that is provably safe. No retry and no transport switch.
@MainActor
final class FoldedPanelSyntheticSenderTests: XCTestCase {
    func testMissingPostPermissionCreatesNoEvents() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        let pointer = FakePointer()
        sender.preflight = { false }
        sender.inputState = { XCTFail("permission was denied"); return .unknown }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}

        let result = sender.send(plan)
        guard case .notSent(let code, _) = result else {
            return XCTFail("missing permission must refuse, got \(result)")
        }
        XCTAssertEqual(code, "eventAccessDenied")
        XCTAssertEqual(maker.makeCount, 0)
        XCTAssertTrue(maker.posts.isEmpty)
        XCTAssertNil(pointer.warpedTo)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    func testEventCreationFailurePostsNeitherEvent() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        maker.failDown = true
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = FakePointer()
        sender.stabilize = {}

        let result = sender.send(plan)
        guard case .notSent(let code, _) = result else {
            return XCTFail("event creation failure must refuse, got \(result)")
        }
        XCTAssertEqual(code, "eventCreationFailed")
        XCTAssertEqual(maker.makeCount, 1)
        XCTAssertTrue(maker.posts.isEmpty)
    }

    func testFailedReleaseCreationNeverPostsDownOrMovesThePointer() {
        let barrier = AXDispatchBarrier()
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        let pointer = FakePointer()
        maker.failUp = true
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}
        let result = sender.send(makePlan(barrier: barrier, token: UUID()))
        guard case .notSent(let code, _) = result else { return XCTFail("missing release") }
        XCTAssertEqual(code, "eventCreationFailed")
        XCTAssertEqual(maker.makeCount, 2)
        XCTAssertTrue(maker.posts.isEmpty)
        XCTAssertNil(pointer.warpedTo)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    func testOneClaimPostsExactlyOneDownAndOneUp() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = FakePointer()
        sender.stabilize = {}

        let result = sender.send(plan)
        XCTAssertEqual(result, .claimedSent)
        XCTAssertEqual(maker.posts.map(\.0), [.rightMouseDown, .rightMouseUp])
        XCTAssertEqual(maker.posts.map(\.1), [.cgSessionEventTap, .cgSessionEventTap])
        // Still claimed until the hold is settled.
        XCTAssertTrue(barrier.isClaimed(token))
        XCTAssertEqual(barrier.foldDecision(), .blocked)
        barrier.complete(token, .sentOrUnknown)
    }

    func testCancellationAfterDownStillPostsPairedUp() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        maker.onPost = { type in
            if type == .rightMouseDown {
                // Cancellation cannot revoke a claimed token, but the sender
                // must still release the paired up.
                _ = barrier.cancel(token)
            }
        }
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = FakePointer()
        sender.stabilize = {}

        let result = sender.send(plan)
        XCTAssertEqual(result, .claimedSent)
        XCTAssertEqual(maker.posts.map(\.0), [.rightMouseDown, .rightMouseUp])
        barrier.complete(token, .sentOrUnknown)
    }

    func testSingleSendPostsExactlyOnePair() {
        // Replacing the adapter during a post must not split the pair.
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        let replacement = FakeEventMaker()
        maker.onPost = { [weak sender] type in
            if type == .rightMouseDown { sender?.events = replacement }
        }
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = FakePointer()
        sender.stabilize = {}

        let result = sender.send(plan)
        XCTAssertEqual(result, .claimedSent)
        XCTAssertEqual(maker.posts.count, 2)
        XCTAssertEqual(maker.posts.filter { $0.0 == .rightMouseDown }.count, 1)
        XCTAssertEqual(maker.posts.filter { $0.0 == .rightMouseUp }.count, 1)
        XCTAssertTrue(replacement.posts.isEmpty)
        barrier.complete(token, .sentOrUnknown)
    }

    func testSessionEventPairDoesNotPinAPIDOrForgeAWindow() throws {
        let maker = CGEventSyntheticEventMaker()
        let point = CGPoint(x: -435, y: 12)
        for type in [CGEventType.rightMouseDown, .rightMouseUp] {
            let event = try XCTUnwrap(maker.makeEvent(type: type, point: point))
            XCTAssertEqual(event.type, type)
            XCTAssertEqual(event.location, point)
            XCTAssertEqual(event.getIntegerValueField(.mouseEventButtonNumber), 1)
            XCTAssertEqual(event.getIntegerValueField(.mouseEventClickState), 1)
            XCTAssertEqual(event.getIntegerValueField(.eventTargetUnixProcessID), 0)
            XCTAssertEqual(event.getIntegerValueField(.mouseEventWindowUnderMousePointer), 0)
            XCTAssertEqual(event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent), 0)
            XCTAssertTrue(event.flags.isEmpty)
        }
    }

    // MARK: - Live setting at claim time

    func testSenderRechecksLiveSettingAtClaimTime() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        var enabled = true
        let plan = makePlan(
            barrier: barrier,
            token: token,
            isStillAuthorized: { enabled },
            finalValidation: {
                // The user turns the relay off after the final AX validation
                // and before the claim. Only a claim-time live read catches it.
                enabled = false
                return .valid
            }
        )
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        let pointer = FakePointer()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}

        let result = sender.send(plan)
        guard case .notSent(let code, _) = result else {
            return XCTFail("a disabled setting at claim time must refuse, got \(result)")
        }
        XCTAssertEqual(code, "syntheticDisabled")
        XCTAssertTrue(maker.posts.isEmpty)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
        XCTAssertEqual(pointer.restoreCount, 1)
    }

    func testDisablingSettingCancelsPendingSyntheticRequest() {
        let controller = FoldedPanelController()
        var enabled = true
        controller.isSyntheticRightClickEnabled = { enabled }
        controller.setSyntheticRightClickEnabled(true)
        let token = UUID()
        XCTAssertTrue(AXDispatchBarrier.shared.begin(token))
        controller.trackPendingSyntheticTokenForTesting(token)
        XCTAssertTrue(controller.pendingSyntheticTokens.contains(token))

        // The request is still unclaimed. Turning the setting off revokes it
        // through the controller's pending set.
        enabled = false
        controller.setSyntheticRightClickEnabled(false)

        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
        XCTAssertFalse(AXDispatchBarrier.shared.claim(token))
        XCTAssertFalse(controller.model.canRequestEventSynthesisPermission)

        // The sender is told it is still authorized (isolating the revoke).
        // Only the revoked token stops it: no event, no claim.
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = FakePointer()
        sender.stabilize = {}
        let result = sender.send(makePlan(
            barrier: AXDispatchBarrier.shared,
            token: token,
            beginsToken: false
        ))
        guard case .notSent(let code, _) = result else {
            return XCTFail("a revoked token must not be sent, got \(result)")
        }
        XCTAssertEqual(code, "cancelled")
        XCTAssertTrue(maker.posts.isEmpty)
    }

    func testDisablingSettingAfterClaimStillPostsPairedUpAndHolds() {
        let controller = FoldedPanelController()
        var enabled = true
        controller.isSyntheticRightClickEnabled = { enabled }
        controller.setSyntheticRightClickEnabled(true)
        let token = UUID()
        XCTAssertTrue(AXDispatchBarrier.shared.begin(token))
        controller.trackPendingSyntheticTokenForTesting(token)

        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = FakePointer()
        sender.stabilize = {}
        maker.onPost = { type in
            guard type == .rightMouseDown else { return }
            // The user turns the relay off after the claim. The claimed send
            // must still deliver its paired up and keep the hold until the
            // main actor settles it.
            enabled = false
            controller.setSyntheticRightClickEnabled(false)
        }

        let result = sender.send(makePlan(
            barrier: AXDispatchBarrier.shared,
            token: token,
            beginsToken: false
        ))
        XCTAssertEqual(result, .claimedSent)
        XCTAssertEqual(maker.posts.map(\.0), [.rightMouseDown, .rightMouseUp])
        XCTAssertTrue(AXDispatchBarrier.shared.isClaimed(token))
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .blocked)
        AXDispatchBarrier.shared.complete(token, .sentOrUnknown)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testPointerMovedByUserIsNotRestored() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        let pointer = FakePointer()
        let clickPoint = plan.clickPoint
        let moved = CGPoint(x: clickPoint.x + 80, y: clickPoint.y + 80)
        let counts = pointer.baseline
        // Call 1: before warp. Call 2: still at the warp point. Call 3: the
        // claim-time recheck (still at the warp point). Call 4: the user moved
        // during the post-claim window, which the restore policy must respect.
        pointer.snapshotSequence = [
            counts,
            SyntheticPointerSnapshot(
                location: clickPoint,
                mouseMovedCount: counts.mouseMovedCount,
                leftDownCount: counts.leftDownCount,
                rightDownCount: counts.rightDownCount,
                otherDownCount: counts.otherDownCount
            ),
            SyntheticPointerSnapshot(
                location: clickPoint,
                mouseMovedCount: counts.mouseMovedCount,
                leftDownCount: counts.leftDownCount,
                rightDownCount: counts.rightDownCount,
                otherDownCount: counts.otherDownCount
            ),
            SyntheticPointerSnapshot(
                location: moved,
                mouseMovedCount: counts.mouseMovedCount + 1,
                leftDownCount: counts.leftDownCount,
                rightDownCount: counts.rightDownCount,
                otherDownCount: counts.otherDownCount
            ),
        ]
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}

        let result = sender.send(plan)
        XCTAssertEqual(result, .claimedSent)
        XCTAssertEqual(pointer.restoreCount, 0)
        XCTAssertEqual(maker.posts.map(\.0), [.rightMouseDown, .rightMouseUp])
        barrier.complete(token, .sentOrUnknown)
    }

    func testUnknownRightDownAtTheSamePointPreventsPointerRestoration() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        let pointer = FakePointer()
        let maker = FakeEventMaker()
        maker.onPost = { type in
            if type == .rightMouseDown { pointer.current.rightDownCount += 1 }
        }
        let sender = FoldedPanelSyntheticSender()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}

        XCTAssertEqual(sender.send(plan), .claimedSent)
        XCTAssertEqual(maker.posts.map(\.0), [.rightMouseDown, .rightMouseUp])
        XCTAssertEqual(pointer.current.location, plan.clickPoint)
        XCTAssertEqual(pointer.restoreCount, 0, "a session counter does not identify the source")
        barrier.complete(token, .sentOrUnknown)
    }

    func testSyntheticPostAlwaysSettlesAsUnknownAndHolds() {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .same }
        let execution = FoldedPanelSendExecution(
            outcome: .sent,
            transport: .syntheticRightClick,
            barrierClaimed: false
        )
        let settlement = controller.settleClaimedSendForTesting(
            execution,
            token: UUID(),
            identity: SurfaceProcessIdentity(pid: 4242, bundleID: "test.sender", launchDate: nil),
            transactionAlive: true
        )
        XCTAssertEqual(settlement, .observing)
        XCTAssertTrue(controller.hasSurfaceHold)
    }

    // MARK: - Claim-time input and pointer recheck

    func testInputChangedBetweenFinalValidationAndClaimRefuses() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        let pointer = FakePointer()
        var inputReads = 0
        sender.preflight = { true }
        sender.inputState = {
            inputReads += 1
            // Read 1: start, read 2: after warp, read 3: claim-time recheck.
            if inputReads >= 3 {
                return SyntheticInputState(
                    readable: true,
                    mouseButtonDown: true,
                    modifierKeyDown: false
                )
            }
            return .clear
        }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}

        let result = sender.send(plan)
        guard case .notSent(let code, _) = result else {
            return XCTFail("input active at claim time must refuse, got \(result)")
        }
        XCTAssertEqual(code, "inputActive")
        XCTAssertEqual(inputReads, 3)
        XCTAssertTrue(maker.posts.isEmpty)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    func testPointerMovedBeforeClaimRefusesAndRestores() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        let clickPoint = plan.clickPoint
        let pointer = FakePointer()
        let counts = pointer.baseline
        let moved = CGPoint(x: clickPoint.x + 60, y: clickPoint.y + 40)
        // Reads: initial, after warp, claim recheck (moved), then the restore
        // policy's own read (back at the warp point, no new user event).
        pointer.snapshotSequence = [
            counts,
            snapshot(at: clickPoint, counts: counts),
            snapshot(at: moved, counts: counts),
            snapshot(at: clickPoint, counts: counts),
        ]
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}

        let result = sender.send(plan)
        guard case .notSent(let code, _) = result else {
            return XCTFail("pointer away from the click point must refuse, got \(result)")
        }
        XCTAssertEqual(code, "pointerMovedBeforeClaim")
        XCTAssertTrue(maker.posts.isEmpty)
        XCTAssertEqual(pointer.restoreCount, 1)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    func testPointerMovedByUserBeforeClaimIsNotStolen() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        let clickPoint = plan.clickPoint
        let pointer = FakePointer()
        let counts = pointer.baseline
        let moved = CGPoint(x: clickPoint.x + 90, y: clickPoint.y - 30)
        let movedCounts = SyntheticPointerSnapshot(
            location: moved,
            mouseMovedCount: counts.mouseMovedCount + 1,
            leftDownCount: counts.leftDownCount,
            rightDownCount: counts.rightDownCount,
            otherDownCount: counts.otherDownCount
        )
        pointer.snapshotSequence = [
            counts,
            snapshot(at: clickPoint, counts: counts),
            movedCounts,
            movedCounts,
        ]
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}

        let result = sender.send(plan)
        guard case .notSent(let code, _) = result else {
            return XCTFail("a user-moved pointer must refuse, got \(result)")
        }
        XCTAssertEqual(code, "pointerMovedBeforeClaim")
        XCTAssertTrue(maker.posts.isEmpty)
        XCTAssertEqual(pointer.restoreCount, 0)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    // MARK: - Bounded AX reads

    func testSlowAxReadIsBounded() {
        // A virtual clock: every parent read costs the full messaging timeout.
        // The walk must stop at the fixed read cap, proving the post-warp
        // exposure is bounded without waiting in real time.
        var simulated: TimeInterval = 0
        var parentReads = 0
        let outcome = SyntheticHitChainWalk.walk(
            hit: 0,
            target: Int.max,
            matches: { $0 == $1 },
            parent: { node in
                parentReads += 1
                simulated += TimeInterval(SyntheticAXReadBudget.messagingTimeout)
                return node + 1
            }
        )
        XCTAssertEqual(parentReads, SyntheticAXReadBudget.maximumParentReads)
        XCTAssertLessThanOrEqual(
            simulated,
            TimeInterval(SyntheticAXReadBudget.messagingTimeout)
                * Double(SyntheticAXReadBudget.maximumParentReads)
        )
        XCTAssertEqual(outcome.hit, .other)
        XCTAssertEqual(outcome.ancestors.count, parentReads)
    }

    func testHitAdapterAppliesBoundedReadTimeout() {
        let tester = AXSyntheticHitTester()
        var applied: [Float] = []
        tester.setTimeout = { _, timeout in applied.append(timeout) }
        tester.hitReader = { _, _ in (nil, .failure) }
        let result = tester.chain(at: .zero, target: AXUIElementCreateSystemWide())
        XCTAssertEqual(result, .unreadable(code: "hitUnavailable"))
        XCTAssertEqual(applied, [SyntheticAXReadBudget.messagingTimeout])
    }

    // MARK: - Claim failure restores the pointer

    func testFinalRefusalRestoresBeforeAllowingAnotherAction() {
        let barrier = AXDispatchBarrier()
        let plan = makePlan(barrier: barrier, token: UUID(), finalValidation: {
            .invalid(code: "targetMoved", message: "moved")
        })
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        let pointer = FakePointer()
        pointer.onRestore = { XCTAssertEqual(barrier.foldDecision(), .blocked) }
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}

        XCTAssertEqual(sender.send(plan), .notSent(code: "targetMoved", message: "moved"))
        XCTAssertTrue(maker.posts.isEmpty)
        XCTAssertEqual(pointer.restoreCount, 1)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    func testAlreadyCancelledRequestDoesNotCreateEventsOrMoveThePointer() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token)
        XCTAssertEqual(barrier.cancel(token), .notSent)
        let sender = FoldedPanelSyntheticSender()
        let events = FakeEventMaker()
        let pointer = FakePointer()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = events
        sender.pointer = pointer
        sender.stabilize = {}
        guard case .notSent(let code, _) = sender.send(plan) else { return XCTFail("cancelled") }
        XCTAssertEqual(code, "cancelled")
        XCTAssertEqual(events.makeCount, 0)
        XCTAssertNil(pointer.warpedTo)
        XCTAssertTrue(events.posts.isEmpty)
    }

    func testClaimFailureRestoresPointerWhenSafe() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token, finalValidation: {
            XCTAssertEqual(barrier.cancel(token), .notSent)
            return .valid
        })
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        let pointer = FakePointer()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}

        let result = sender.send(plan)
        guard case .notSent(let code, _) = result else {
            return XCTFail("a revoked token must not send, got \(result)")
        }
        XCTAssertEqual(code, "cancelled")
        XCTAssertTrue(maker.posts.isEmpty)
        XCTAssertEqual(pointer.restoreCount, 1)
    }

    func testClaimFailureDoesNotStealMovedPointer() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let plan = makePlan(barrier: barrier, token: token, finalValidation: {
            XCTAssertEqual(barrier.cancel(token), .notSent)
            return .valid
        })
        let clickPoint = plan.clickPoint
        let pointer = FakePointer()
        let counts = pointer.baseline
        let moved = CGPoint(x: clickPoint.x + 70, y: clickPoint.y + 20)
        let movedCounts = SyntheticPointerSnapshot(
            location: moved,
            mouseMovedCount: counts.mouseMovedCount + 1,
            leftDownCount: counts.leftDownCount,
            rightDownCount: counts.rightDownCount,
            otherDownCount: counts.otherDownCount
        )
        // The claim-time read still sees the warp point; the user moves right
        // after it, before the failed claim returns. The restore must not pull
        // the pointer back.
        pointer.snapshotSequence = [
            counts,
            snapshot(at: clickPoint, counts: counts),
            snapshot(at: clickPoint, counts: counts),
            movedCounts,
        ]
        let sender = FoldedPanelSyntheticSender()
        let maker = FakeEventMaker()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.events = maker
        sender.pointer = pointer
        sender.stabilize = {}

        let result = sender.send(plan)
        guard case .notSent(let code, _) = result else {
            return XCTFail("a revoked token must not send, got \(result)")
        }
        XCTAssertEqual(code, "cancelled")
        XCTAssertTrue(maker.posts.isEmpty)
        XCTAssertEqual(pointer.restoreCount, 0)
    }

    private func snapshot(
        at point: CGPoint,
        counts: SyntheticPointerSnapshot
    ) -> SyntheticPointerSnapshot {
        SyntheticPointerSnapshot(
            location: point,
            mouseMovedCount: counts.mouseMovedCount,
            leftDownCount: counts.leftDownCount,
            rightDownCount: counts.rightDownCount,
            otherDownCount: counts.otherDownCount
        )
    }

    private func makePlan(
        barrier: AXDispatchBarrier,
        token: UUID,
        beginsToken: Bool = true,
        isStillAuthorized: @escaping () -> Bool = { true },
        finalValidation: @escaping () -> FoldedPanelSyntheticValidation = { .valid }
    ) -> FoldedPanelSyntheticPlan {
        let lifecycle = AXDispatchLifecycle(barrier: barrier)
        if beginsToken {
            XCTAssertTrue(lifecycle.begin(token))
        }
        return FoldedPanelSyntheticPlan(
            token: token,
            clickPoint: CGPoint(x: 1200, y: 12),
            lifecycle: lifecycle,
            finalValidation: finalValidation,
            isStillAuthorized: isStillAuthorized
        )
    }
}

final class FakeEventMaker: SyntheticRightClickEventMaking {
    var makeCount = 0
    var posts: [(CGEventType, CGEventTapLocation)] = []
    var failDown = false
    var failUp = false
    var onPost: ((CGEventType) -> Void)?

    func makeEvent(type: CGEventType, point: CGPoint) -> CGEvent? {
        makeCount += 1
        if type == .rightMouseDown, failDown { return nil }
        if type == .rightMouseUp, failUp { return nil }
        return CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: .right
        )
    }

    func post(_ event: CGEvent, at tap: CGEventTapLocation) {
        posts.append((event.type, tap))
        onPost?(event.type)
    }
}

final class FakePointer: SyntheticPointerControlling {
    let baseline = SyntheticPointerSnapshot(
        location: CGPoint(x: 20, y: 20),
        mouseMovedCount: 10,
        leftDownCount: 2,
        rightDownCount: 3,
        otherDownCount: 1
    )
    var current: SyntheticPointerSnapshot
    var snapshotSequence: [SyntheticPointerSnapshot] = []
    var warpResult = true
    var warpedTo: CGPoint?
    var restoreCount = 0
    var onRestore: (() -> Void)?

    init() {
        current = baseline
    }

    func snapshot() -> SyntheticPointerSnapshot? {
        if !snapshotSequence.isEmpty {
            return snapshotSequence.removeFirst()
        }
        return current
    }

    func warp(to point: CGPoint) -> Bool {
        guard warpResult else { return false }
        warpedTo = point
        current = SyntheticPointerSnapshot(
            location: point,
            mouseMovedCount: baseline.mouseMovedCount,
            leftDownCount: baseline.leftDownCount,
            rightDownCount: baseline.rightDownCount,
            otherDownCount: baseline.otherDownCount
        )
        return true
    }

    func restore(_ snapshot: SyntheticPointerSnapshot) {
        onRestore?()
        restoreCount += 1
        current = snapshot
    }
}
