import CoreGraphics
import XCTest
@testable import BarFoldProtocol

/// The notch gate is a safety boundary, not a hint. These tests pin the three
/// properties the real machine depends on:
///
/// 1. a display without a notch can never produce `.underNotch`;
/// 2. a frame is refused only when it truly overlaps the notch rectangle;
/// 3. a multi-thousand-point collapsed separator is assigned to the band that
///    owns its *right edge*, never to the band under its midpoint.
///
/// Coordinates are global AX coordinates for a 1080 pt primary display, the
/// same fixture the multi-display band tests use.
final class FoldedPanelNotchGeometryTests: XCTestCase {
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

    // MARK: - A notchless display can never cover a target

    func testTargetOnNotchlessDisplayIsNeverUnderNotch() {
        let target = CGRect(x: 100, y: 2, width: 24, height: 24)
        let separator = CGRect(x: 1500, y: 2, width: 17, height: 22)

        XCTAssertEqual(
            MenuBarBandLocator.locate(target, among: bands)?.displayID,
            external.displayID
        )
        XCTAssertFalse(external.intersectsNotch(target))
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: target,
                separator: separator,
                bands: bands
            ),
            .reachable
        )
    }

    // MARK: - Only a true overlap is refused

    func testTargetOnlyRejectedWhenFrameTrulyIntersectsNotch() {
        let separator = CGRect(x: 3100, y: 190, width: 17, height: 22)

        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 2580, y: 190, width: 24, height: 24),
                separator: separator,
                bands: bands
            ),
            .underNotch
        )

        // Left of the notch: maxX 2564 < notch.minX 2566.
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 2540, y: 190, width: 24, height: 24),
                separator: separator,
                bands: bands
            ),
            .reachable
        )

        // A shorter band with a short notch lets a frame sit inside the band
        // and below the notch at the same time.
        let shortNotchBand = MenuBarBand(
            displayID: 3,
            displayName: "Short notch",
            displayRect: Rect(x: 0, y: 0, width: 1470, height: 956),
            bandRect: Rect(x: 0, y: 0, width: 1470, height: 40),
            notchRect: Rect(x: 500, y: 0, width: 179, height: 20)
        )
        let shortBands = [shortNotchBand]
        let shortSeparator = CGRect(x: 900, y: 5, width: 17, height: 22)
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 520, y: 22, width: 24, height: 16),
                separator: shortSeparator,
                bands: shortBands
            ),
            .reachable
        )
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 460, y: 2, width: 24, height: 16),
                separator: shortSeparator,
                bands: shortBands
            ),
            .reachable
        )
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 520, y: 2, width: 24, height: 16),
                separator: shortSeparator,
                bands: shortBands
            ),
            .underNotch
        )
    }

    // MARK: - Edge contact is not an intersection

    func testNotchBoundaryContactIsNotIntersection() {
        let separator = CGRect(x: 3100, y: 190, width: 17, height: 22)

        // maxX == notch.minX: touching the left edge of the notch.
        XCTAssertFalse(
            builtIn.intersectsNotch(CGRect(x: 2542, y: 190, width: 24, height: 24))
        )
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 2542, y: 190, width: 24, height: 24),
                separator: separator,
                bands: bands
            ),
            .reachable
        )

        // minX == notch.maxX: touching the right edge of the notch.
        XCTAssertFalse(
            builtIn.intersectsNotch(CGRect(x: 2745, y: 190, width: 24, height: 24))
        )
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 2745, y: 190, width: 24, height: 24),
                separator: separator,
                bands: bands
            ),
            .reachable
        )

        // One point of real overlap is still a real overlap.
        XCTAssertTrue(
            builtIn.intersectsNotch(CGRect(x: 2543, y: 190, width: 24, height: 24))
        )
    }

    // MARK: - A wide collapsed separator keeps its boundary band

    func testWideCollapsedSeparatorDoesNotMisassignBand() {
        // Two displays side by side at the same height. The fold lives on the
        // right display; its 3856 pt separator has its midpoint over the left
        // display but its right edge over the right display.
        let leftNotched = MenuBarBand(
            displayID: 1,
            displayName: "Left notched",
            displayRect: Rect(x: 0, y: 0, width: 1920, height: 1080),
            bandRect: Rect(x: 0, y: 0, width: 1920, height: 30),
            notchRect: Rect(x: 700, y: 0, width: 179, height: 30)
        )
        let rightExternal = MenuBarBand(
            displayID: 2,
            displayName: "Right external",
            displayRect: Rect(x: 1920, y: 0, width: 1470, height: 1080),
            bandRect: Rect(x: 1920, y: 0, width: 1470, height: 30),
            notchRect: nil
        )
        let sideBySide = [leftNotched, rightExternal]

        // right edge 2920, midpoint 952.
        let separator = CGRect(x: -936, y: 2, width: 3856, height: 22)
        let arrow = CGRect(x: 2930, y: 2, width: 22, height: 22)
        let target = CGRect(x: 3000, y: 2, width: 24, height: 24)

        // The old midpoint lookup lands on the left display.
        XCTAssertEqual(
            MenuBarBandLocator.locate(separator, among: sideBySide)?.displayID,
            leftNotched.displayID
        )
        XCTAssertEqual(
            MenuBarBandLocator.locateBoundary(separator, among: sideBySide)?.displayID,
            rightExternal.displayID
        )
        XCTAssertNil(HiddenBoundaryPolicy.failure(
            separator: separator,
            arrow: arrow,
            bands: sideBySide,
            collapsed: false,
            maximumExpandedWidth: 4000
        ))
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: target,
                separator: separator,
                bands: sideBySide
            ),
            .reachable
        )
    }

    // MARK: - Folded frames are projected before the notch test

    func testFoldedParkedFrameIsProjectedBeforeNotchCheck() {
        // The built-in copy of the separator while folded: right edge 3060.
        let separator = CGRect(x: -796, y: 188, width: 3856, height: 33)
        let expandedWidth = CGFloat(MenuBarGeometry.expandedSeparatorWindowWidth)
        XCTAssertEqual(expandedWidth, 17)

        // Parked at -1450…-1414; expanded home 2389…2425 (left of the notch).
        let left = CGRect(x: -1450, y: 188, width: 36, height: 33)
        XCTAssertEqual(
            FoldedPanelExpandedGeometry.expandedFrame(
                folded: left,
                separator: separator,
                collapsed: true
            ),
            CGRect(x: 2389, y: 188, width: 36, height: 33)
        )
        XCTAssertFalse(FoldedPanelExpandedGeometry.isUnderNotch(
            folded: left,
            separator: separator,
            collapsed: true,
            bands: bands
        ))
        XCTAssertEqual(
            FoldedPanelExpandedGeometry.band(
                folded: left,
                separator: separator,
                collapsed: true,
                bands: bands
            )?.displayID,
            builtIn.displayID
        )

        // Expanded home 2639…2675 is inside the notch 2566…2745.
        let covered = CGRect(x: -1200, y: 188, width: 36, height: 33)
        XCTAssertTrue(FoldedPanelExpandedGeometry.isUnderNotch(
            folded: covered,
            separator: separator,
            collapsed: true,
            bands: bands
        ))

        // Expanded home 3039…3075 is right of the notch.
        let right = CGRect(x: -800, y: 188, width: 36, height: 33)
        XCTAssertFalse(FoldedPanelExpandedGeometry.isUnderNotch(
            folded: right,
            separator: separator,
            collapsed: true,
            bands: bands
        ))
    }

    func testExternalFoldedFramesProjectWithinTheNotchlessBand() {
        // The external copy of the same strip: separator right edge 1588.
        let separator = CGRect(x: -2268, y: 0, width: 3856, height: 30)
        let parked = CGRect(x: -2905, y: 0, width: 36, height: 30)

        XCTAssertEqual(
            FoldedPanelExpandedGeometry.expandedFrame(
                folded: parked,
                separator: separator,
                collapsed: true
            ),
            CGRect(x: 934, y: 0, width: 36, height: 30)
        )
        XCTAssertEqual(
            FoldedPanelExpandedGeometry.band(
                folded: parked,
                separator: separator,
                collapsed: true,
                bands: bands
            )?.displayID,
            external.displayID
        )
        XCTAssertFalse(FoldedPanelExpandedGeometry.isUnderNotch(
            folded: parked,
            separator: separator,
            collapsed: true,
            bands: bands
        ))
    }

    func testProjectionIsIdentityWhenNotFoldedOrAlreadyNarrow() {
        let frame = CGRect(x: 100, y: 2, width: 24, height: 24)
        let wide = CGRect(x: 200, y: 2, width: 3856, height: 22)
        let narrow = CGRect(x: 1500, y: 2, width: 17, height: 22)

        XCTAssertEqual(
            FoldedPanelExpandedGeometry.expandedFrame(
                folded: frame,
                separator: wide,
                collapsed: false
            ),
            frame
        )
        XCTAssertEqual(
            FoldedPanelExpandedGeometry.expandedFrame(
                folded: frame,
                separator: narrow,
                collapsed: true
            ),
            frame
        )
        XCTAssertEqual(
            FoldedPanelExpandedGeometry.expandedFrame(
                folded: frame,
                separator: nil,
                collapsed: true
            ),
            frame
        )
    }

    // MARK: - Refusal diagnostic payload

    func testGeometryRejectionPayloadCarriesFramesAndBandsOnly() {
        let rejection = FoldedPanelGeometryRejection(
            targetFrame: CGRect(x: 2600, y: 190, width: 24, height: 24),
            separatorFrame: CGRect(x: 3100, y: 190, width: 17, height: 22),
            targetBandDisplayID: builtIn.displayID,
            separatorBandDisplayID: builtIn.displayID,
            notchRect: CGRect(x: 2566, y: 188, width: 179, height: 33),
            liveFrameSource: "pinnedExtras"
        )
        let details = FoldedPanelDiagnostics.geometryRejectedDetails(rejection)

        XCTAssertEqual(details["reason"], .string("targetUnderNotch"))
        XCTAssertEqual(details["targetBandDisplayID"], .number(1))
        XCTAssertEqual(details["separatorBandDisplayID"], .number(1))
        XCTAssertEqual(details["liveFrameSource"], .string("pinnedExtras"))
        XCTAssertNotNil(details["targetFrame"])
        XCTAssertNotNil(details["separatorFrame"])
        XCTAssertNotNil(details["notchRect"])
        XCTAssertNil(details["title"])
        XCTAssertNil(details["name"])
        XCTAssertNil(details["windowID"])
    }
}
