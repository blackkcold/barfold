import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The observation copy is evidence-graded: only a linked AX relation may claim
/// the native menu opened; a new window is a candidate; an unobserved send and
/// an unavailable observer each get their own honest text.
@MainActor
final class FoldedPanelSyntheticFeedbackTests: XCTestCase {
    func testUnobservedSyntheticSendKeepsHold() {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .same }
        let execution = FoldedPanelSendExecution(
            outcome: .sent,
            transport: .syntheticRightClick,
            barrierClaimed: false
        )
        let settlement = controller.settleClaimedSendForTesting(
            execution,
            token: UUID(),
            identity: SurfaceProcessIdentity(
                pid: 4242,
                bundleID: "test.feedback",
                launchDate: nil
            ),
            transactionAlive: true
        )
        XCTAssertEqual(settlement, .observing)
        XCTAssertTrue(controller.hasSurfaceHold)

        // The observation window ended without a linked surface. That is not
        // closure: the hold remains until one of the four clear conditions.
        controller.exposeManualRestorationForTesting(
            FoldedPanelSurfaceCopy.syntheticUnobserved(displayName: "DELL U2723QE"),
            code: "surfaceOpenUnconfirmed"
        )
        XCTAssertTrue(controller.hasSurfaceHold)
        XCTAssertTrue(controller.model.canDeclareSurfaceClosed)
        XCTAssertTrue(controller.model.canKeepExpanded)
    }

    func testWindowCandidateDoesNotClaimMenuOpened() {
        let candidate = FoldedPanelSurfaceCopy.syntheticCandidateWindow(displayName: "DELL U2723QE")
        XCTAssertTrue(candidate.contains("DELL U2723QE"))
        XCTAssertFalse(candidate.contains("菜单已打开"))
        XCTAssertFalse(candidate.contains("menu is open"))
        XCTAssertTrue(
            candidate.contains("候选") || candidate.lowercased().contains("candidate")
        )
    }

    func testCrossDisplayFeedbackNamesTargetDisplay() {
        let name = "DELL U2723QE"
        XCTAssertTrue(FoldedPanelSurfaceCopy.syntheticLinked(displayName: name).contains(name))
        XCTAssertTrue(FoldedPanelSurfaceCopy.syntheticUnobserved(displayName: name).contains(name))
        XCTAssertTrue(
            FoldedPanelSurfaceCopy.syntheticObservationUnavailable(displayName: name).contains(name)
        )
        XCTAssertTrue(
            FoldedPanelSurfaceCopy.syntheticCandidateWindow(displayName: name).contains(name)
        )
    }

    func testHelpDocumentExistsAndCoversKeyTopics() throws {
        // The repo doc is the long-form copy; the embedded text is what the
        // settings sheet renders offline. Both must keep the key topics.
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let docURL = repoRoot.appendingPathComponent("docs/panel-right-click.md")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: docURL.path),
            "missing docs/panel-right-click.md"
        )
        let doc = try String(contentsOf: docURL, encoding: .utf8)
        for keyword in ["权限", "指针", "目标屏幕", "关闭", "AXShowMenu", "不复制", "后台"] {
            XCTAssertTrue(doc.contains(keyword), "docs missing keyword: \(keyword)")
        }
        for keyword in ["permission", "pointer", "target display", "disable", "AXShowMenu"] {
            XCTAssertTrue(
                doc.lowercased().contains(keyword.lowercased()),
                "docs missing keyword: \(keyword)"
            )
        }

        let help = FoldedPanelSyntheticHelp.plainText.lowercased()
        let keywords = L10n.isChinese
            ? ["权限", "指针", "目标屏幕", "关闭", "axshowmenu", "不复制", "后台"]
            : ["permission", "pointer", "target display", "disable", "axshowmenu", "copied", "background"]
        for keyword in keywords {
            XCTAssertTrue(
                help.contains(keyword.lowercased()),
                "in-app help missing keyword: \(keyword)"
            )
        }
        // A verified hit cannot lock the receiver against a last-moment change.
        let limitationKeywords = L10n.isChinese
            ? ["接收窗口", "发送前被拒绝", "按位置", "误点", "物理右键"]
            : ["receiving window", "refused before sending", "by position", "wrong", "physical right-click"]
        for keyword in limitationKeywords {
            XCTAssertTrue(
                help.contains(keyword.lowercased()),
                "in-app help missing limitation: \(keyword)"
            )
        }
        XCTAssertFalse(help.isEmpty)
    }
}
