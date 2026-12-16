import AppKit
import ApplicationServices
import BarFoldProtocol
import XCTest
@testable import BarFold

/// Observation evidence must stay honest: an unreadable child is never a
/// closed menu, a window-list failure is unknown rather than empty, and a new
/// window can only ever be a candidate.
@MainActor
final class FoldedPanelSurfaceEvidenceTests: XCTestCase {
    func testUnreadableRoleNeverConfirmsClosed() {
        XCTAssertEqual(
            FoldedPanelMenuChildrenClassifier.classify(
                childrenReadable: true,
                roles: [kAXMenuItemRole as String, nil]
            ),
            .unreadable
        )
        XCTAssertEqual(
            FoldedPanelMenuChildrenClassifier.classify(
                childrenReadable: false,
                roles: []
            ),
            .unreadable
        )
        XCTAssertEqual(
            FoldedPanelMenuChildrenClassifier.classify(
                childrenReadable: true,
                roles: []
            ),
            .readable(hasMenu: false)
        )
        XCTAssertEqual(
            FoldedPanelMenuChildrenClassifier.classify(
                childrenReadable: true,
                roles: [kAXMenuRole as String]
            ),
            .readable(hasMenu: true)
        )
    }

    func testReadableEmptyAtDeadlineReportsNoRelation() {
        XCTAssertEqual(
            FoldedPanelSurfaceDeadline.unavailableReason(
                baselineReason: nil,
                lastReadable: true,
                observedLinkedOpen: false
            ),
            .noRelation
        )
    }

    func testUnreadableAtDeadlineIsNotNoRelation() {
        XCTAssertEqual(
            FoldedPanelSurfaceDeadline.unavailableReason(
                baselineReason: nil,
                lastReadable: false,
                observedLinkedOpen: false
            ),
            .targetChildrenUnreadable
        )
        // A later unreadable sample must not be replaced by an older readable
        // baseline reason.
        XCTAssertEqual(
            FoldedPanelSurfaceDeadline.unavailableReason(
                baselineReason: nil,
                lastReadable: true,
                observedLinkedOpen: false
            ),
            .noRelation
        )
        // Losing accessibility is its own reason, not "no relation".
        XCTAssertEqual(
            FoldedPanelSurfaceDeadline.unavailableReason(
                baselineReason: .accessibilityUnavailable,
                lastReadable: nil,
                observedLinkedOpen: false
            ),
            .accessibilityUnavailable
        )
    }

    func testWindowListFailureIsUnknownNotEmpty() {
        XCTAssertEqual(
            SurfaceWindowEvidencePolicy.evaluate(baseline: nil, current: snapshot(visible: [1])),
            .unknown
        )
        XCTAssertEqual(
            SurfaceWindowEvidencePolicy.evaluate(baseline: snapshot(visible: [1]), current: nil),
            .unknown
        )
        XCTAssertEqual(
            SurfaceWindowEvidencePolicy.evaluate(
                baseline: snapshot(pid: 10, visible: [1]),
                current: snapshot(pid: 11, visible: [1])
            ),
            .unknown
        )
    }

    func testNewTargetWindowIsCandidateNeverConfirmed() {
        XCTAssertEqual(
            SurfaceWindowEvidencePolicy.evaluate(
                baseline: snapshot(visible: [1], menus: [9]),
                current: snapshot(visible: [1, 2], menus: [9])
            ),
            .candidateSameProcess
        )
        XCTAssertEqual(
            SurfaceWindowEvidencePolicy.evaluate(
                baseline: snapshot(visible: [1], menus: [9]),
                current: snapshot(visible: [1], menus: [9, 10])
            ),
            .candidateOtherProcess
        )
    }

    func testOtherProcessMenuWindowDoesNotClaimTargetAttribution() {
        let evidence = SurfaceWindowEvidencePolicy.evaluate(
            baseline: snapshot(visible: [1], menus: [9]),
            current: snapshot(visible: [1], menus: [9, 10])
        )
        XCTAssertEqual(evidence, .candidateOtherProcess)
        XCTAssertTrue(evidence.isCandidate)

        let message = FoldedPanelSurfaceCopy.syntheticUnattributedMenuWindow(
            displayName: "DELL"
        )
        XCTAssertTrue(message.contains("DELL"))
        XCTAssertFalse(
            message.contains("目标进程"),
            "an unattributed menu window must not be described as the target's"
        )
        XCTAssertFalse(message.lowercased().contains("target process"))
        XCTAssertTrue(message.contains("无法确认") || message.lowercased().contains("cannot be confirmed"))
    }

    func testSameProcessCandidateNamesTarget() {
        let evidence = SurfaceWindowEvidencePolicy.evaluate(
            baseline: snapshot(visible: [1], menus: [9]),
            current: snapshot(visible: [1, 2], menus: [9])
        )
        XCTAssertEqual(evidence, .candidateSameProcess)
        XCTAssertTrue(evidence.isCandidate)

        let message = FoldedPanelSurfaceCopy.syntheticCandidateWindow(displayName: "DELL")
        XCTAssertTrue(
            message.contains("目标进程") || message.lowercased().contains("target process"),
            "a same-process candidate may say the target process gained a window"
        )
    }

    func testUnrelatedOrReusedBaselineWindowIsNotCandidate() {
        // Visible ids only include the target PID's windows, so another app's
        // new window is not part of this comparison.
        XCTAssertEqual(
            SurfaceWindowEvidencePolicy.evaluate(
                baseline: snapshot(visible: [1], menus: [9]),
                current: snapshot(visible: [1], menus: [9])
            ),
            .none
        )
    }

    func testCrossDisplayGuidanceNamesRealMenuBarWithoutClaimingSuccess() {
        let message = FoldedPanelSurfaceCopy.crossDisplay(
            targetName: "DELL",
            targetDisplayID: 2,
            separatorName: "Built-in",
            separatorDisplayID: 1
        )
        XCTAssertTrue(mentionsMenuBar(message))
        XCTAssertTrue(message.contains("DELL"))
        XCTAssertFalse(claimsMenuOpened(message))

        XCTAssertTrue(mentionsMenuBar(FoldedPanelSurfaceCopy.candidate))
        XCTAssertFalse(claimsMenuOpened(FoldedPanelSurfaceCopy.candidate))
        XCTAssertFalse(claimsMenuOpened(FoldedPanelSurfaceCopy.unconfirmed))
        XCTAssertTrue(
            FoldedPanelSurfaceCopy.unconfirmed.contains("不会自动重发")
                || FoldedPanelSurfaceCopy.unconfirmed.lowercased().contains("not resent automatically")
        )
    }

    private func mentionsMenuBar(_ text: String) -> Bool {
        text.contains("菜单栏") || text.lowercased().contains("menu bar")
    }

    private func claimsMenuOpened(_ text: String) -> Bool {
        let lower = text.lowercased()
        return text.contains("菜单已打开")
            || lower.contains("menu opened")
            || lower.contains("menu is open")
    }

    func testSurfaceReadBudgetIsWidenedButBounded() {
        XCTAssertGreaterThanOrEqual(AXMenuSurfaceObserver.surfaceMessagingTimeout, 0.6)
        XCTAssertLessThanOrEqual(AXMenuSurfaceObserver.surfaceMessagingTimeout, 0.8)
        XCTAssertGreaterThan(AXMenuSurfaceObserver.roleMessagingTimeout, 0)
        XCTAssertLessThan(AXMenuSurfaceObserver.roleMessagingTimeout, AXMenuSurfaceObserver.surfaceMessagingTimeout)
    }

    private func snapshot(
        pid: Int32 = 100,
        visible: Set<UInt32>,
        menus: Set<UInt32> = []
    ) -> SurfaceWindowSnapshot {
        SurfaceWindowSnapshot(
            targetPID: pid,
            visibleWindowIDs: visible,
            menuWindowIDs: menus
        )
    }
}
