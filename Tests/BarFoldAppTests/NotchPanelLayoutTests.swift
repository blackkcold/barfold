import CoreGraphics
import XCTest
@testable import BarFold

/// Pure geometry for the folded shelf. The user-facing promise is a compact
/// menu-bar extension: four rows at most, never a column of icons that reaches
/// the bottom of the display.
final class NotchPanelLayoutTests: XCTestCase {
    /// Built-in Retina: 1470x956 at (1920, -64), visibleFrame height 923,
    /// menu bar bottom 859. This is the real space the panel is clamped to.
    private let builtInAvailable = CGSize(width: 640, height: 907)

    // MARK: - Item counts

    func testSeventeenItemsUseTwoRowsAndACompactPanel() {
        let layout = NotchPanelGridLayout.make(
            itemCount: 17,
            available: builtInAvailable
        )
        XCTAssertEqual(layout.columns, 10)
        XCTAssertEqual(layout.rows, 2)
        XCTAssertEqual(layout.capacity, 40)
        XCTAssertEqual(layout.hiddenCount, 0)
        XCTAssertEqual(layout.panelSize, CGSize(width: 392, height: 162))
        XCTAssertLessThan(layout.panelSize.height, builtInAvailable.height)
    }

    func testItemCountsBeyondCapacityStayAtFourRowsAndReportHiddenOverflow() {
        let cases: [(count: Int, available: CGSize, hidden: Int)] = [
            (40, builtInAvailable, 0),
            (100, builtInAvailable, 60),
            (1000, CGSize(width: 640, height: 2000), 960),
        ]
        for testCase in cases {
            let layout = NotchPanelGridLayout.make(
                itemCount: testCase.count,
                available: testCase.available
            )
            XCTAssertEqual(layout.columns, 10)
            XCTAssertEqual(layout.rows, 4)
            XCTAssertEqual(layout.capacity, 40)
            XCTAssertEqual(layout.hiddenCount, testCase.hidden)
            XCTAssertEqual(layout.panelSize.height, 238)
            XCTAssertLessThanOrEqual(layout.panelSize.height, NotchPanelGridLayout.maxPanelHeight)
            XCTAssertLessThan(layout.panelSize.height, testCase.available.height)
        }
    }

    func testEmptyListHasNoGridAndOnlyChromeHeight() {
        let layout = NotchPanelGridLayout.make(
            itemCount: 0,
            available: builtInAvailable
        )
        XCTAssertEqual(layout.rows, 0)
        XCTAssertEqual(layout.capacity, 0)
        XCTAssertEqual(layout.hiddenCount, 0)
        XCTAssertEqual(layout.panelSize.height, 90)
        XCTAssertNotEqual(layout.panelSize.height, builtInAvailable.height)
    }

    // MARK: - Degenerate space

    func testNarrowWidthHidesEveryItemInsteadOfStackingARowPerIcon() {
        let layout = NotchPanelGridLayout.make(
            itemCount: 17,
            available: CGSize(width: 40, height: 907)
        )
        XCTAssertEqual(layout.columns, 0)
        XCTAssertEqual(layout.rows, 0)
        XCTAssertEqual(layout.capacity, 0)
        XCTAssertEqual(layout.hiddenCount, 17)
        // Chrome (90) + the explicit "not enough space" message (58).
        XCTAssertEqual(layout.panelSize.height, 148)
        XCTAssertLessThan(layout.panelSize.height, 907)
    }

    func testHeightBudgetReservesTheBottomSlack() {
        let layout = NotchPanelGridLayout.make(
            itemCount: 100,
            available: CGSize(width: 640, height: 120)
        )
        XCTAssertEqual(layout.rows, 0)
        XCTAssertEqual(layout.hiddenCount, 100)
        XCTAssertEqual(layout.panelSize.height, 96)
        XCTAssertLessThanOrEqual(
            layout.panelSize.height,
            CGFloat(120) - NotchPanelGridLayout.bottomSlack
        )
    }

    func testPanelHeightNeverEqualsAvailableHeightAtAnyCount() {
        let heights: [CGFloat] = [120, 300, 907, 1200, 2000]
        let counts = [0, 1, 17, 40, 100, 1000]
        for height in heights {
            for count in counts {
                let available = CGSize(width: 640, height: height)
                let layout = NotchPanelGridLayout.make(
                    itemCount: count,
                    available: available
                )
                XCTAssertNotEqual(
                    layout.panelSize.height,
                    available.height,
                    "count=\(count) height=\(height) must never fill the whole space"
                )
                XCTAssertLessThanOrEqual(
                    layout.panelSize.height,
                    min(
                        NotchPanelGridLayout.maxPanelHeight,
                        available.height - NotchPanelGridLayout.bottomSlack
                    ),
                    "count=\(count) height=\(height) exceeded the compact budget"
                )
            }
        }
    }

    // MARK: - Status states

    func testStatusSizesMatchTheirContentInsteadOfTheOldFixedHeight() {
        XCTAssertEqual(
            NotchPanelGridLayout.statusSize(for: .loading),
            CGSize(width: 360, height: 76)
        )
        XCTAssertEqual(
            NotchPanelGridLayout.statusSize(for: .message),
            CGSize(width: 360, height: 148)
        )
        XCTAssertEqual(
            NotchPanelGridLayout.statusSize(for: .needsSnapshot),
            CGSize(width: 360, height: 148)
        )
        XCTAssertEqual(
            NotchPanelGridLayout.statusSize(for: .permission),
            CGSize(width: 360, height: 148)
        )
        for kind in [NotchPanelGridLayout.StatusKind.loading, .message, .needsSnapshot, .permission] {
            let size = NotchPanelGridLayout.statusSize(for: kind)
            XCTAssertLessThan(size.height, 190, "\(kind) must be shorter than the old fallback")
            XCTAssertLessThanOrEqual(size.height, NotchPanelGridLayout.maxPanelHeight)
        }
    }

    // MARK: - Window placement

    func testPanelFrameKeepsBottomSlackEvenWhenAskedForMore() {
        let metrics = NotchMetrics(left: 2730, right: 2909, top: 892, bottom: 859)
        let screenFrame = NSRect(x: 1920, y: -64, width: 1470, height: 956)
        let usableFrame = NSRect(x: 1920, y: -64, width: 1470, height: 923)
        let geometry = NotchPanelGeometry(
            metrics: metrics,
            notchRect: NotchScreenReader.notchRect(metrics),
            screenFrame: screenFrame,
            usableFrame: usableFrame,
            availableContentSize: builtInAvailable
        )

        let frame = NotchScreenReader.panelFrame(
            for: geometry,
            contentSize: CGSize(width: 640, height: 907)
        )
        let lowestPanelY = max(usableFrame.minY, screenFrame.minY) + NotchScreenReader.edgeInset
        let reservedBottom = lowestPanelY + NotchPanelGridLayout.bottomSlack
        XCTAssertEqual(frame.height, 883, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(frame.minY, reservedBottom - 0.001)
        XCTAssertLessThanOrEqual(
            frame.height,
            geometry.availableContentSize.height - NotchPanelGridLayout.bottomSlack
        )
    }

    func testPanelFrameKeepsACompactHeightUnchanged() {
        let metrics = NotchMetrics(left: 2730, right: 2909, top: 892, bottom: 859)
        let screenFrame = NSRect(x: 1920, y: -64, width: 1470, height: 956)
        let geometry = NotchPanelGeometry(
            metrics: metrics,
            notchRect: NotchScreenReader.notchRect(metrics),
            screenFrame: screenFrame,
            usableFrame: NSRect(x: 1920, y: -64, width: 1470, height: 923),
            availableContentSize: builtInAvailable
        )

        let frame = NotchScreenReader.panelFrame(
            for: geometry,
            contentSize: CGSize(width: 392, height: 162)
        )
        XCTAssertEqual(frame.width, 392, accuracy: 0.001)
        XCTAssertEqual(frame.height, 162, accuracy: 0.001)
        // Top edge stays just below the menu bar; only the bottom moves.
        XCTAssertEqual(frame.maxY, metrics.bottom - NotchScreenReader.menuBarGap, accuracy: 0.001)
    }
}
