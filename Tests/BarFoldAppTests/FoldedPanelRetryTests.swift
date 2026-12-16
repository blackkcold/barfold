import AppKit
import XCTest
@testable import BarFold

/// The unsettled-fold path must end in an explicit failure the user can retry,
/// and it may consume exactly one automatic retry per manual attempt.
@MainActor
final class FoldedPanelRetryTests: XCTestCase {
    func testFoldUnsettledSetsFailureAndAllowsOneAutomaticRetry() {
        let model = FoldedPanelModel()
        model.setFailure("读取未稳定", code: "readFoldUnsettled")

        XCTAssertEqual(model.state, .failed("读取未稳定"))
        XCTAssertEqual(model.messageCode, "readFoldUnsettled")
        XCTAssertFalse(model.acceptsActions)
        XCTAssertTrue(model.canRetryRead)

        var retry = FoldedPanelFoldUnsettledRetry()
        XCTAssertTrue(retry.takeAutomaticRetry())
        XCTAssertFalse(retry.takeAutomaticRetry())

        retry.resetForManualRead()
        XCTAssertTrue(retry.takeAutomaticRetry())
    }
}
