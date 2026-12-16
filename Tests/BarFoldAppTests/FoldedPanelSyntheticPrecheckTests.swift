import AppKit
import ApplicationServices
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The synthetic prechecks are pure and fail closed. These tests never touch a
/// real target: geometry, hit chains and the decision gate are value types, and
/// the service test injects the menu-state adapter.
@MainActor
final class FoldedPanelSyntheticPrecheckTests: XCTestCase {
    func testUnreadableMenuStateRefusesSyntheticSend() {
        let harness = PanelSendHarness()
        harness.service.menuState = { .unknown }
        let execution = harness.service.send(
            harness.target,
            token: harness.token,
            syntheticRightClickEnabled: true
        )

        guard case .notSent(let code, _) = execution.outcome else {
            return XCTFail("an unreadable menu state must refuse, got \(execution.outcome)")
        }
        XCTAssertEqual(code, "menuStateUnknown")
        XCTAssertFalse(execution.barrierClaimed)
        XCTAssertEqual(harness.sender.callCount, 0)
        XCTAssertEqual(harness.sender.preflights, 0)
        XCTAssertEqual(harness.barrier.foldDecision(), .allowed)
    }

    func testTargetDriftOverTwoPointsRefuses() {
        let reference = CGPoint(x: 1200, y: 12)
        // Exactly two points of center drift is the inclusive boundary.
        XCTAssertTrue(SyntheticClickGeometry.isWithinDrift(
            referenceCenter: reference,
            liveFrame: CGRect(x: 1190, y: 0, width: 24, height: 24)
        ))
        // 2.01 pt refuses.
        XCTAssertFalse(SyntheticClickGeometry.isWithinDrift(
            referenceCenter: reference,
            liveFrame: CGRect(x: 1190.01, y: 0, width: 24, height: 24)
        ))
        // Comparing one read with itself proves nothing; the API takes the
        // reference center and an independently read live frame.
        XCTAssertTrue(SyntheticClickGeometry.isWithinDrift(
            referenceCenter: reference,
            liveFrame: CGRect(x: 1188, y: 0, width: 24, height: 24)
        ))
    }

    func testNearestCandidateTieRefuses() {
        let point = CGPoint(x: 100, y: 10)
        XCTAssertTrue(SyntheticClickGeometry.isUniqueNearest(
            clickPoint: point,
            candidateCenters: [CGPoint(x: 100, y: 10), CGPoint(x: 200, y: 10)],
            targetIndex: 0
        ))
        // An exact tie must refuse even if the target is the first candidate.
        XCTAssertFalse(SyntheticClickGeometry.isUniqueNearest(
            clickPoint: point,
            candidateCenters: [CGPoint(x: 100, y: 10), CGPoint(x: 100, y: 10)],
            targetIndex: 0
        ))
        // Unreadable/empty candidate sets refuse.
        XCTAssertFalse(SyntheticClickGeometry.isUniqueNearest(
            clickPoint: point,
            candidateCenters: [],
            targetIndex: 0
        ))
        XCTAssertFalse(SyntheticClickGeometry.isUniqueNearest(
            clickPoint: point,
            candidateCenters: [point],
            targetIndex: 1
        ))
    }

    func testHitChildWithTargetAncestorAccepted() {
        XCTAssertEqual(
            SyntheticHitPolicy.evaluate(hit: .other, ancestors: [.other, .target]),
            .accepted(depth: 2)
        )
        XCTAssertEqual(
            SyntheticHitPolicy.evaluate(hit: .target, ancestors: []),
            .accepted(depth: 0)
        )
    }

    func testHitContainerContainingTargetRefused() {
        // A wide menu bar container can contain the target in its subtree, but
        // the hit element is not the target and the target is not its parent.
        XCTAssertEqual(
            SyntheticHitPolicy.evaluate(hit: .other, ancestors: [.other, .other]),
            .refused(code: "hitNoTargetAncestor")
        )
        // An unreadable parent before the target refuses.
        XCTAssertEqual(
            SyntheticHitPolicy.evaluate(hit: .other, ancestors: [.unreadable, .target]),
            .refused(code: "hitAncestorUnreadable")
        )
        // More than 16 parent steps refuses.
        var tooDeep: [SyntheticHitRelation] = Array(repeating: .other, count: 16)
        tooDeep.append(.target)
        XCTAssertEqual(
            SyntheticHitPolicy.evaluate(hit: .other, ancestors: tooDeep),
            .refused(code: "hitDepthExceeded")
        )
    }

    func testTopologyIdentityOrHiddenMembershipChangedRefuses() {
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(
                topologySame: false,
                windowRouteProven: true
            )),
            .refuse(code: "topologyChanged")
        )
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(
                processSame: false,
                windowRouteProven: true
            )),
            .refuse(code: "processChanged")
        )
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(
                hiddenMembershipProven: false,
                windowRouteProven: true
            )),
            .refuse(code: "hiddenMembershipUnproven")
        )
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(
                anchorUnchanged: false,
                windowRouteProven: true
            )),
            .refuse(code: "targetReplaced")
        )
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(
                targetAndSeparatorSameBand: false,
                windowRouteProven: true
            )),
            .refuse(code: "targetBandChanged")
        )
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(
                menuState: .unknown,
                windowRouteProven: true
            )),
            .refuse(code: "menuStateUnknown")
        )
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(
                inputState: .unknown,
                windowRouteProven: true
            )),
            .refuse(code: "inputActive")
        )
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(
                originIsPhysicalRightClick: false,
                windowRouteProven: true
            )),
            .refuse(code: "syntheticRequiresPhysicalRightClick")
        )
        // AXShowMenu still wins before the synthetic route check.
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(advertisesShowMenu: true)),
            .axShowMenu
        )
        // Missing hit evidence must never opt into a position relay by default.
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts()),
            .refuse(code: "windowRouteUnverified")
        )
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(
                eventAccessTrusted: false,
                windowRouteProven: true
            )),
            .refuse(code: "eventAccessDenied")
        )
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(windowRouteProven: true)),
            .syntheticRightClick
        )
    }

    func testTargetDisplayNotPanelDisplayDeterminesPoint() {
        // The built-in notched display is display 1; the real menu bar and the
        // target are on display 2. The click point comes from the target's
        // live AX frame in global coordinates, never from the panel display.
        let panelDisplay = CGRect(x: 0, y: 0, width: 1470, height: 900)
        let targetFrame = CGRect(x: 1920, y: 0, width: 24, height: 24)
        let point = SyntheticClickGeometry.center(of: targetFrame)
        XCTAssertEqual(point, CGPoint(x: 1932, y: 12))
        XCTAssertGreaterThan(point.x, panelDisplay.maxX)
        XCTAssertNotEqual(point, SyntheticClickGeometry.center(of: panelDisplay))
    }
}
