import CoreGraphics
import Foundation

// MARK: - Menu presence

/// Three-state menu presence. An unreadable window list is `.unknown`, never
/// `.closed`; every safety gate refuses on `.unknown`.
public enum MenuBarMenuState: Sendable, Equatable {
    case closed
    case open
    case unknown
}

// MARK: - Input state

/// The part of the physical input state the synthetic sender can prove with
/// public Quartz queries. It deliberately does not claim to know every key on
/// the keyboard: only mouse buttons and the modifier set are observable in a
/// way that can be checked without installing an event tap.
public struct SyntheticInputState: Sendable, Equatable {
    /// False when the query itself could not be read; the send must refuse.
    public var readable: Bool
    /// Any left/right/center mouse button currently down.
    public var mouseButtonDown: Bool
    /// Shift, Control, Option, Command or Fn currently down.
    public var modifierKeyDown: Bool

    public init(readable: Bool, mouseButtonDown: Bool, modifierKeyDown: Bool) {
        self.readable = readable
        self.mouseButtonDown = mouseButtonDown
        self.modifierKeyDown = modifierKeyDown
    }

    public static let clear = SyntheticInputState(
        readable: true,
        mouseButtonDown: false,
        modifierKeyDown: false
    )

    /// An unreadable query is never safe: it is "unknown", not "clear".
    public static let unknown = SyntheticInputState(
        readable: false,
        mouseButtonDown: false,
        modifierKeyDown: false
    )

    public var isSafe: Bool {
        readable && !mouseButtonDown && !modifierKeyDown
    }
}

// MARK: - Send gate

/// Everything the synthetic right-click gate can prove before any event is
/// created. The gate is pure and fail-closed: the first unmet fact refuses.
public struct SyntheticSendFacts: Sendable, Equatable {
    public var menuState: MenuBarMenuState
    public var eventAccessTrusted: Bool
    public var inputState: SyntheticInputState
    public var processSame: Bool
    public var hiddenMembershipProven: Bool
    public var anchorUnchanged: Bool
    public var stableResolutionAgrees: Bool
    public var topologySame: Bool
    public var targetAndSeparatorSameBand: Bool
    public var frameInBandOnScreen: Bool
    public var underNotch: Bool
    public var otherHandoffActive: Bool
    public var surfaceHoldPending: Bool
    public var tokenValid: Bool
    public var originIsPhysicalRightClick: Bool
    public var advertisedActionsReadable: Bool
    public var advertisesShowMenu: Bool
    /// The current frontmost mouse hit and the system-wide AX hit agree with
    /// the resolved position. This does not bind a future session event.
    public var windowRouteProven: Bool

    public init(
        menuState: MenuBarMenuState = .closed,
        eventAccessTrusted: Bool = true,
        inputState: SyntheticInputState = .clear,
        processSame: Bool = true,
        hiddenMembershipProven: Bool = true,
        anchorUnchanged: Bool = true,
        stableResolutionAgrees: Bool = true,
        topologySame: Bool = true,
        targetAndSeparatorSameBand: Bool = true,
        frameInBandOnScreen: Bool = true,
        underNotch: Bool = false,
        otherHandoffActive: Bool = false,
        surfaceHoldPending: Bool = false,
        tokenValid: Bool = true,
        originIsPhysicalRightClick: Bool = true,
        advertisedActionsReadable: Bool = true,
        advertisesShowMenu: Bool = false,
        windowRouteProven: Bool = false
    ) {
        self.menuState = menuState
        self.eventAccessTrusted = eventAccessTrusted
        self.inputState = inputState
        self.processSame = processSame
        self.hiddenMembershipProven = hiddenMembershipProven
        self.anchorUnchanged = anchorUnchanged
        self.stableResolutionAgrees = stableResolutionAgrees
        self.topologySame = topologySame
        self.targetAndSeparatorSameBand = targetAndSeparatorSameBand
        self.frameInBandOnScreen = frameInBandOnScreen
        self.underNotch = underNotch
        self.otherHandoffActive = otherHandoffActive
        self.surfaceHoldPending = surfaceHoldPending
        self.tokenValid = tokenValid
        self.originIsPhysicalRightClick = originIsPhysicalRightClick
        self.advertisedActionsReadable = advertisedActionsReadable
        self.advertisesShowMenu = advertisesShowMenu
        self.windowRouteProven = windowRouteProven
    }
}

public enum SyntheticSendDecision: Sendable, Equatable {
    /// The target advertises AXShowMenu; the AX transport is the only choice.
    case axShowMenu
    /// Every precondition is proven; one paired right click may be posted.
    case syntheticRightClick
    /// Nothing was sent. The code is stable and safe for diagnostics.
    case refuse(code: String)
}

/// The one decision tree from the design. It never probes with AXPress and
/// never switches transport after a failure.
public enum SyntheticSendGate {
    public static func decide(_ facts: SyntheticSendFacts) -> SyntheticSendDecision {
        guard facts.tokenValid else { return .refuse(code: "tokenInvalid") }
        guard !facts.otherHandoffActive else { return .refuse(code: "handoffPending") }
        guard !facts.surfaceHoldPending else { return .refuse(code: "surfaceHoldPending") }
        guard facts.advertisedActionsReadable else { return .refuse(code: "targetUnreadable") }
        if facts.advertisesShowMenu { return .axShowMenu }
        // Measured occlusion keeps its precise refusal before a hit is read.
        guard !facts.underNotch else { return .refuse(code: "targetUnderNotch") }
        guard facts.originIsPhysicalRightClick else {
            return .refuse(code: "syntheticRequiresPhysicalRightClick")
        }
        switch facts.menuState {
        case .closed:
            break
        case .open:
            return .refuse(code: "menuOpen")
        case .unknown:
            return .refuse(code: "menuStateUnknown")
        }
        // Unknown or changed window hit: no preflight, pointer or event work.
        guard facts.windowRouteProven else {
            return .refuse(code: "windowRouteUnverified")
        }
        guard facts.eventAccessTrusted else { return .refuse(code: "eventAccessDenied") }
        guard facts.inputState.isSafe else { return .refuse(code: "inputActive") }
        guard facts.processSame else { return .refuse(code: "processChanged") }
        guard facts.hiddenMembershipProven else {
            return .refuse(code: "hiddenMembershipUnproven")
        }
        guard facts.anchorUnchanged else { return .refuse(code: "targetReplaced") }
        guard facts.stableResolutionAgrees else { return .refuse(code: "identityUnstable") }
        guard facts.topologySame else { return .refuse(code: "topologyChanged") }
        guard facts.targetAndSeparatorSameBand else {
            return .refuse(code: "targetBandChanged")
        }
        guard facts.frameInBandOnScreen else { return .refuse(code: "targetMoved") }
        return .syntheticRightClick
    }
}

// MARK: - Click geometry

public enum SyntheticClickGeometry {
    /// Maximum allowed Euclidean distance between the stable reference center
    /// and the final live AX center.
    public static let maximumCenterDrift: CGFloat = 2

    public static func center(of frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    public static func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }

    /// Compares two independent reads. Never compare one read with itself:
    /// that distance is always zero and proves nothing.
    public static func isWithinDrift(
        referenceCenter: CGPoint,
        liveFrame: CGRect,
        tolerance: CGFloat = maximumCenterDrift
    ) -> Bool {
        let live = center(of: liveFrame)
        guard referenceCenter.x.isFinite, referenceCenter.y.isFinite,
              live.x.isFinite, live.y.isFinite else { return false }
        return distance(referenceCenter, live) <= tolerance
    }

    /// The target must be the unique nearest candidate, even when there is
    /// only one. An equal distance refuses instead of picking by index.
    public static func isUniqueNearest(
        clickPoint: CGPoint,
        candidateCenters: [CGPoint],
        targetIndex: Int
    ) -> Bool {
        guard !candidateCenters.isEmpty,
              candidateCenters.indices.contains(targetIndex),
              clickPoint.x.isFinite, clickPoint.y.isFinite else { return false }
        guard candidateCenters.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
            return false
        }
        let targetDistance = distance(clickPoint, candidateCenters[targetIndex])
        for (index, center) in candidateCenters.enumerated() where index != targetIndex {
            let other = distance(clickPoint, center)
            guard targetDistance < other else { return false }
        }
        return true
    }
}

// MARK: - Hit testing

/// One step of the public AX hit chain. The adapter fills these from
/// `AXUIElementCopyElementAtPosition` and `AXParent`; tests use them directly.
public enum SyntheticHitRelation: Sendable, Equatable {
    case target
    case other
    case unreadable
}

public enum SyntheticHitVerdict: Sendable, Equatable {
    case accepted(depth: Int)
    case refused(code: String)
}

public enum SyntheticHitPolicy {
    /// A hit element is depth 0; its parent is depth 1. The target may be the
    /// hit element itself or an ancestor within this many parent steps.
    public static let maximumAncestorDepth = 16

    /// The hit element must be the target, or the target must appear on its
    /// parent chain. A container that merely contains the target in its
    /// subtree is refused: a wide menu bar container does not prove a hit.
    public static func evaluate(
        hit: SyntheticHitRelation,
        ancestors: [SyntheticHitRelation],
        maxDepth: Int = maximumAncestorDepth
    ) -> SyntheticHitVerdict {
        switch hit {
        case .target:
            return .accepted(depth: 0)
        case .unreadable:
            return .refused(code: "hitUnreadable")
        case .other:
            break
        }
        guard !ancestors.isEmpty else { return .refused(code: "hitNotTarget") }
        for (index, relation) in ancestors.enumerated() {
            let depth = index + 1
            guard depth <= maxDepth else {
                return .refused(code: "hitDepthExceeded")
            }
            switch relation {
            case .target:
                return .accepted(depth: depth)
            case .unreadable:
                // A missing parent before the target proves nothing; never
                // treat the rest of the chain as a match.
                return .refused(code: "hitAncestorUnreadable")
            case .other:
                continue
            }
        }
        return .refused(code: "hitNoTargetAncestor")
    }
}

// MARK: - Claim-time recheck

public enum SyntheticClaimRecheckResult: Sendable, Equatable {
    case allowed
    case refused(code: String)
}

/// The last input/pointer read between `finalValidation` and the claim.
///
/// `finalValidation` performs several process, frame, candidate and AX hit
/// reads. The user can move the pointer or press a button during that window,
/// so the same facts are re-read immediately before the claim. Pure so every
/// branch is testable without a real desktop.
public enum SyntheticClaimRecheck {
    public static let pointerTolerance: CGFloat = 0.5

    public static func evaluate(
        clickPoint: CGPoint,
        pointerLocation: CGPoint?,
        inputState: SyntheticInputState,
        pointerTolerance: CGFloat = SyntheticClaimRecheck.pointerTolerance
    ) -> SyntheticClaimRecheckResult {
        guard inputState.readable else { return .refused(code: "inputUnreadable") }
        guard let pointerLocation,
              clickPoint.x.isFinite, clickPoint.y.isFinite,
              pointerLocation.x.isFinite, pointerLocation.y.isFinite else {
            return .refused(code: "pointerUnreadable")
        }
        guard SyntheticClickGeometry.distance(pointerLocation, clickPoint) <= pointerTolerance else {
            return .refused(code: "pointerMovedBeforeClaim")
        }
        guard !inputState.mouseButtonDown, !inputState.modifierKeyDown else {
            return .refused(code: "inputActive")
        }
        return .allowed
    }
}

// MARK: - Bounded AX reads

/// One AX read after the pointer warp must not hold the exposure window open.
/// The values match the existing read budget used by frame and role reads.
public enum SyntheticAXReadBudget {
    public static let messagingTimeout: Float = 0.2
    /// Upper bound on parent reads in one hit chain. Plus the one hit read,
    /// this is the fixed number of AX calls a claim-time hit test can make.
    public static let maximumParentReads: Int = SyntheticHitPolicy.maximumAncestorDepth
}

/// The parent-chain walk of `SyntheticHitPolicy`, separated from the AX adapter
/// so the read bound is testable with plain values and a virtual clock.
public enum SyntheticHitChainWalk {
    public static func walk<Element>(
        hit: Element,
        target: Element,
        matches: (Element, Element) -> Bool,
        parent: (Element) -> Element?,
        maxParentReads: Int = SyntheticAXReadBudget.maximumParentReads
    ) -> (hit: SyntheticHitRelation, ancestors: [SyntheticHitRelation], readCount: Int) {
        if matches(hit, target) {
            return (.target, [], 0)
        }
        var ancestors: [SyntheticHitRelation] = []
        var current = hit
        var visited: [Element] = [hit]
        var reads = 0
        for _ in 0..<max(0, maxParentReads) {
            reads += 1
            guard let next = parent(current) else {
                // A missing parent before the target proves nothing.
                ancestors.append(.unreadable)
                return (.other, ancestors, reads)
            }
            if visited.contains(where: { matches($0, next) }) {
                // A cycle is unprovable, not a match.
                ancestors.append(.unreadable)
                return (.other, ancestors, reads)
            }
            visited.append(next)
            if matches(next, target) {
                ancestors.append(.target)
                return (.other, ancestors, reads)
            }
            ancestors.append(.other)
            current = next
        }
        return (.other, ancestors, reads)
    }
}

// MARK: - Pointer restoration
/// Public pointer/event counters saved before the warp. Session counters
/// cannot identify the source of a press. Never discount a change on the
/// assumption that it came from our own event.
public struct SyntheticPointerSnapshot: Sendable, Equatable {
    public var location: CGPoint
    public var mouseMovedCount: UInt32
    public var leftDownCount: UInt32
    public var rightDownCount: UInt32
    public var otherDownCount: UInt32

    public init(
        location: CGPoint,
        mouseMovedCount: UInt32,
        leftDownCount: UInt32,
        rightDownCount: UInt32,
        otherDownCount: UInt32
    ) {
        self.location = location
        self.mouseMovedCount = mouseMovedCount
        self.leftDownCount = leftDownCount
        self.rightDownCount = rightDownCount
        self.otherDownCount = otherDownCount
    }
}

public enum SyntheticPointerRestorePolicy {
    /// Restore only when the cursor is still exactly where the warp put it and
    /// no user mouse event happened meanwhile. Any doubt leaves the cursor
    /// where it is; it never fights the user for the pointer.
    public static func shouldRestore(
        saved: SyntheticPointerSnapshot,
        current: SyntheticPointerSnapshot?,
        expected: CGPoint,
        locationTolerance: CGFloat = 0.5
    ) -> Bool {
        guard let current else { return false }
        guard SyntheticClickGeometry.distance(current.location, expected) <= locationTolerance else {
            return false
        }
        return current.mouseMovedCount == saved.mouseMovedCount
            && current.leftDownCount == saved.leftDownCount
            && current.rightDownCount == saved.rightDownCount
            && current.otherDownCount == saved.otherDownCount
    }
}
