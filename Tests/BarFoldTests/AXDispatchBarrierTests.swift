import Foundation
import XCTest
@testable import BarFoldProtocol

final class AXDispatchBarrierTests: XCTestCase {
    /// A barrier lock whose `tryLock` can be made to fail exactly once. The
    /// barrier's deferred-cancel path exists for this real contention case.
    private final class ControllableBarrierLock: AXDispatchLocking {
        private let inner = NSLock()
        var failNextTry = false

        func lock() { inner.lock() }
        func unlock() { inner.unlock() }

        func tryLock() -> Bool {
            if failNextTry {
                failNextTry = false
                return false
            }
            return inner.try()
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = 0

        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }

        func increment() {
            lock.lock()
            storage += 1
            lock.unlock()
        }
    }

    private final class FakeFoldEngine {
        private(set) var collapseCount = 0

        func request(_ barrier: AXDispatchBarrier, entrance: String) -> AXDispatchFoldDecision {
            let decision = barrier.foldDecision()
            if decision == .allowed {
                collapseCount += 1
            }
            _ = entrance
            return decision
        }
    }

    private let entrances = ["manual", "cli", "auto", "launch", "wake", "screen-delayed"]

    func testCancelBeforeClaimPermanentlyRejectsTokenAndNeverSends() {
        let barrier = AXDispatchBarrier()
        let lifecycle = AXDispatchLifecycle(barrier: barrier)
        let token = UUID()
        let sender = Counter()

        XCTAssertTrue(lifecycle.begin(token))
        XCTAssertEqual(barrier.cancel(token), .notSent)
        XCTAssertFalse(barrier.begin(token), "a cancelled token must not be reusable")
        let result = lifecycle.dispatch(token: token) {
            sender.increment()
            return .sentOrUnknown
        }
        XCTAssertEqual(result, .notClaimed)
        XCTAssertEqual(sender.value, 0)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    func testClaimedDispatchBlocksEveryFoldEntranceUntilWorkerReturns() {
        let barrier = AXDispatchBarrier()
        let lifecycle = AXDispatchLifecycle(barrier: barrier)
        let token = UUID()
        let engine = FakeFoldEngine()
        let sender = Counter()
        let sendStarted = DispatchSemaphore(value: 0)
        let releaseSend = DispatchSemaphore(value: 0)
        let workerFinished = DispatchSemaphore(value: 0)

        XCTAssertTrue(lifecycle.begin(token))
        DispatchQueue.global(qos: .userInitiated).async {
            _ = lifecycle.dispatch(token: token) {
                sender.increment()
                sendStarted.signal()
                _ = releaseSend.wait(timeout: .now() + 5)
                return .sentOrUnknown
            }
            workerFinished.signal()
        }

        XCTAssertEqual(sendStarted.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(barrier.foldDecision(), .blocked)
        for entrance in entrances {
            XCTAssertEqual(engine.request(barrier, entrance: entrance), .blocked)
        }
        XCTAssertEqual(engine.collapseCount, 0)
        XCTAssertEqual(barrier.cancel(token), .inFlight)

        releaseSend.signal()
        XCTAssertEqual(workerFinished.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(sender.value, 1)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
        XCTAssertEqual(engine.request(barrier, entrance: "manual"), .allowed)
        XCTAssertEqual(engine.collapseCount, 1)
    }

    func testSafetyUIEndAndDuplicateRequestsDoNotReleaseClaimedGate() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        let engine = FakeFoldEngine()

        XCTAssertTrue(barrier.begin(token))
        XCTAssertTrue(barrier.claim(token))
        // Safety event ends the UI handoff but must not touch the dispatch gate.
        for entrance in entrances {
            XCTAssertEqual(engine.request(barrier, entrance: entrance), .blocked)
        }
        XCTAssertTrue(barrier.claim(token) == false)
        XCTAssertEqual(barrier.cancel(token), .inFlight)
        XCTAssertEqual(engine.collapseCount, 0)

        barrier.complete(token, .sentOrUnknown)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    func testValidationFailureCompletesAsNotSentWithoutSenderOrFoldBlock() {
        let barrier = AXDispatchBarrier()
        let lifecycle = AXDispatchLifecycle(barrier: barrier)
        let token = UUID()
        let sender = Counter()

        XCTAssertTrue(lifecycle.begin(token))
        lifecycle.rejectValidation(token)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
        XCTAssertEqual(lifecycle.dispatch(token: token) {
            sender.increment()
            return .sentOrUnknown
        }, .notClaimed)
        XCTAssertEqual(sender.value, 0)
    }

    func testNotSentCompletionAllowsFoldAndSendsAtMostOnce() {
        let barrier = AXDispatchBarrier()
        let lifecycle = AXDispatchLifecycle(barrier: barrier)
        let token = UUID()
        let sender = Counter()

        XCTAssertTrue(lifecycle.begin(token))
        let result = lifecycle.dispatch(token: token) {
            sender.increment()
            return .notSent
        }
        XCTAssertEqual(result, .completed(.notSent))
        XCTAssertEqual(sender.value, 1)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
        XCTAssertEqual(lifecycle.dispatch(token: token) {
            sender.increment()
            return .sentOrUnknown
        }, .notClaimed)
        XCTAssertEqual(sender.value, 1)
    }

    func testOldTokenLateCompletionCannotClearNewClaim() {
        let barrier = AXDispatchBarrier()
        let oldToken = UUID()
        let newToken = UUID()

        XCTAssertTrue(barrier.begin(oldToken))
        XCTAssertTrue(barrier.claim(oldToken))
        barrier.complete(oldToken, .sentOrUnknown)

        XCTAssertTrue(barrier.begin(newToken))
        XCTAssertTrue(barrier.claim(newToken))
        barrier.complete(oldToken, .notSent)

        XCTAssertEqual(barrier.foldDecision(), .blocked)
        barrier.complete(newToken, .notSent)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    func testWorkerNeverReturningKeepsFoldBlocked() {
        let barrier = AXDispatchBarrier()
        let token = UUID()

        XCTAssertTrue(barrier.begin(token))
        XCTAssertTrue(barrier.claim(token))
        XCTAssertEqual(barrier.foldDecision(), .blocked)
        XCTAssertEqual(barrier.cancel(token), .inFlight)
        XCTAssertEqual(barrier.foldDecision(), .blocked)
    }

    // MARK: - Deferred cancellation and stale validating

    func testCancelWithoutLockDefersAndEventuallyReleases() {
        let lock = ControllableBarrierLock()
        let barrier = AXDispatchBarrier(lock: lock)
        let token = UUID()

        XCTAssertTrue(barrier.begin(token))
        XCTAssertEqual(barrier.foldDecision(), .blocked)

        // The cancel cannot inspect the state. It must not be dropped: the
        // next successful acquisition applies it by token identity.
        lock.failNextTry = true
        XCTAssertEqual(barrier.cancel(token), .inFlight)

        XCTAssertEqual(
            barrier.foldDecision(),
            .allowed,
            "the deferred cancel must eventually release the validating gate"
        )
        XCTAssertFalse(
            barrier.begin(token),
            "a deferred cancel must revoke the token so a late worker cannot begin it"
        )
    }

    func testPendingCancelNeverTouchesClaimedToken() {
        let lock = ControllableBarrierLock()
        let barrier = AXDispatchBarrier(lock: lock)
        let token = UUID()

        XCTAssertTrue(barrier.begin(token))
        XCTAssertTrue(barrier.claim(token))
        lock.failNextTry = true
        XCTAssertEqual(barrier.cancel(token), .inFlight)

        // Draining the pending cancel must leave the claimed gate intact.
        XCTAssertTrue(barrier.isClaimed(token))
        XCTAssertEqual(barrier.foldDecision(), .blocked)

        // The claimed worker keeps its own settlement outcome, never `.notSent`
        // from the deferred cancel.
        barrier.complete(token, .sentOrUnknown)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
        XCTAssertEqual(barrier.cancel(token), .sentOrUnknown)
    }

    func testStaleValidatingBlocksFoldButLogsEvent() {
        let barrier = AXDispatchBarrier()
        let token = UUID()
        var now = Date(timeIntervalSince1970: 1_000)
        barrier.now = { now }
        barrier.staleValidatingThreshold = 10
        var events: [(String, TimeInterval)] = []
        barrier.onStaleValidating = { prefix, elapsed in
            events.append((prefix, elapsed))
        }

        XCTAssertTrue(barrier.begin(token))
        XCTAssertEqual(barrier.foldDecision(), .blocked)
        XCTAssertTrue(events.isEmpty)

        now = now.addingTimeInterval(11)
        // Still blocked: without proof that nothing was sent, folding is unsafe.
        XCTAssertEqual(barrier.foldDecision(), .blocked)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.0, String(token.uuidString.prefix(8)))
        XCTAssertGreaterThanOrEqual(events.first?.1 ?? 0, 10)

        // One event per stale token, not one per fold attempt.
        XCTAssertEqual(barrier.foldDecision(), .blocked)
        XCTAssertEqual(events.count, 1)

        barrier.complete(token, .notSent)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    func testSharedLifecycleUsesTheSharedFoldBarrier() {
        let token = UUID()
        XCTAssertTrue(AXDispatchLifecycle.shared.begin(token))
        XCTAssertTrue(AXDispatchLifecycle.shared.barrier.claim(token))
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .blocked)
        AXDispatchLifecycle.shared.barrier.complete(token, .notSent)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    // MARK: - AX error delivery semantics

    func testAXErrorClassificationOnlyProvesNotPerformedForDefiniteErrors() {
        XCTAssertEqual(AXActionDelivery.classify(.success), .performed)
        // A timeout / generic failure may still have opened a native surface.
        XCTAssertEqual(AXActionDelivery.classify(.cannotComplete), .unknown)
        XCTAssertEqual(AXActionDelivery.classify(.failure), .unknown)

        XCTAssertEqual(AXActionDelivery.classify(.invalidUIElement), .notPerformed)
        XCTAssertEqual(AXActionDelivery.classify(.actionUnsupported), .notPerformed)
        XCTAssertEqual(AXActionDelivery.classify(.apiDisabled), .notPerformed)
    }

    func testOnlyDefiniteAXFailuresCompleteTheGateAsNotSent() {
        XCTAssertEqual(AXActionDelivery.performed.dispatchOutcome, .sentOrUnknown)
        XCTAssertEqual(AXActionDelivery.unknown.dispatchOutcome, .sentOrUnknown)
        XCTAssertEqual(AXActionDelivery.notPerformed.dispatchOutcome, .notSent)
    }
}
