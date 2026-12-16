import CoreGraphics
import XCTest
import BarFoldProtocol
@testable import BarFold

/// The hidden set is the group left of the separator boundary. When the
/// mirrored status strip switches the active display, the same row ids describe
/// a different physical group, so the cached snapshot must not survive the
/// switch. Within one band, moving the separator does not change the hidden set
/// and must not churn the cache.
@MainActor
final class FoldedPanelFoldBandTopologyTests: XCTestCase {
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

    private func request(
        separator: CGRect,
        arrow: CGRect
    ) -> FoldedPanelRequest {
        FoldedPanelRequest(
            screens: [
                Rect(x: 0, y: 0, width: 1920, height: 1080),
                Rect(x: 1920, y: 188, width: 1470, height: 956),
            ],
            bands: [external, builtIn],
            screen: Rect(x: 1920, y: 188, width: 1470, height: 956),
            screenName: "Built-in",
            selectedDisplayID: builtIn.displayID,
            notch: CGRect(x: 2566, y: 188, width: 179, height: 33),
            arrow: arrow,
            separator: separator,
            collapsed: false
        )
    }

    func testTopologyChangesWhenTheFoldBandChanges() {
        let onExternal = request(
            separator: CGRect(x: 1500, y: 2, width: 17, height: 22),
            arrow: CGRect(x: 1520, y: 2, width: 22, height: 22)
        )
        let onBuiltIn = request(
            separator: CGRect(x: 3000, y: 190, width: 17, height: 22),
            arrow: CGRect(x: 3020, y: 190, width: 22, height: 22)
        )

        let externalKey = FoldedPanelModel.topologyKey(onExternal)
        let builtInKey = FoldedPanelModel.topologyKey(onBuiltIn)

        XCTAssertNotEqual(externalKey, builtInKey)
        XCTAssertTrue(externalKey.contains("foldBand:2"))
        XCTAssertTrue(builtInKey.contains("foldBand:1"))
    }

    func testMovingTheSeparatorWithinOneBandKeepsTheTopology() {
        let first = request(
            separator: CGRect(x: 1500, y: 2, width: 17, height: 22),
            arrow: CGRect(x: 1520, y: 2, width: 22, height: 22)
        )
        let second = request(
            separator: CGRect(x: 1300, y: 2, width: 17, height: 22),
            arrow: CGRect(x: 1320, y: 2, width: 22, height: 22)
        )

        XCTAssertEqual(
            FoldedPanelModel.topologyKey(first),
            FoldedPanelModel.topologyKey(second)
        )
    }
}
