import XCTest
@testable import BarFoldProtocol

/// Revealing an already-open shelf must not leave an empty cache dead forever.
/// Only an empty, needs-snapshot panel with no read in flight may start one.
final class FoldedPanelReadEntryTests: XCTestCase {
    func testRevealEmptyNeedsSnapshotRequestsRead() {
        XCTAssertTrue(FoldedPanelReadEntryPolicy.shouldReadOnReveal(
            itemsEmpty: true,
            needsSnapshot: true,
            isReading: false,
            handoffActive: false,
            axTrusted: true
        ))
    }

    func testRevealDoesNotReadWhenRowsExistReadyOrBusy() {
        XCTAssertFalse(FoldedPanelReadEntryPolicy.shouldReadOnReveal(
            itemsEmpty: false,
            needsSnapshot: true,
            isReading: false,
            handoffActive: false,
            axTrusted: true
        ))
        XCTAssertFalse(FoldedPanelReadEntryPolicy.shouldReadOnReveal(
            itemsEmpty: true,
            needsSnapshot: false,
            isReading: false,
            handoffActive: false,
            axTrusted: true
        ))
        XCTAssertFalse(FoldedPanelReadEntryPolicy.shouldReadOnReveal(
            itemsEmpty: true,
            needsSnapshot: true,
            isReading: true,
            handoffActive: false,
            axTrusted: true
        ))
        XCTAssertFalse(FoldedPanelReadEntryPolicy.shouldReadOnReveal(
            itemsEmpty: true,
            needsSnapshot: true,
            isReading: false,
            handoffActive: true,
            axTrusted: true
        ))
        XCTAssertFalse(FoldedPanelReadEntryPolicy.shouldReadOnReveal(
            itemsEmpty: true,
            needsSnapshot: true,
            isReading: false,
            handoffActive: false,
            axTrusted: false
        ))
    }

    func testRevealDoesNotReadWhileSurfaceHoldPending() {
        XCTAssertFalse(FoldedPanelReadEntryPolicy.shouldReadOnReveal(
            itemsEmpty: true,
            needsSnapshot: true,
            isReading: false,
            handoffActive: false,
            axTrusted: true,
            surfaceHoldPending: true
        ))
        // A read that needs the folded layout is blocked; one that is already
        // folded does not change the fold state and may proceed.
        XCTAssertTrue(FoldedPanelSurfaceHoldPolicy.blocksRead(holdPending: true, collapsed: false))
        XCTAssertFalse(FoldedPanelSurfaceHoldPolicy.blocksRead(holdPending: true, collapsed: true))
        XCTAssertFalse(FoldedPanelSurfaceHoldPolicy.blocksRead(holdPending: false, collapsed: false))
    }
}
