import ApplicationServices
import Foundation
import XCTest
@testable import BarFoldProtocol

final class FoldedPanelFlowTests: XCTestCase {
    // MARK: - Handoff

    func testBrowsingDoesNotExpand() {
        let handoff = NotchPanelHandoff()
        XCTAssertEqual(handoff.phase, .idle)
        XCTAssertFalse(handoff.holdsExpansion)
    }

    func testCancellationBeforeDispatchIsFinal() {
        var handoff = NotchPanelHandoff()
        let id = UUID()
        XCTAssertTrue(handoff.begin(id))
        XCTAssertTrue(handoff.awaitTarget(id, ownsExpansion: true))
        XCTAssertEqual(handoff.finish(id, .cancelled), .fold)
        XCTAssertFalse(handoff.dispatch(id))
        XCTAssertFalse(handoff.confirm(id))
    }

    func testDispatchedTransactionDoesNotAcquireSurfaceWithoutEvidence() {
        var handoff = NotchPanelHandoff()
        let id = UUID()
        XCTAssertTrue(handoff.begin(id))
        XCTAssertTrue(handoff.awaitTarget(id, ownsExpansion: true))
        XCTAssertTrue(handoff.dispatch(id))
        XCTAssertEqual(handoff.phase, .dispatched)
        XCTAssertFalse(handoff.confirm(id))
    }

    func testSafetyEventKeepsExpandedAndDoesNotFold() {
        var handoff = NotchPanelHandoff()
        let id = UUID()
        XCTAssertTrue(handoff.begin(id))
        XCTAssertTrue(handoff.awaitTarget(id, ownsExpansion: true))
        XCTAssertEqual(handoff.finish(id, .safety), .keepExpanded)
        XCTAssertFalse(handoff.holdsExpansion)
    }

    func testAlreadyExpandedTransactionDoesNotAcquireFoldOwnership() {
        var handoff = NotchPanelHandoff()
        let id = UUID()
        XCTAssertTrue(handoff.begin(id))
        XCTAssertTrue(handoff.awaitTarget(id, ownsExpansion: false))
        XCTAssertTrue(handoff.dispatch(id))
        XCTAssertTrue(handoff.linkSurface(id, token: "surface-a"))
        XCTAssertTrue(handoff.confirm(id))
        XCTAssertEqual(handoff.finish(id, .finished), .none)
    }

    func testUserOverrideWinsOverRestoration() {
        var handoff = NotchPanelHandoff()
        let id = UUID()
        XCTAssertTrue(handoff.begin(id))
        XCTAssertTrue(handoff.awaitTarget(id, ownsExpansion: true))
        XCTAssertEqual(handoff.finish(id, .userOverride), .none)
    }

    // MARK: - Screen selection

    func testMenuPrefersPointerScreenThenArrowThenPrimaryThenUnique() {
        XCTAssertEqual(
            FoldedPanelScreenSelection.choose(
                trigger: .menu,
                candidates: .init(notchCount: 2, pointerIndex: 1, arrowIndex: 0, primaryIndex: 0)
            ),
            .menuOrigin(1)
        )
        XCTAssertEqual(
            FoldedPanelScreenSelection.choose(
                trigger: .menu,
                candidates: .init(notchCount: 2, pointerIndex: nil, arrowIndex: 1, primaryIndex: 0)
            ),
            .arrow(1)
        )
        XCTAssertEqual(
            FoldedPanelScreenSelection.choose(
                trigger: .hotkey,
                candidates: .init(notchCount: 2, pointerIndex: nil, arrowIndex: nil, primaryIndex: 0)
            ),
            .primary(0)
        )
        XCTAssertEqual(
            FoldedPanelScreenSelection.choose(
                trigger: .hotkey,
                candidates: .init(notchCount: 1, pointerIndex: nil, arrowIndex: nil, primaryIndex: nil)
            ),
            .unique(0)
        )
        XCTAssertEqual(
            FoldedPanelScreenSelection.choose(
                trigger: .menu,
                candidates: .init(notchCount: 0, pointerIndex: nil, arrowIndex: nil, primaryIndex: nil)
            ),
            .none
        )
    }

    // MARK: - Native observation events

    /// Only a linked open followed by the same token's linked close may
    /// authorize a fold.
    func testOnlyLinkedOpenThenSameTokenCloseAllowsAutoFold() {
        var tracker = NativeSurfaceTracker()
        XCTAssertEqual(tracker.state, .waiting)
        XCTAssertEqual(tracker.receive(.candidate), .waiting)
        XCTAssertEqual(
            tracker.receive(.linkedClosed(token: "surface-a")),
            .waiting,
            "a close without a linked open must not fold"
        )
        XCTAssertEqual(tracker.receive(.linkedOpen(token: "surface-a")), .waiting)
        XCTAssertEqual(
            tracker.receive(.linkedClosed(token: "surface-b")),
            .waiting,
            "another token's close must not fold"
        )
        XCTAssertEqual(
            tracker.receive(.linkedClosed(token: "surface-a")),
            .closed("surface-a")
        )
    }

    func testUnrelatedOrOldTokensCannotOpenOrClose() {
        var tracker = NativeSurfaceTracker()
        XCTAssertEqual(tracker.receive(.linkedClosed(token: "old")), .waiting)
        XCTAssertEqual(tracker.receive(.linkedOpen(token: "surface-a")), .waiting)
        XCTAssertEqual(tracker.state, .open("surface-a"))
        XCTAssertEqual(tracker.receive(.linkedOpen(token: "surface-b")), .waiting)
        XCTAssertEqual(tracker.state, .open("surface-a"))
        XCTAssertEqual(tracker.receive(.linkedClosed(token: "old")), .waiting)
        XCTAssertEqual(tracker.state, .open("surface-a"))
    }

    func testCandidateAndUnavailableDoNotConfirmClosure() {
        var tracker = NativeSurfaceTracker()
        XCTAssertEqual(tracker.receive(.candidate), .waiting)
        XCTAssertEqual(tracker.receive(.unavailable(.targetChildrenUnreadable)), .waiting)
        XCTAssertEqual(tracker.state, .waiting)
        XCTAssertEqual(tracker.receive(.linkedOpen(token: "surface-a")), .waiting)
        XCTAssertEqual(tracker.receive(.candidate), .waiting)
        XCTAssertEqual(tracker.receive(.unavailable(.targetChildrenUnreadable)), .waiting)
        XCTAssertEqual(tracker.state, .open("surface-a"))
    }

    func testTrackerClosesOnlyAfterOpenThenCandidateAndUnavailable() {
        // The production poll order is open → candidate → unreadable → close.
        // The tracker must keep the open token across candidate/unavailable.
        var tracker = NativeSurfaceTracker()
        XCTAssertEqual(tracker.receive(.linkedOpen(token: "surface-a")), .waiting)
        XCTAssertEqual(tracker.receive(.candidate), .waiting)
        XCTAssertEqual(tracker.receive(.unavailable(.targetChildrenUnreadable)), .waiting)
        XCTAssertEqual(tracker.receive(.linkedClosed(token: "surface-a")), .closed("surface-a"))
        XCTAssertEqual(tracker.state, .closed("surface-a"))
    }

    func testObservationMachineRefusesBaselineMenuPresent() {
        var machine = NativeSurfaceObservationMachine()
        XCTAssertEqual(
            machine.start(token: "surface-a", baselineMenuPresent: true),
            .unavailable(.baselineMenuPresent)
        )
        XCTAssertEqual(
            machine.poll(token: "surface-a", menuPresent: false),
            .unavailable(.tokenMismatch)
        )
    }

    func testObservationMachineEmitsCloseAfterCandidateAndUnreadablePoll() {
        var machine = NativeSurfaceObservationMachine()
        XCTAssertEqual(
            machine.start(token: "surface-a", baselineMenuPresent: false),
            .observing(token: "surface-a")
        )
        XCTAssertEqual(
            machine.poll(token: "surface-a", menuPresent: true),
            .linkedOpen(token: "surface-a")
        )
        XCTAssertEqual(machine.poll(token: "surface-a", menuPresent: true), .candidate)
        XCTAssertEqual(
            machine.poll(token: "surface-a", menuPresent: nil),
            .unavailable(.targetChildrenUnreadable)
        )
        // The opened state must survive the unreadable poll.
        XCTAssertEqual(
            machine.poll(token: "surface-a", menuPresent: false),
            .linkedClosed(token: "surface-a")
        )
        XCTAssertEqual(machine.poll(token: "surface-a", menuPresent: false), .candidate)
    }

    func testObservationMachineOldTokenCannotCloseCurrentSurface() {
        var machine = NativeSurfaceObservationMachine()
        _ = machine.start(token: "surface-a", baselineMenuPresent: false)
        XCTAssertEqual(
            machine.poll(token: "surface-a", menuPresent: true),
            .linkedOpen(token: "surface-a")
        )
        XCTAssertEqual(
            machine.poll(token: "surface-b", menuPresent: false),
            .unavailable(.tokenMismatch)
        )
        XCTAssertEqual(
            machine.poll(token: "surface-a", menuPresent: false),
            .linkedClosed(token: "surface-a")
        )
    }

    // MARK: - Two-read snapshot policy

    private func axIdentity(_ pid: Int32) -> FoldedPanelElementIdentity {
        FoldedPanelElementIdentity(AXUIElementCreateApplication(pid))
    }

    private func defaultIdentity(for token: String) -> FoldedPanelElementIdentity {
        switch token {
        case "a": return axIdentity(201)
        case "b": return axIdentity(202)
        default: return axIdentity(203)
        }
    }

    private func candidate(
        _ token: String,
        bundle: String = "com.example.app",
        pid: Int32 = 42,
        launch: Date? = Date(timeIntervalSince1970: 100),
        frame: CGRect = CGRect(x: 100, y: 0, width: 24, height: 24),
        identifier: String = "",
        hidden: Bool = true,
        element: FoldedPanelElementIdentity? = nil
    ) -> FoldedPanelCandidate {
        FoldedPanelCandidate(
            bundleID: bundle,
            pid: pid,
            launchDate: launch,
            frame: frame,
            identifier: identifier,
            element: element ?? defaultIdentity(for: token),
            isHidden: hidden,
            isOnScreen: true
        )
    }

    // MARK: - Two-read outcome policy
    //
    // The strict verdict is gone; `evaluate` is the only production decision.
    // These tests protect the same honesty gates through it.

    func testTimedOutAppScanIsNeverComplete() {
        let read = [candidate("a")]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: read,
                second: read,
                integrity: FoldedPanelScanIntegrity(
                    timedOutApps: 1,
                    failedApps: 0,
                    unreadableItems: 0
                ),
                structurallyComplete: false
            ),
            .completeLimited
        )
    }

    func testUnreadableItemRoleOrFrameIsNeverComplete() {
        let read = [candidate("a")]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: read,
                second: read,
                integrity: FoldedPanelScanIntegrity(
                    timedOutApps: 0,
                    failedApps: 0,
                    unreadableItems: 1
                ),
                structurallyComplete: false
            ),
            .completeLimited
        )
    }

    func testSameElementButMovedOrRegroupedIsRejected() {
        let first = [candidate("a")]
        let moved = [candidate("a", frame: CGRect(x: 120, y: 0, width: 24, height: 24))]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: first,
                second: moved,
                integrity: .complete,
                structurallyComplete: true
            ),
            .unstable
        )
        let visible = [candidate("a", hidden: false)]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: first,
                second: visible,
                integrity: .complete,
                structurallyComplete: true
            ),
            .unstable
        )
    }

    func testRelaunchedProcessIsRejectedEvenWithSameElement() {
        // Process instance changes are fatal even when the AX object token and
        // frame look identical: a relaunched app owns a different element.
        let first = [candidate("a")]
        let relaunched = [candidate("a", launch: Date(timeIntervalSince1970: 200))]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: first,
                second: relaunched,
                integrity: .complete,
                structurallyComplete: true
            ),
            .unstable
        )
    }

    func testUnconfirmedDispatchStillOwnsFoldOnExplicitFinish() {
        var handoff = NotchPanelHandoff()
        let id = UUID()
        XCTAssertTrue(handoff.begin(id))
        XCTAssertTrue(handoff.awaitTarget(id, ownsExpansion: true))
        XCTAssertTrue(handoff.dispatch(id))
        XCTAssertTrue(handoff.deferRestoration(id))
        XCTAssertEqual(handoff.phase, .unconfirmed)
        XCTAssertEqual(handoff.finish(id, .finished), .fold)
    }

    func testSameProcessAXElementIsEqualAcrossReads() {
        // Two independent wrappers for the same process refer to the same AX
        // object and must pass the identity comparison.
        let first = [candidate("a", element: axIdentity(getpid()))]
        let second = [candidate("a", element: axIdentity(getpid()))]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: first,
                second: second,
                integrity: .complete,
                structurallyComplete: true
            ),
            .complete
        )
    }

    func testDuplicateElementTokensAreRejected() {
        let first = [candidate("a"), candidate("a")]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: first,
                second: first,
                integrity: .complete,
                structurallyComplete: true
            ),
            .unstable
        )
    }

    // MARK: - Explainable partial success

    // Two stable reads of real AX elements are trustworthy rows even when some
    // *other* app or item could not be read. The panel must show those rows and
    // say the list is limited, never discard them and never invent clickable
    // rows.
    func testPartialScanKeepsStableRowsAndMarksThemLimited() {
        let rows = [candidate("a")]
        let outcome = FoldedPanelReadPolicy.evaluate(
            first: rows,
            second: rows,
            integrity: FoldedPanelScanIntegrity(failedApps: 1),
            structurallyComplete: false
        )
        XCTAssertEqual(outcome, .completeLimited)
        XCTAssertEqual(outcome.reasonCode, "readLimited")
    }

    func testCleanTwoReadsStayComplete() {
        let rows = [candidate("a"), candidate("b", bundle: "com.example.two", pid: 43)]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: rows,
                second: rows,
                integrity: .complete,
                structurallyComplete: true
            ),
            .complete
        )
    }

    func testTwoEmptyReadsStayUnconfirmedEvenWithAFailedApp() {
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: [],
                second: [],
                integrity: FoldedPanelScanIntegrity(failedApps: 1),
                structurallyComplete: false
            ),
            .emptyUnconfirmed
        )
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: [],
                second: [],
                integrity: .complete,
                structurallyComplete: true
            ),
            .emptyUnconfirmed
        )
    }

    func testDifferentRowCountsAreRejectedAsUnstable() {
        let first = [candidate("a")]
        let second = [candidate("a"), candidate("b", bundle: "com.example.two", pid: 43)]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: first,
                second: second,
                integrity: .complete,
                structurallyComplete: true
            ),
            .unstable
        )
    }

    func testMovedRowIsRejectedAsUnstableEvenWhenIntegrityIsPerfect() {
        let first = [candidate("a")]
        let second = [candidate("a", frame: CGRect(x: 120, y: 0, width: 24, height: 24))]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: first,
                second: second,
                integrity: .complete,
                structurallyComplete: true
            ),
            .unstable
        )
    }

    func testReplacedElementIsRejectedAsIdentityChanged() {
        let first = [candidate("a", element: axIdentity(901))]
        let second = [candidate("a", element: axIdentity(902))]
        XCTAssertEqual(
            FoldedPanelReadPolicy.evaluate(
                first: first,
                second: second,
                integrity: .complete,
                structurallyComplete: true
            ),
            .identityChanged
        )
    }

    func testOutcomeReasonCodesAreStable() {
        XCTAssertNil(FoldedPanelReadOutcome.complete.reasonCode)
        XCTAssertEqual(FoldedPanelReadOutcome.completeLimited.reasonCode, "readLimited")
        XCTAssertEqual(FoldedPanelReadOutcome.emptyUnconfirmed.reasonCode, "readEmptyUnconfirmed")
        XCTAssertEqual(FoldedPanelReadOutcome.unstable.reasonCode, "readUnstable")
        XCTAssertEqual(FoldedPanelReadOutcome.identityChanged.reasonCode, "readIdentityChanged")
    }

    // MARK: - Hidden-group classification

    func testHiddenClassificationUsesTheSeparatorBoundaryNotCrossDisplayRelativeX() {
        // The shelf and the separator live on the external display; the arrow
        // is on the external bar, but an item can be reported on the built-in
        // bar. Its display-relative x (980) is smaller than the arrow's
        // (1550), so a naive relative-x compare would call a visible icon
        // hidden. The separator's own right-edge inset is the real boundary on
        // every mirrored bar.
        let screens = [
            Rect(x: 0, y: 0, width: 1920, height: 1080),
            Rect(x: 1920, y: 188, width: 1470, height: 956),
        ]
        let externalSeparator = CGRect(x: 1549, y: 0, width: 1, height: 30)
        let internalSeparator = CGRect(x: 3021, y: 188, width: 1, height: 33)
        let arrow = CGRect(x: 1550, y: 0, width: 26, height: 30)
        let hiddenOnExternal = CGRect(x: 1500, y: 0, width: 38, height: 30)
        let hiddenOnInternal = CGRect(x: 2900, y: 190, width: 38, height: 30)
        let visibleOnInternal = CGRect(x: 3040, y: 190, width: 38, height: 30)

        XCTAssertTrue(FoldedPanelClassification.isHidden(
            frame: hiddenOnExternal,
            separator: externalSeparator,
            arrow: arrow,
            screens: screens
        ))
        // The external separator frame is the one the read actually sampled;
        // the hidden item is mirrored on the built-in bar. The right-edge inset
        // (1920 - 1550 = 370) maps it to the built-in boundary (3390 - 370).
        XCTAssertTrue(FoldedPanelClassification.isHidden(
            frame: hiddenOnInternal,
            separator: externalSeparator,
            arrow: arrow,
            screens: screens
        ))
        XCTAssertFalse(FoldedPanelClassification.isHidden(
            frame: visibleOnInternal,
            separator: externalSeparator,
            arrow: arrow,
            screens: screens
        ))
        XCTAssertFalse(FoldedPanelClassification.isHidden(
            frame: visibleOnInternal,
            separator: internalSeparator,
            arrow: arrow,
            screens: screens
        ))
        // The old relative-x rule misclassifies both internal items; this
        // assertion documents the bug the boundary rule fixes.
        let relativeItem = MenuBarCoordinates.relativeX(
            Double(hiddenOnInternal.minX), screens: screens
        )
        let relativeArrow = MenuBarCoordinates.relativeX(Double(arrow.minX), screens: screens)
        XCTAssertLessThan(relativeItem, relativeArrow)
    }

    func testHiddenClassificationFallsBackToTheArrowWithoutASeparator() {
        let screens = [Rect(x: 0, y: 0, width: 1920, height: 1080)]
        let arrow = CGRect(x: 1550, y: 0, width: 26, height: 30)
        XCTAssertTrue(FoldedPanelClassification.isHidden(
            frame: CGRect(x: 1200, y: 0, width: 38, height: 30),
            separator: nil,
            arrow: arrow,
            screens: screens
        ))
        XCTAssertFalse(FoldedPanelClassification.isHidden(
            frame: CGRect(x: 1600, y: 0, width: 38, height: 30),
            separator: nil,
            arrow: arrow,
            screens: screens
        ))
    }

    func testHiddenClassificationIsTheSameInCollapsedAndExpandedGeometry() {
        // Collapsed: the separator spans 3856 pt and parks hidden items left of
        // every display. Expanded: it shrinks to its slot and the hidden items
        // return. The boundary rule must classify both layouts identically.
        let screens = [
            Rect(x: 0, y: 0, width: 1920, height: 1080),
            Rect(x: 1920, y: 188, width: 1470, height: 956),
        ]
        let arrow = CGRect(x: 1550, y: 0, width: 26, height: 30)
        let collapsedBoundary = CGRect(x: -2306, y: 0, width: 3856, height: 30)
        let expandedBoundary = CGRect(x: 1549, y: 0, width: 1, height: 30)
        let collapsedHidden = CGRect(x: -2984, y: 0, width: 38, height: 30)
        let expandedHidden = CGRect(x: 1500, y: 0, width: 38, height: 30)
        let visible = CGRect(x: 1575, y: 0, width: 40, height: 30)

        for boundary in [collapsedBoundary, expandedBoundary] {
            XCTAssertTrue(FoldedPanelClassification.isHidden(
                frame: boundary == collapsedBoundary ? collapsedHidden : expandedHidden,
                separator: boundary,
                arrow: arrow,
                screens: screens
            ))
            XCTAssertFalse(FoldedPanelClassification.isHidden(
                frame: visible,
                separator: boundary,
                arrow: arrow,
                screens: screens
            ))
        }
    }

    func testExpandedCoordinatesProveTheOldReadProtocolCannotSeeHiddenRows() {
        // Evidence 4: `collapsed` is not an input to classification. The old
        // protocol expanded first, waited for the expanded layout, then asked
        // which items sat left of the arrow. In the expanded layout the hidden
        // icons sit right of the arrow, so every item is `.visible` and the
        // hidden candidate set is provably empty. This is a pure-logic
        // confirmation of the structural failure, independent of AX timing.
        let screens = [
            Rect(x: 0, y: 0, width: 1920, height: 1080),
            Rect(x: 1920, y: 188, width: 1470, height: 956),
        ]
        let arrow = CGRect(x: 1550, y: 0, width: 26, height: 30)
        let arrowRelative = MenuBarCoordinates.relativeX(Double(arrow.minX), screens: screens)
        let collapsedHiddenX: [Double] = [-2984, -2904, -2578, -2351]
        let expandedHiddenX: [Double] = [1575, 1613, 1653, 1702]

        for x in collapsedHiddenX {
            let relative = MenuBarCoordinates.relativeX(x, screens: screens)
            XCTAssertEqual(
                MenuBarItemIdentity.classify(x: relative, arrowMinX: arrowRelative),
                .hidden,
                "collapsed x=\(x) must be hidden"
            )
        }
        for x in expandedHiddenX {
            let relative = MenuBarCoordinates.relativeX(x, screens: screens)
            XCTAssertEqual(
                MenuBarItemIdentity.classify(x: relative, arrowMinX: arrowRelative),
                .visible,
                "expanded x=\(x) is visible; the old read cannot recover the hidden group"
            )
        }
        XCTAssertEqual(
            expandedHiddenX.filter {
                MenuBarItemIdentity.classify(
                    x: MenuBarCoordinates.relativeX($0, screens: screens),
                    arrowMinX: arrowRelative
                ) == .hidden
            }.count,
            0
        )
    }

    func testWideMirroredSeparatorUsesItsRightEdgeDisplay() {
        // The collapsed separator is 3856 pt wide and its midpoint can sit on
        // the other display. Its right edge is the boundary, so that is the
        // display that must supply the right-edge inset.
        let screens = [
            Rect(x: 0, y: 0, width: 1920, height: 1080),
            Rect(x: 1920, y: 188, width: 1470, height: 956),
        ]
        let wideInternalSeparator = CGRect(x: -834, y: 188, width: 3856, height: 33)
        let hiddenOnInternal = CGRect(x: -1175, y: 190, width: 38, height: 30)
        let visibleOnInternal = CGRect(x: 3040, y: 190, width: 38, height: 30)

        XCTAssertTrue(FoldedPanelClassification.isHidden(
            frame: hiddenOnInternal,
            separator: wideInternalSeparator,
            arrow: CGRect(x: 3022, y: 188, width: 26, height: 33),
            screens: screens
        ))
        XCTAssertFalse(FoldedPanelClassification.isHidden(
            frame: visibleOnInternal,
            separator: wideInternalSeparator,
            arrow: CGRect(x: 3022, y: 188, width: 26, height: 33),
            screens: screens
        ))
    }

    // MARK: - Runtime diagnostics and guidance

    func testUnconfirmedHandoffIsNotReportedAsObserving() {
        var handoff = NotchPanelHandoff()
        let id = UUID()
        XCTAssertEqual(handoff.observationDiagnostic, "none")

        XCTAssertTrue(handoff.begin(id))
        XCTAssertEqual(handoff.observationDiagnostic, "preparing")

        XCTAssertTrue(handoff.awaitTarget(id, ownsExpansion: true))
        XCTAssertEqual(handoff.observationDiagnostic, "awaitingTarget")

        XCTAssertTrue(handoff.dispatch(id))
        XCTAssertEqual(handoff.observationDiagnostic, "observing")

        // The observation loop has stopped waiting for a surface, but the
        // handoff still owns expansion until the user restores folding.
        XCTAssertTrue(handoff.deferRestoration(id))
        XCTAssertEqual(handoff.observationDiagnostic, "unconfirmed")

        _ = handoff.finish(id, .finished)
        XCTAssertEqual(handoff.observationDiagnostic, "none")
    }

    func testPanelEventDetailsAlwaysCarryTheSameDisplayField() {
        let details = FoldedPanelDiagnostics.eventDetails(
            reason: "targetOnAnotherDisplay",
            stage: "runtime",
            displayID: 1,
            menuBarDisplayID: 2
        )
        XCTAssertEqual(Set(details.keys), [
            "reason", "stage", "displayID", "menuBarDisplayID", "sameDisplay",
        ])
        XCTAssertEqual(details["reason"]?.stringValue, "targetOnAnotherDisplay")
        XCTAssertEqual(details["stage"]?.stringValue, "runtime")
        XCTAssertEqual(details["displayID"]?.intValue, 1)
        XCTAssertEqual(details["menuBarDisplayID"]?.intValue, 2)
        XCTAssertEqual(details["sameDisplay"]?.boolValue, false)

        let unknown = FoldedPanelDiagnostics.eventDetails(
            reason: "noNotchScreen",
            stage: "present",
            displayID: nil,
            menuBarDisplayID: nil
        )
        XCTAssertTrue(unknown["displayID"]?.isNull ?? false)
        XCTAssertTrue(unknown["menuBarDisplayID"]?.isNull ?? false)
        XCTAssertEqual(unknown["sameDisplay"]?.boolValue, false)
    }

    func testCrossDisplayRefusalKeepsKeepExpandedAsTheNextStep() {
        XCTAssertTrue(FoldedPanelGuidance.isCrossDisplayRefusal("targetOnAnotherDisplay"))
        XCTAssertFalse(FoldedPanelGuidance.isCrossDisplayRefusal("targetUnderNotch"))
        XCTAssertFalse(FoldedPanelGuidance.isCrossDisplayRefusal(nil))
    }
}
