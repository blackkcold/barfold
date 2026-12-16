import AppKit
import ApplicationServices
import BarFoldProtocol
import CoreGraphics

// MARK: - Public AX hit chain

/// One public AX hit test: the element at the final click point and the
/// `AXParent` chain up to the policy limit. The adapter never searches a
/// container's subtree; it only walks upward.
enum SyntheticHitChainResult: Equatable {
    case resolved(hit: SyntheticHitRelation, ancestors: [SyntheticHitRelation])
    case noElement
    case unreadable(code: String)
}

protocol SyntheticHitTesting {
    func chain(at point: CGPoint, target: AXUIElement) -> SyntheticHitChainResult
}

/// Real `AXUIElementCopyElementAtPosition` + `AXParent` adapter. Every failed
/// parent read becomes `.unreadable`, never `.other`: an unprovable chain must
/// refuse the send. Every AX read is bounded by `SyntheticAXReadBudget`.
final class AXSyntheticHitTester: SyntheticHitTesting {
    var readTimeout: Float = SyntheticAXReadBudget.messagingTimeout
    var setTimeout: (AXUIElement, Float) -> Void = { AXUIElementSetMessagingTimeout($0, $1) }
    /// Injectable for tests; production uses the real system-wide hit test.
    var hitReader: (AXUIElement, CGPoint) -> (AXUIElement?, AXError) = { system, point in
        var raw: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(
            system,
            Float(point.x),
            Float(point.y),
            &raw
        )
        return (raw, error)
    }
    /// Injectable for tests; production reads the real `AXParent` attribute.
    var parentReader: (AXUIElement) -> CFTypeRef? = { element in
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXParentAttribute as CFString,
            &raw
        ) == .success else { return nil }
        return raw
    }

    func chain(at point: CGPoint, target: AXUIElement) -> SyntheticHitChainResult {
        let system = AXUIElementCreateSystemWide()
        setTimeout(system, readTimeout)
        let (rawElement, error) = hitReader(system, point)
        guard error == .success, let hit = rawElement else {
            return error == .success ? .noElement : .unreadable(code: "hitUnavailable")
        }
        let outcome = SyntheticHitChainWalk.walk(
            hit: hit,
            target: target,
            matches: { CFEqual($0, $1) },
            parent: { [self] element in
                setTimeout(element, readTimeout)
                guard let raw = parentReader(element),
                      CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
                return (raw as! AXUIElement)
            }
        )
        return .resolved(hit: outcome.hit, ancestors: outcome.ancestors)
    }
}

// MARK: - Pointer

protocol SyntheticPointerControlling {
    func snapshot() -> SyntheticPointerSnapshot?
    func warp(to point: CGPoint) -> Bool
    func restore(_ snapshot: SyntheticPointerSnapshot)
}

final class SystemSyntheticPointerController: SyntheticPointerControlling {
    func snapshot() -> SyntheticPointerSnapshot? {
        guard let event = CGEvent(source: nil) else { return nil }
        return SyntheticPointerSnapshot(
            location: event.location,
            mouseMovedCount: CGEventSource.counterForEventType(
                .combinedSessionState,
                eventType: .mouseMoved
            ),
            leftDownCount: CGEventSource.counterForEventType(
                .combinedSessionState,
                eventType: .leftMouseDown
            ),
            rightDownCount: CGEventSource.counterForEventType(
                .combinedSessionState,
                eventType: .rightMouseDown
            ),
            otherDownCount: CGEventSource.counterForEventType(
                .combinedSessionState,
                eventType: .otherMouseDown
            )
        )
    }

    func warp(to point: CGPoint) -> Bool {
        CGWarpMouseCursorPosition(point) == .success
    }

    func restore(_ snapshot: SyntheticPointerSnapshot) {
        _ = CGWarpMouseCursorPosition(snapshot.location)
    }
}

// MARK: - Events

protocol SyntheticRightClickEventMaking {
    func makeEvent(type: CGEventType, point: CGPoint) -> CGEvent?
    func post(_ event: CGEvent, at tap: CGEventTapLocation)
}

struct CGEventSyntheticEventMaker: SyntheticRightClickEventMaking {
    func makeEvent(type: CGEventType, point: CGPoint) -> CGEvent? {
        guard let event = CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: .right
        ) else { return nil }
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        return event
    }

    func post(_ event: CGEvent, at tap: CGEventTapLocation) {
        event.post(tap: tap)
    }
}

// MARK: - Plan and result

enum FoldedPanelSyntheticValidation: Equatable {
    case valid
    case invalid(code: String, message: String)
}

/// Thread-safe mirror of the live opt-in setting.
///
/// The sender runs on a detached task and must read the setting at the claim
/// instant. `SettingsStore` is main-actor/Combine state, so reading it from
/// that task would be a data race; the coordinator mirrors every change here
/// instead. The value is the live setting, not a per-request snapshot: a
/// request that captured `true` at start still reads `false` after the user
/// turns the relay off.
final class SyntheticRightClickAuthorization: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled = false

    var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return enabled
    }

    func set(_ newValue: Bool) {
        lock.lock()
        enabled = newValue
        lock.unlock()
    }
}

/// One immutable synthetic send plan. `finalValidation` runs only after the
/// pointer warp stabilized, immediately before the claim; it performs the last
/// live frame/distance, nearest-candidate, window and AX hit checks.
struct FoldedPanelSyntheticPlan {
    let token: UUID
    let clickPoint: CGPoint
    let lifecycle: AXDispatchLifecycle
    let finalValidation: () -> FoldedPanelSyntheticValidation
    /// Read at the claim instant, after all AX validation. It must reflect the
    /// live setting; a snapshot taken when the request started is not enough.
    let isStillAuthorized: () -> Bool
}

enum FoldedPanelSyntheticResult: Equatable {
    case notSent(code: String, message: String)
    /// Down and up were posted once; the barrier is claimed. The caller must
    /// install the hold and then settle the gate.
    case claimedSent
}

protocol FoldedPanelSyntheticSending {
    func send(_ plan: FoldedPanelSyntheticPlan) -> FoldedPanelSyntheticResult
}

// MARK: - One-shot sender

/// The panel-only synthetic right-click sender. It is deliberately not the
/// icon mover's retry loop: one claim, one down, one paired up, no retry and no
/// transport switch.
final class FoldedPanelSyntheticSender: FoldedPanelSyntheticSending {
    var preflight: () -> Bool = { CGPreflightPostEventAccess() }
    var inputState: () -> SyntheticInputState = { SystemSyntheticInputProbe.read() }
    var events: SyntheticRightClickEventMaking = CGEventSyntheticEventMaker()
    var pointer: SyntheticPointerControlling = SystemSyntheticPointerController()
    /// Bounded stabilization after the warp. Injectable so tests do not sleep.
    var stabilize: () -> Void = { Thread.sleep(forTimeInterval: 0.01) }

    func send(_ plan: FoldedPanelSyntheticPlan) -> FoldedPanelSyntheticResult {
        guard plan.lifecycle.barrier.isValidating(plan.token) else {
            return .notSent(code: "cancelled", message: FoldedPanelActionCopy.syntheticGateFailure("cancelled"))
        }
        // The pointer defer below must run before another action can begin.
        // Once we attempt the claim, only the claim's owner may settle it.
        var validating = true
        defer {
            if validating { plan.lifecycle.rejectClaim(plan.token) }
        }
        func refuse(_ code: String) -> FoldedPanelSyntheticResult {
            .notSent(code: code, message: FoldedPanelActionCopy.syntheticGateFailure(code))
        }

        guard plan.isStillAuthorized() else {
            return refuse("syntheticDisabled")
        }
        guard preflight() else { return refuse("eventAccessDenied") }
        guard inputState().isSafe else { return refuse("inputActive") }

        // One adapter owns both halves, including if the first post re-enters.
        let events = self.events
        guard let down = events.makeEvent(type: .rightMouseDown, point: plan.clickPoint),
              let up = events.makeEvent(type: .rightMouseUp, point: plan.clickPoint) else {
            return refuse("eventCreationFailed")
        }

        let pointer = self.pointer
        guard let saved = pointer.snapshot() else { return refuse("pointerUnreadable") }
        guard plan.isStillAuthorized() else { return refuse("syntheticDisabled") }
        guard plan.lifecycle.barrier.isValidating(plan.token) else { return refuse("cancelled") }
        guard pointer.warp(to: plan.clickPoint) else { return refuse("pointerWarpFailed") }
        stabilize()

        // The cursor must still be exactly where the warp put it. If anything
        // moved it, stop without posting and without fighting the user.
        guard let afterWarp = pointer.snapshot(),
              SyntheticClickGeometry.distance(afterWarp.location, plan.clickPoint)
                <= SyntheticClaimRecheck.pointerTolerance else {
            return refuse("pointerMovedDuringWarp")
        }
        defer {
            if SyntheticPointerRestorePolicy.shouldRestore(
                saved: saved, current: pointer.snapshot(), expected: plan.clickPoint
            ) {
                pointer.restore(saved)
            }
        }
        guard inputState().isSafe else { return refuse("inputActive") }

        // Final TOCTOU block: live frame/drift, topology, nearest candidate and
        // the system-wide AX hit chain. Still no claim and no event.
        switch plan.finalValidation() {
        case .valid:
            break
        case .invalid(let code, let message):
            return .notSent(code: code, message: message)
        }

        // The final validation above performs several AX reads, during which
        // the user can move the pointer or press a button. Re-read both facts
        // immediately before the claim; any doubt restores the pointer (when
        // the existing policy proves that safe) and refuses.
        guard plan.isStillAuthorized() else { return refuse("syntheticDisabled") }
        guard preflight() else { return refuse("eventAccessDenied") }
        guard let atClaim = pointer.snapshot() else { return refuse("pointerUnreadable") }
        switch SyntheticClaimRecheck.evaluate(
            clickPoint: plan.clickPoint,
            pointerLocation: atClaim.location,
            inputState: inputState()
        ) {
        case .allowed:
            break
        case .refused(let code):
            return refuse(code)
        }

        // The one claim. After this line the gate stays claimed until the main
        // actor records the hold. Re-read the live setting immediately before
        // it: a request that started while the relay was enabled must not send
        // after the user turned it off.
        guard plan.isStillAuthorized() else { return refuse("syntheticDisabled") }
        validating = false
        guard plan.lifecycle.barrier.claim(plan.token) else { return refuse("cancelled") }

        // Synchronous, nonthrowing pair. No cancellation or fallback between posts.
        events.post(down, at: .cgSessionEventTap)
        events.post(up, at: .cgSessionEventTap)
        return .claimedSent
    }
}
