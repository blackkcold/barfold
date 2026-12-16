import ApplicationServices
import Foundation

/// Result of one real AX send attempt. Once the AX call has been invoked, the
/// public API cannot prove whether the target processed it; callers must treat
/// this as unknown rather than as a confirmed success.
public enum AXDispatchOutcome: Sendable, Equatable {
    case notSent
    case sentOrUnknown
}

/// What one `AXUIElementPerformAction` error proves about delivery.
///
/// Most AX errors only say "the call did not return success"; they do not prove
/// that the target app did nothing. Treating them as "not sent" would let the
/// bar fold while a native surface may already be open, so only errors that
/// make the action impossible are classified as `.notPerformed`.
public enum AXActionDelivery: Sendable, Equatable {
    /// The call returned `.success`; the target may or may not have acted.
    case performed
    /// The call failed in a way that does not prove whether it ran.
    case unknown
    /// The call provably could not run (bad element, unsupported action,
    /// revoked permission, illegal argument).
    case notPerformed

    public static func classify(_ error: AXError) -> AXActionDelivery {
        switch error {
        case .success:
            return .performed
        case .invalidUIElement, .invalidUIElementObserver, .actionUnsupported,
             .attributeUnsupported, .parameterizedAttributeUnsupported,
             .notImplemented, .illegalArgument, .apiDisabled,
             .notificationUnsupported, .notificationAlreadyRegistered,
             .notificationNotRegistered, .notEnoughPrecision:
            return .notPerformed
        case .cannotComplete, .failure, .noValue:
            return .unknown
        @unknown default:
            return .unknown
        }
    }

    /// Only a proven no-op may release the gate as `.notSent`. Everything else
    /// stays `.sentOrUnknown` so a possible native surface keeps the bar
    /// expanded until the caller finishes observing it.
    public var dispatchOutcome: AXDispatchOutcome {
        self == .notPerformed ? .notSent : .sentOrUnknown
    }
}

/// What a cancellation proved. `.notSent` is safe to end/fold; `.inFlight`
/// means the token was claimed or the gate could not be inspected; the worker
/// must return before a fold is allowed.
public enum AXDispatchCancellation: Sendable, Equatable {
    case notSent
    case inFlight
    case sentOrUnknown
}

public enum AXDispatchFoldDecision: Sendable, Equatable {
    case allowed
    case blocked
}

public enum AXDispatchRunResult: Sendable, Equatable {
    case notClaimed
    case completed(AXDispatchOutcome)
}

/// Minimal lock seam for the barrier. Production uses `AXDispatchNSLock`;
/// tests can make `tryLock` fail once to exercise real contention.
protocol AXDispatchLocking: AnyObject {
    func lock()
    func unlock()
    func tryLock() -> Bool
}

final class AXDispatchNSLock: AXDispatchLocking {
    private let inner = NSLock()

    func lock() { inner.lock() }
    func unlock() { inner.unlock() }
    func tryLock() -> Bool { inner.try() }
}

/// Token-scoped lifecycle gate independent of UI handoff, panel state or
/// window/generation state.
///
/// Lock discipline: the lock only guards the tiny state transition below. It is
/// never held across validation or the AX call. `cancel` and `foldDecision`
/// use `tryLock` so main-actor callers fail closed instead of waiting.
public final class AXDispatchBarrier: @unchecked Sendable {
    public static let shared = AXDispatchBarrier()

    private enum State {
        case idle
        case validating(UUID)
        case claimed(UUID)
        case completed(UUID, AXDispatchOutcome)
    }

    private let lock: any AXDispatchLocking
    /// Guards `pendingCancels` only. The main-state path takes this while
    /// holding `lock`; the failed-`tryLock` path takes it alone. No other code
    /// takes `lock` while holding `pendingLock`, so the order cannot invert.
    private let pendingLock = NSLock()
    /// Cancels that could not inspect the state because `lock.tryLock` failed.
    /// They are applied by token identity on the next successful acquisition.
    private var pendingCancels: Set<UUID> = []
    private var state: State = .idle
    /// A token cancelled before claim is permanently retired; a late worker
    /// can never re-register or claim it.
    private var revokedTokens: Set<UUID> = []
    private var validatingSince: Date?
    private var staleReportedToken: UUID?

    /// Injectable clock for the stale-validating diagnostic. Called while the
    /// main lock is held: it must be trivial and must not call back into the
    /// barrier.
    var now: () -> Date = Date.init
    /// A validating token older than this stays blocked: without proof that
    /// nothing was sent, folding is unsafe. It also reports one event per token
    /// so field logs can show the stuck gate.
    var staleValidatingThreshold: TimeInterval = 10
    /// `barrier_stale_validating` payload: token prefix and elapsed seconds.
    public var onStaleValidating: ((String, TimeInterval) -> Void)?

    public convenience init() {
        self.init(lock: AXDispatchNSLock())
    }

    init(lock: any AXDispatchLocking) {
        self.lock = lock
    }

    /// Registers a token before the worker is started. Registration is allowed
    /// only when no validation/claim is active. A completed old token may be
    /// replaced; late completion for that old token is ignored by identity.
    public func begin(_ token: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        drainPendingCancelsLocked()
        guard !revokedTokens.contains(token) else { return false }
        switch state {
        case .idle, .completed:
            state = .validating(token)
            validatingSince = now()
            staleReportedToken = nil
            return true
        case .validating, .claimed:
            return false
        }
    }

    /// Avoid starting pointer work for an already cancelled or replaced send.
    /// This check does not reserve the token: `claim` is still required.
    public func isValidating(_ token: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        drainPendingCancelsLocked()
        guard case .validating(let current) = state else { return false }
        return current == token
    }

    /// The irrevocable linearization point. Once true, cancellation can only
    /// report in-flight; folding stays blocked until `complete`.
    public func claim(_ token: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        drainPendingCancelsLocked()
        guard case .validating(let current) = state, current == token else {
            return false
        }
        state = .claimed(token)
        validatingSince = nil
        staleReportedToken = nil
        return true
    }

    /// Worker completion. Token identity is checked, so a late old worker
    /// cannot clear a newer token.
    public func complete(_ token: UUID, _ outcome: AXDispatchOutcome) {
        lock.lock()
        defer { lock.unlock() }
        drainPendingCancelsLocked()
        switch state {
        case .validating(let current) where current == token,
             .claimed(let current) where current == token:
            state = .completed(token, outcome)
            validatingSince = nil
            staleReportedToken = nil
        default:
            break
        }
    }

    /// Whether this exact token currently holds the claimed gate. Used by the
    /// sender to prove the claim before posting; never by cancellation.
    public func isClaimed(_ token: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        drainPendingCancelsLocked()
        guard case .claimed(let current) = state else { return false }
        return current == token
    }

    /// Cancels a token before claim. If the lock cannot be acquired, the cancel
    /// is queued and applied by identity on the next successful acquisition;
    /// returning `.inFlight` never means "dropped". A claimed token is never
    /// revoked or released here.
    public func cancel(_ token: UUID) -> AXDispatchCancellation {
        guard lock.tryLock() else {
            pendingLock.lock()
            pendingCancels.insert(token)
            pendingLock.unlock()
            return .inFlight
        }
        drainPendingCancelsLocked()
        let result = cancelLocked(token)
        lock.unlock()
        return result
    }

    /// The single fold-admission policy used by every actual engine-collapse
    /// entry. A busy lock fails closed. A validating token past the threshold
    /// stays blocked (an unknown send must not fold) but reports exactly one
    /// diagnostic event.
    public func foldDecision() -> AXDispatchFoldDecision {
        guard lock.tryLock() else { return .blocked }
        drainPendingCancelsLocked()
        let decision: AXDispatchFoldDecision
        var stale: (String, TimeInterval)?
        switch state {
        case .validating(let token):
            decision = .blocked
            if staleReportedToken != token, let since = validatingSince {
                let elapsed = now().timeIntervalSince(since)
                if elapsed >= staleValidatingThreshold {
                    stale = (String(token.uuidString.prefix(8)), elapsed)
                    staleReportedToken = token
                }
            }
        case .claimed:
            decision = .blocked
        case .idle, .completed:
            decision = .allowed
        }
        lock.unlock()
        if let stale {
            onStaleValidating?(stale.0, stale.1)
        }
        return decision
    }

    /// Must be called with `lock` held.
    private func cancelLocked(_ token: UUID) -> AXDispatchCancellation {
        switch state {
        case .validating(let current) where current == token:
            state = .idle
            validatingSince = nil
            staleReportedToken = nil
            revokedTokens.insert(token)
            return .notSent
        case .claimed(let current) where current == token:
            return .inFlight
        case .completed(let current, let outcome) where current == token:
            return outcome == .notSent ? .notSent : .sentOrUnknown
        default:
            return .notSent
        }
    }

    /// Applies cancels that could not take the main lock. Must be called with
    /// `lock` held. Only `.validating` is released; `.claimed` is deliberately
    /// untouched so its worker settles it through the normal hold path. An
    /// `.idle` token is revoked so a cancel that raced `begin` still wins.
    private func drainPendingCancelsLocked() {
        pendingLock.lock()
        guard !pendingCancels.isEmpty else {
            pendingLock.unlock()
            return
        }
        let tokens = pendingCancels
        pendingCancels.removeAll()
        pendingLock.unlock()
        for token in tokens {
            switch state {
            case .validating(let current) where current == token:
                state = .idle
                validatingSince = nil
                staleReportedToken = nil
                revokedTokens.insert(token)
            case .idle:
                revokedTokens.insert(token)
            case .validating:
                // A different token is validating. Revoke only the cancelled
                // identity so it can never begin or claim later.
                revokedTokens.insert(token)
            case .claimed, .completed:
                break
            }
        }
    }
}

/// Production orchestration used by the real AX sender. Validation must be
/// performed by the caller before `dispatch`; this type only claims, invokes
/// the sender once, and completes the barrier before returning.
public final class AXDispatchLifecycle: @unchecked Sendable {
    public static let shared = AXDispatchLifecycle(barrier: AXDispatchBarrier.shared)

    public let barrier: AXDispatchBarrier

    public init(barrier: AXDispatchBarrier = .shared) {
        self.barrier = barrier
    }

    @discardableResult
    public func begin(_ token: UUID) -> Bool {
        barrier.begin(token)
    }

    /// Validation failed before any send. This is a proof of not-sent and
    /// releases the gate for folding.
    public func rejectValidation(_ token: UUID) {
        barrier.complete(token, .notSent)
    }

    /// Claims and sends exactly once, then completes immediately. Used by
    /// tests and by callers that do not need the deferred settlement.
    public func dispatch(
        token: UUID,
        send: () -> AXDispatchOutcome
    ) -> AXDispatchRunResult {
        guard barrier.claim(token) else { return .notClaimed }
        let outcome = send()
        barrier.complete(token, outcome)
        return .completed(outcome)
    }

    /// Claims and sends exactly once. The sender runs outside every barrier
    /// lock. Completion is unconditional on the worker path, including errors
    /// and an unknown AX result.
    ///
    /// This variant keeps the `.claimed` gate after `send` returns. The caller
    /// must install its surface hold on the main actor and then call
    /// `settleClaimed`. That closes the window where the AX call had already
    /// returned but the hold was not yet recorded: `foldDecision` stays
    /// `.blocked` for the whole interval. No lock is held across the actor
    /// boundary.
    public func dispatchDeferred(
        token: UUID,
        send: () -> AXDispatchOutcome
    ) -> AXDispatchRunResult {
        guard barrier.claim(token) else { return .notClaimed }
        let outcome = send()
        return .completed(outcome)
    }

    /// Releases a gate claimed by `dispatchDeferred` (or by a CG sender) after
    /// the main actor confirmed the hold. Token identity is checked, so a late
    /// old settlement cannot release a newer claim.
    public func settleClaimed(_ token: UUID, _ outcome: AXDispatchOutcome) {
        barrier.complete(token, outcome)
    }

    /// Pre-claim refusal path. A token still in `.validating` is completed as
    /// `.notSent`; a cancelled or replaced token is ignored by identity.
    public func rejectClaim(_ token: UUID) {
        barrier.complete(token, .notSent)
    }
}
