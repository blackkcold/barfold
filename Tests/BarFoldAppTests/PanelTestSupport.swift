import AppKit
import ApplicationServices
import BarFoldProtocol
import XCTest
@testable import BarFold

/// Count entry separately from the real sender's preflight. Even a regression
/// past the permission check cannot reach a system pointer or event sink.
final class CountingSyntheticSender: FoldedPanelSyntheticSending {
    private(set) var callCount = 0
    private(set) var preflights = 0
    private(set) var inputReads = 0

    func send(_ plan: FoldedPanelSyntheticPlan) -> FoldedPanelSyntheticResult {
        callCount += 1
        let sender = FoldedPanelSyntheticSender()
        sender.preflight = { self.preflights += 1; return false }
        sender.inputState = { self.inputReads += 1; return .unknown }
        sender.events = FakeEventMaker()
        sender.pointer = FakePointer()
        sender.stabilize = {}
        return sender.send(plan)
    }
}

/// One pinned test icon and a local barrier. Only the external dependencies
/// are replaced; validation, the claim and settlement belong to the service.
struct PanelSendHarness {
    let service = FoldedPanelActionService()
    let barrier = AXDispatchBarrier()
    let token = UUID()
    let sender = CountingSyntheticSender()
    let target: FoldedPanelTarget

    init(axAction: String? = nil, origin: FoldedPanelActionOrigin = .tilePhysicalRightClick) {
        let frame = CGRect(x: 1200, y: 0, width: 24, height: 24)
        let band = MenuBarBand(
            displayID: 1, displayName: "Test Display",
            displayRect: Rect(x: 0, y: 0, width: 1600, height: 900),
            bandRect: Rect(x: 0, y: 0, width: 1600, height: 24), notchRect: nil
        )
        let icon = MenuBarItemCatalog.MenuBarExtraTarget(
            pid: 4242, bundleID: "test.icon", identifier: "", title: "", detail: "",
            frame: frame, element: AXUIElementCreateSystemWide()
        )
        target = FoldedPanelTarget(
            pid: icon.pid, launchDate: nil, bundleID: icon.bundleID,
            intent: .showMenu, action: axAction ?? "", frame: frame,
            hiddenBoundary: CGRect(x: 1000, y: 0, width: 12, height: 12),
            bands: [band], targetBandDisplayID: 1, separatorBandDisplayID: 1,
            element: icon.element, origin: origin,
            transport: axAction == nil ? .syntheticRightClick : .axAction
        )
        service.lifecycle = AXDispatchLifecycle(barrier: barrier)
        service.syntheticSender = sender
        service.isAXTrusted = { true }
        service.menuState = { .closed }
        service.processStatus = { _, _, _ in .same }
        service.frameReader = { _ in frame }
        service.activeDisplayIDs = { [1] }
        service.advertisedActionsReader = { _ in [axAction ?? (kAXPressAction as String)] }
        service.candidatesProvider = { _, _ in .items([icon]) }
        service.menuAttribute = { _, _ in nil }
        service.elementPID = { _ in icon.pid }
        service.positionWindow = { _, _ in nil }
        let tester = AXSyntheticHitTester()
        tester.setTimeout = { _, _ in }
        tester.hitReader = { _, _ in (nil, .failure) }
        tester.parentReader = { _ in nil }
        service.hitTester = tester
        service.performAX = { _, _ in XCTFail("unexpected AX action"); return .actionUnsupported }
        XCTAssertTrue(service.lifecycle.begin(token))
    }
}

/// Shared fixture geometry for panel-controller tests. The values describe a
/// synthetic notched screen; they are deliberately independent of the machine
/// running the tests.
@MainActor
extension XCTestCase {
    func panelTestGeometry() -> NotchPanelGeometry {
        let screen = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let metrics = NotchMetrics(
            left: 600,
            right: 840,
            top: screen.maxY,
            bottom: screen.maxY - 38
        )
        return NotchPanelGeometry(
            metrics: metrics,
            notchRect: NotchScreenReader.notchRect(metrics),
            screenFrame: screen,
            usableFrame: screen.insetBy(dx: 0, dy: 24),
            availableContentSize: CGSize(width: 600, height: 700)
        )
    }

    func panelTestRequest(
        collapsed: Bool = false,
        screens: [Rect]? = nil,
        bands: [MenuBarBand] = [],
        screen: Rect = Rect(x: 0, y: 0, width: 1440, height: 900),
        screenName: String = "test",
        selectedDisplayID: UInt32 = 1,
        notch: CGRect = .zero,
        arrow: CGRect = CGRect(x: 1200, y: 870, width: 24, height: 24),
        separator: CGRect? = nil
    ) -> FoldedPanelRequest {
        FoldedPanelRequest(
            screens: screens ?? [screen],
            bands: bands,
            screen: screen,
            screenName: screenName,
            selectedDisplayID: selectedDisplayID,
            notch: notch,
            arrow: arrow,
            separator: separator,
            collapsed: collapsed
        )
    }

    func panelTestBand(
        displayID: UInt32 = 1,
        displayName: String = "Test",
        screen: Rect,
        bandRect: Rect,
        notch: Rect? = nil
    ) -> MenuBarBand {
        MenuBarBand(
            displayID: displayID,
            displayName: displayName,
            displayRect: screen,
            bandRect: bandRect,
            notchRect: notch
        )
    }

    func panelTestItem(
        id: String,
        bundleID: String = "com.example.app",
        appName: String = "App",
        hostPID: Int32 = 1,
        launchDate: Date? = nil,
        identityConfirmed: Bool = true,
        anchor: FoldedPanelElementIdentity? = nil,
        isUnderNotch: Bool = false,
        isDuplicateID: Bool = false,
        canOpenDirectly: Bool = true,
        opensAfterExpansion: Bool = false,
        canVerifyWithPhysicalRightClick: Bool = false,
        bandDisplayID: UInt32? = 1,
        topology: String = "t",
        generation: Int = 1
    ) -> FoldedPanelItem {
        FoldedPanelItem(
            id: id,
            hostPID: hostPID,
            launchDate: launchDate,
            identityConfirmed: identityConfirmed,
            anchor: anchor,
            bundleID: bundleID,
            appName: appName,
            title: "",
            detail: "",
            isUnderNotch: isUnderNotch,
            isDuplicateID: isDuplicateID,
            bundleOrdinal: 1,
            bundleCount: 1,
            canOpenDirectly: canOpenDirectly,
            opensAfterExpansion: opensAfterExpansion,
            canVerifyWithPhysicalRightClick: canVerifyWithPhysicalRightClick,
            bandDisplayID: bandDisplayID,
            capturedAt: Date(),
            topology: topology,
            generation: generation
        )
    }
}
