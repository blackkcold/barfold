import CoreGraphics
import XCTest
@testable import BarFoldProtocol

/// Pure logic for the multi-display menu bar case:
/// a shelf on the notched display must still read and act on icons that belong
/// to another display's menu bar band. No AppKit screen or running app is used.
final class FoldedPanelBandTests: XCTestCase {
    // AX global coordinates, primary display height 1080 (CGMainDisplayID = 2).
    private let external = MenuBarBand(
        displayID: 2,
        displayName: "External",
        displayRect: Rect(x: 0, y: 0, width: 1920, height: 1080),
        bandRect: Rect(x: 0, y: 0, width: 1920, height: 30),
        notchRect: nil
    )

    private let builtIn = MenuBarBand(
        displayID: 1,
        displayName: "Built-in",
        displayRect: Rect(x: 1920, y: 188, width: 1470, height: 956),
        bandRect: Rect(x: 1920, y: 188, width: 1470, height: 33),
        notchRect: Rect(x: 2566, y: 188, width: 179, height: 33)
    )

    private var bands: [MenuBarBand] { [external, builtIn] }

    // MARK: - Band assignment

    func testDisplayScreenAndReadBandCanBeDifferentScreens() {
        // The shelf is placed under the built-in notch, while the fold
        // separator and the arrow live in the external display's bar.
        let separator = CGRect(x: 100, y: 2, width: 17, height: 22)
        let arrow = CGRect(x: 1850, y: 3, width: 22, height: 22)

        XCTAssertEqual(
            MenuBarBandLocator.locate(separator, among: bands)?.displayID,
            external.displayID
        )
        XCTAssertEqual(
            MenuBarBandLocator.locate(arrow, among: bands)?.displayID,
            external.displayID
        )
        XCTAssertEqual(builtIn.displayID, 1)
        XCTAssertNotEqual(external.displayID, builtIn.displayID)
        XCTAssertEqual(
            HiddenBoundaryPolicy.boundary(
                separator: separator,
                arrow: arrow,
                bands: bands,
                collapsed: false
            ),
            separator
        )
    }

    func testIconBelongsToItsOwnBandEvenWhenItIsNotOnTheShelfDisplay() {
        // External icon while the shelf is on the built-in display.
        let externalIcon = CGRect(x: 100, y: 2, width: 24, height: 24)
        XCTAssertEqual(
            MenuBarBandLocator.locate(externalIcon, among: bands)?.displayID,
            2
        )

        // Built-in icon while the shelf is on the same built-in display.
        let notchIcon = CGRect(x: 3000, y: 190, width: 24, height: 24)
        XCTAssertEqual(
            MenuBarBandLocator.locate(notchIcon, among: bands)?.displayID,
            1
        )
    }

    func testOffscreenParkedIconStillFindsItsBandByVerticalPosition() {
        // Collapsed hidden icons are parked left of every display; the vertical
        // component still identifies the bar they belong to.
        let parked = CGRect(x: -500, y: 2, width: 24, height: 24)
        XCTAssertEqual(
            MenuBarBandLocator.locate(parked, among: bands)?.displayID,
            2
        )
    }

    func testContentAreaFrameIsNotAssignedToAMenuBarBand() {
        let content = CGRect(x: 100, y: 500, width: 24, height: 24)
        XCTAssertNil(MenuBarBandLocator.locate(content, among: bands))
    }

    func testFrameJustBelowTheBandIsNotAssignedToIt() {
        // 250…274 is below the built-in band 188…221 and far from the
        // external band; a content-area frame must not become a bar item.
        let below = CGRect(x: 2000, y: 250, width: 24, height: 24)
        XCTAssertNil(MenuBarBandLocator.locate(below, among: bands))
    }

    // MARK: - Hidden boundary

    func testHiddenBoundaryUsesTheSeparatorsOwnBandNotTheShelfDisplay() {
        let separator = CGRect(x: 100, y: 2, width: 17, height: 22)
        let arrow = CGRect(x: 1850, y: 3, width: 22, height: 22)

        XCTAssertNil(HiddenBoundaryPolicy.failure(
            separator: separator,
            arrow: arrow,
            bands: bands,
            collapsed: false
        ))
        XCTAssertEqual(
            HiddenBoundaryPolicy.boundary(
                separator: separator,
                arrow: arrow,
                bands: bands,
                collapsed: false
            ),
            separator
        )
    }

    func testSeparatorAndArrowInDifferentBandsHaveNoHiddenBoundary() {
        let separator = CGRect(x: 100, y: 2, width: 17, height: 22)
        let arrow = CGRect(x: 3300, y: 190, width: 22, height: 22)

        XCTAssertEqual(
            HiddenBoundaryPolicy.failure(
                separator: separator,
                arrow: arrow,
                bands: bands,
                collapsed: false
            ),
            .differentBands
        )
        XCTAssertNil(HiddenBoundaryPolicy.boundary(
            separator: separator,
            arrow: arrow,
            bands: bands,
            collapsed: false
        ))
    }

    func testHiddenBoundaryFailuresAreSpecific() {
        let separator = CGRect(x: 100, y: 2, width: 17, height: 22)
        let arrow = CGRect(x: 1850, y: 3, width: 22, height: 22)

        XCTAssertEqual(
            HiddenBoundaryPolicy.failure(
                separator: separator,
                arrow: arrow,
                bands: bands,
                collapsed: true
            ),
            .collapsed
        )
        XCTAssertEqual(
            HiddenBoundaryPolicy.failure(
                separator: nil,
                arrow: arrow,
                bands: bands,
                collapsed: false
            ),
            .noSeparator
        )
        XCTAssertEqual(
            HiddenBoundaryPolicy.failure(
                separator: CGRect(x: 100, y: 2, width: 0, height: 22),
                arrow: arrow,
                bands: bands,
                collapsed: false
            ),
            .widthOutOfRange
        )
        XCTAssertEqual(
            HiddenBoundaryPolicy.failure(
                separator: CGRect(x: 100, y: 2, width: 4000, height: 22),
                arrow: arrow,
                bands: bands,
                collapsed: false
            ),
            .widthOutOfRange
        )
        XCTAssertEqual(
            HiddenBoundaryPolicy.failure(
                separator: CGRect(x: 1900, y: 2, width: 17, height: 22),
                arrow: arrow,
                bands: bands,
                collapsed: false
            ),
            .notLeftOfArrow
        )
        XCTAssertEqual(
            HiddenBoundaryPolicy.failure(
                separator: CGRect(x: 100, y: 500, width: 17, height: 22),
                arrow: arrow,
                bands: bands,
                collapsed: false
            ),
            .separatorBandUnassigned
        )
        XCTAssertEqual(
            HiddenBoundaryPolicy.failure(
                separator: separator,
                arrow: CGRect(x: 1850, y: 500, width: 22, height: 22),
                bands: bands,
                collapsed: false
            ),
            .arrowBandUnassigned
        )
    }

    // MARK: - Folded item access

    func testFoldedItemsAlwaysTakeTheTemporaryExpansionPath() {
        let folded = FoldedPanelItemAccess(
            isDuplicate: false,
            isUnderNotch: false,
            hasBand: true,
            folded: true
        )
        XCTAssertFalse(folded.canOpenDirectly)
        XCTAssertTrue(folded.opensAfterExpansion)

        let expanded = FoldedPanelItemAccess(
            isDuplicate: false,
            isUnderNotch: false,
            hasBand: true,
            folded: false
        )
        XCTAssertTrue(expanded.canOpenDirectly)
        XCTAssertFalse(expanded.opensAfterExpansion)
    }

    func testUnassignableDuplicateOrNotchedItemsAreNotActionable() {
        for access in [
            FoldedPanelItemAccess(isDuplicate: false, isUnderNotch: false, hasBand: false, folded: true),
            FoldedPanelItemAccess(isDuplicate: true, isUnderNotch: false, hasBand: true, folded: true),
            FoldedPanelItemAccess(isDuplicate: false, isUnderNotch: true, hasBand: true, folded: true),
        ] {
            XCTAssertFalse(access.canOpenDirectly)
            XCTAssertFalse(access.opensAfterExpansion)
        }
    }

    func testRowsWithoutAProcessIdentityStayVisibleButReadOnly() {
        // A partial scan may still see the icon and its frame while the owning
        // app exposes no launch date. The row must stay in the list (so the
        // user sees it) but must never look clickable.
        let unknownIdentity = FoldedPanelItemAccess(
            isDuplicate: false,
            isUnderNotch: false,
            hasBand: true,
            hasIdentity: false,
            folded: true
        )
        XCTAssertFalse(unknownIdentity.canOpenDirectly)
        XCTAssertFalse(unknownIdentity.opensAfterExpansion)
    }

    // MARK: - Target check across bands

    func testTargetInAnotherBandFailsClosedWithCrossScreenReason() {
        let externalIcon = CGRect(x: 100, y: 2, width: 24, height: 24)
        let externalSeparator = CGRect(x: 400, y: 2, width: 17, height: 22)
        let notchSeparator = CGRect(x: 3100, y: 190, width: 17, height: 22)

        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: externalIcon,
                separator: externalSeparator,
                bands: bands
            ),
            .reachable
        )

        let crossScreen = FoldedPanelTargetPolicy.check(
            target: externalIcon,
            separator: notchSeparator,
            bands: bands
        )
        XCTAssertEqual(
            crossScreen,
            .differentBand(targetDisplayID: 2, separatorDisplayID: 1)
        )
    }

    func testTargetCheckReportsUnassignedGeometryAndNotchCover() {
        let externalSeparator = CGRect(x: 400, y: 2, width: 17, height: 22)
        let notchSeparator = CGRect(x: 3100, y: 190, width: 17, height: 22)

        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 100, y: 2, width: 1, height: 1),
                separator: externalSeparator,
                bands: bands
            ),
            .invalidGeometry
        )
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 100, y: 500, width: 24, height: 24),
                separator: externalSeparator,
                bands: bands
            ),
            .targetUnassigned
        )
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 100, y: 2, width: 24, height: 24),
                separator: CGRect(x: 100, y: 500, width: 17, height: 22),
                bands: bands
            ),
            .separatorUnassigned
        )
        // 2566…2745 is the notch itself.
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 2580, y: 190, width: 24, height: 24),
                separator: notchSeparator,
                bands: bands
            ),
            .underNotch
        )
    }

    // MARK: - Screen selection

    func testUniqueNotchScreenIsUsedWhenTheMenuBarIsOnAnotherDisplay() {
        // Pointer, arrow and CG main display are all on the external screen;
        // the only notch screen is the built-in one. The shelf still uses it.
        XCTAssertEqual(
            FoldedPanelScreenSelection.choose(
                trigger: .menu,
                candidates: FoldedPanelScreenCandidates(notchCount: 1)
            ),
            .unique(0)
        )
        XCTAssertEqual(
            FoldedPanelScreenSelection.choose(
                trigger: .hotkey,
                candidates: FoldedPanelScreenCandidates(notchCount: 1)
            ),
            .unique(0)
        )
    }
}
