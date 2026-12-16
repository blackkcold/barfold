import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// A folded row whose only known disqualifier is the *predicted* notch must be
/// able to enter the existing temporary-expansion and live-verification path
/// from one complete physical right-click. The snapshot and identity gates
/// still run after that entry; this test forces a stale snapshot to prove the
/// panel reaches them instead of refusing at the prediction.
@MainActor
final class FoldedPanelPredictedNotchEntryTests: XCTestCase {
    func testPhysicalRightClickOnPredictedNotchRowReachesSnapshotValidation() {
        let controller = testController()
        let item = makeItem(folded: true, topology: "stale")
        controller.model.installItemsForTesting([item])
        var events: [String] = []
        controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }

        activatePhysical(item, on: controller)

        XCTAssertEqual(events, ["panel_activation_refused:stale"])
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertNil(controller.model.activeItemID)
    }

    func testValidPhysicalRightClickEstablishesHandoffThenCancels() {
        let controller = testController()
        let context = validContext()
        let item = makeItem(
            folded: true,
            topology: FoldedPanelModel.topologyKey(context)
        )
        controller.model.installItemsForTesting([item])
        var events: [String] = []
        controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }

        activatePhysical(item, on: controller)

        // This is the production positive entry: the item passed the predicted
        // gate and the model's snapshot/identity/trust checks, then established
        // the same handoff. Cancelling synchronously prevents a resolver call.
        XCTAssertTrue(controller.hasActiveHandoff)
        XCTAssertEqual(controller.model.activeItemID, item.id)

        controller.close(reason: "test")

        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertNil(controller.model.activeItemID)
        assertNoResolverSend(events)
    }

    func testClosingBeforeExpansionCannotReopenTheBarOrCancelTheNextRequest() async {
        let controller = testController()
        let item = makeNormalItem(topology: FoldedPanelModel.topologyKey(validContext()))
        controller.model.installItemsForTesting([item])
        var changes: [Bool] = []
        controller.setTemporaryCollapsed = { folded in
            changes.append(folded)
            return true
        }
        activatePhysical(item, on: controller)
        controller.close(reason: "button")
        let beforeRestart = changes
        controller.model.installItemsForTesting([item])
        controller.setTemporaryCollapsed = { folded in
            changes.append(folded)
            // A stale task would reach its cancellation branch after expansion.
            // The new transaction instead fails at the expansion itself.
            return folded || Task.isCancelled
        }
        XCTAssertNil(controller.controlActivate(itemID: item.id, intent: .showMenu, requestID: "next"))
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while controller.hasActiveHandoff && ContinuousClock.now < deadline {
            await Task.yield()
        }
        XCTAssertTrue(beforeRestart.isEmpty, "no expansion to restore yet")
        XCTAssertEqual(changes, [false])
        XCTAssertEqual(controller.controlActionRecord?.outcome?.stableCode, "expandFailed")
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testCloseWhileReadingBaselineCancelsBeforeDispatch() async throws {
        let (controller, item, service) = menuHandoff()
        var folds: [Bool] = []
        controller.setTemporaryCollapsed = { folds.append($0); return true }
        service.performAX = { _, _ in XCTFail("sent after closing"); return .actionUnsupported }
        var baselineReads = 0
        controller.readSurfaceWindows = { [unowned controller] _ in
            baselineReads += 1
            XCTAssertTrue(controller.orderedAside)
            XCTAssertFalse(controller.hasPendingRestoration)
            controller.close(reason: "button")
            return nil
        }
        try await runMenu(item, on: controller)
        XCTAssertEqual(baselineReads, 1)
        XCTAssertEqual(folds, [false, true])
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testChangedBandOrSnapshotDuringBaselineBlocksDispatch() async throws {
        for replaceSnapshot in [false, true] {
            let (controller, item, service) = menuHandoff()
            service.performAX = { _, _ in XCTFail("stale request"); return .actionUnsupported }
            controller.readSurfaceWindows = { [unowned controller] _ in
                if replaceSnapshot {
                    controller.model.installItemsForTesting([])
                } else {
                    var moved = self.resolveRequest()
                    moved.collapsed = false
                    moved.bands[0].notchRect = Rect(x: 980, y: 188, width: 120, height: 33)
                    controller.context = { moved }
                }
                return nil
            }
            try await runMenu(item, on: controller)
            XCTAssertEqual(controller.model.messageCode, replaceSnapshot ? "stale" : "topologyChanged")
            XCTAssertFalse(controller.orderedAside)
            XCTAssertFalse(controller.hasSurfaceHold)
            XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
        }
    }

    func testPhysicalMenuYieldsBeforeSendAndRestoresOnlyAfterLinkedClose() async throws {
        let (controller, item, service) = menuHandoff()
        var trace: [String] = []
        var reads = 0
        service.menuChildren = { _ in
            reads += 1
            if reads == 3 { return .unreadable }
            return .readable(hasMenu: reads == 2)
        }
        controller.readSurfaceWindows = { [unowned controller] pid in
            XCTAssertEqual(pid, 4242)
            XCTAssertTrue(controller.orderedAside)
            XCTAssertFalse(controller.hasPendingRestoration)
            trace.append("baseline")
            return nil
        }
        controller.setTemporaryCollapsed = { trace.append($0 ? "fold" : "expand"); return true }
        controller.onSurfaceHoldChanged = { pending, _ in trace.append(pending ? "hold" : "release") }
        controller.onPanelEvent = { name, _ in
            if name.hasPrefix("panel_surface_linked_") { trace.append(name) }
        }
        service.performAX = { _, action in
            XCTAssertEqual(action, kAXShowMenuAction as String)
            trace.append(action)
            return .success
        }
        try await runMenu(item, on: controller)
        XCTAssertEqual(reads, 4)
        XCTAssertEqual(trace, ["expand", "baseline", "AXShowMenu", "hold", "panel_surface_linked_open",
                               "panel_surface_linked_closed", "release", "fold"])
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testStaleObservationCannotPublishAfterManualRelease() async throws {
        let (controller, item, service) = menuHandoff()
        var reads = 0
        service.menuChildren = { _ in
            reads += 1
            return reads == 1 ? .readable(hasMenu: false) : .unreadable
        }
        service.performAX = { _, _ in .success }
        controller.processStatus = { [unowned controller] _ in
            if controller.hasSurfaceHold { controller.declareNativeSurfaceClosed() }
            return .same
        }
        try await runMenu(item, on: controller)
        XCTAssertEqual(controller.model.messageCode, "surfaceHoldCleared")
        XCTAssertEqual(controller.surfaceObservationDiagnostic, "none")
        XCTAssertFalse(controller.hasSurfaceHold)
    }

    func testLateWindowEvidenceCannotReopenRecoveryAfterManualRelease() async throws {
        let (controller, item, service) = menuHandoff()
        service.performAX = { _, _ in .success }
        var samples = 0
        controller.readSurfaceWindows = { [unowned controller] pid in
            samples += 1
            if samples == 2 { controller.declareNativeSurfaceClosed() }
            return SurfaceWindowSnapshot(targetPID: pid, visibleWindowIDs: [UInt32(samples)], menuWindowIDs: [])
        }
        try await runMenu(item, on: controller)
        XCTAssertEqual(samples, 2)
        XCTAssertEqual(controller.model.messageCode, "surfaceHoldCleared")
        XCTAssertFalse(controller.model.canRestoreFold)
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertFalse(controller.hasSurfaceHold)
    }

    func testRefusedMenuReturnsShelfWithoutSecondAttempt() async throws {
        let (controller, item, service) = menuHandoff()
        var calls = 0
        var stages: [String] = []
        controller.onPanelDiagnostic = { _, details in
            if let stage = details["stage"]?.stringValue { stages.append(stage) }
        }
        service.performAX = { _, _ in calls += 1; return .actionUnsupported }
        controller.readSurfaceWindows = { [unowned controller] _ in
            XCTAssertTrue(controller.orderedAside)
            return nil
        }
        try await runMenu(item, on: controller)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(stages, ["route", "send", "end"])
        XCTAssertFalse(controller.orderedAside)
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertEqual(controller.model.messageCode, "axError-25206")
        XCTAssertTrue(controller.model.isRowEnabled(item))
    }

    func testVisiblePressOnlyIconRelaysOnePairAndHoldsUntilLinkedClose() async throws {
        let (controller, item, service) = menuHandoff()
        let (_, pointer, events) = prepareRelay(controller, item, service)
        var reads = 0
        service.menuChildren = { _ in
            reads += 1
            return .readable(hasMenu: reads == 2)
        }
        var trace: [String] = []
        controller.setTemporaryCollapsed = { trace.append($0 ? "fold" : "expand"); return true }
        controller.readSurfaceWindows = { [unowned controller] _ in
            XCTAssertTrue(controller.orderedAside)
            trace.append("baseline")
            return nil
        }
        controller.onSurfaceHoldChanged = { pending, _ in
            if pending { XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .blocked) }
            trace.append(pending ? "hold" : "release")
        }
        events.onPost = { trace.append($0 == .rightMouseDown ? "down" : "up") }
        try await runMenu(item, on: controller)
        XCTAssertEqual(events.posts.map(\.0), [.rightMouseDown, .rightMouseUp])
        XCTAssertEqual(events.posts.map(\.1), [.cgSessionEventTap, .cgSessionEventTap])
        XCTAssertEqual(pointer.warpedTo, CGPoint(x: 1012, y: 202))
        XCTAssertEqual(trace, ["expand", "baseline", "down", "up", "hold", "release", "fold"])
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertTrue(controller.pendingSyntheticTokens.isEmpty)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testRelayOffersExplicitPermissionOnlyAfterTheActualSenderRefuses() async throws {
        let (controller, item, service) = menuHandoff()
        let (sender, pointer, events) = prepareRelay(controller, item, service)
        var checks = 0
        sender.preflight = { checks += 1; return false }
        try await runMenu(item, on: controller)
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(controller.model.messageCode, "eventAccessDenied")
        XCTAssertTrue(controller.model.canRequestEventSynthesisPermission)
        XCTAssertEqual(events.makeCount, 0)
        XCTAssertNil(pointer.warpedTo)
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertFalse(controller.orderedAside)
    }

    func testReenablingRelayBeforeResolutionDoesNotReviveTheOldGesture() async throws {
        let (controller, item, service) = menuHandoff()
        let (sender, pointer, events) = prepareRelay(controller, item, service)
        var enabled = true
        controller.isSyntheticRightClickEnabled = { enabled }
        var checks = 0
        sender.preflight = { checks += 1; return true }
        let task = try XCTUnwrap(controller.activateForTesting(
            item, intent: .showMenu, origin: .tilePhysicalRightClick
        ))
        // The user has already clicked, but the main-actor task has not run.
        enabled = false
        controller.setSyntheticRightClickEnabled(false)
        enabled = true
        controller.setSyntheticRightClickEnabled(true)
        await task.value
        XCTAssertEqual(checks, 0)
        XCTAssertNil(pointer.warpedTo)
        XCTAssertEqual(events.makeCount, 0)
        XCTAssertTrue(events.posts.isEmpty)
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testDisablingPanelAfterHandoffButBeforeClaimCancelsRelay() async throws {
        let (controller, item, service) = menuHandoff()
        let (sender, pointer, events) = prepareRelay(controller, item, service)
        var checks = 0
        sender.preflight = { checks += 1; return true }
        var disabled = false
        controller.onPanelEvent = { [unowned controller] event, _ in
            guard event == FoldedPanelDiagnostics.activationBudgetEvent else { return }
            XCTAssertTrue(controller.orderedAside)
            XCTAssertEqual(controller.pendingSyntheticTokens.count, 1)
            disabled = true
            controller.setDisplayEnabled(false)
        }
        try await runMenu(item, on: controller)
        XCTAssertTrue(disabled)
        XCTAssertEqual(checks, 0)
        XCTAssertNil(pointer.warpedTo)
        XCTAssertEqual(events.makeCount, 0)
        XCTAssertTrue(events.posts.isEmpty)
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertTrue(controller.pendingSyntheticTokens.isEmpty)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testRelayRechecksLiveConditionsAfterPointerPlacement() async throws {
        enum Change: CaseIterable {
            case hit, frame, addedDisplay, menu, action, permission, access, missingIcon, duplicate
            case changedWindow, missingWindow, wrongOwner
        }
        for change in Change.allCases {
            let (controller, item, service) = menuHandoff()
            let (sender, pointer, events) = prepareRelay(controller, item, service)
            let root = try XCTUnwrap(item.anchor?.element)
            let expected: String
            switch change {
            case .hit:
                let hit = try XCTUnwrap(service.hitTester as? AXSyntheticHitTester)
                hit.hitReader = { _, _ in pointer.warpedTo == nil ? (root, .success) : (nil, .failure) }
                expected = "hitUnavailable"
            case .frame:
                service.frameReader = { _ in
                    CGRect(x: pointer.warpedTo == nil ? 1000 : 1005, y: 190, width: 24, height: 24)
                }
                expected = "targetMoved"
            case .addedDisplay:
                service.activeDisplayIDs = { pointer.warpedTo == nil ? [1] : [1, 2] }
                expected = "topologyChanged"
            case .menu:
                service.menuState = { pointer.warpedTo == nil ? .closed : .open }
                expected = "menuOpen"
            case .action:
                service.advertisedActionsReader = { _ in
                    [pointer.warpedTo == nil ? kAXPressAction as String : kAXShowMenuAction as String]
                }
                expected = "advertisedActionsChanged"
            case .permission:
                sender.preflight = { pointer.warpedTo == nil }
                expected = "eventAccessDenied"
            case .access:
                service.isAXTrusted = { pointer.warpedTo == nil }
                expected = "permissionDenied"
            case .changedWindow, .missingWindow:
                service.positionWindow = { _, _ in
                    pointer.warpedTo == nil ? 4294967296 : (change == .changedWindow ? 77 : nil)
                }
                expected = "windowRouteUnverified"
            case .wrongOwner:
                service.elementPID = { _ in pointer.warpedTo == nil ? 4242 : 4243 }
                expected = "targetReplaced"
            case .missingIcon, .duplicate:
                let provider = try XCTUnwrap(service.candidatesProvider)
                service.candidatesProvider = { bundle, pid in
                    let result = provider(bundle, pid)
                    guard pointer.warpedTo != nil, case .items(let rows) = result else { return result }
                    return .items(change == .duplicate ? rows + rows : [])
                }
                expected = "targetReplaced"
            }
            try await runMenu(item, on: controller)
            XCTAssertEqual(controller.model.messageCode, expected, "\(change)")
            XCTAssertEqual(pointer.restoreCount, 1, "\(change)")
            XCTAssertTrue(events.posts.isEmpty, "\(change)")
            XCTAssertFalse(controller.hasSurfaceHold)
            XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
        }
    }

    func testUnboundPhysicalRightClickStopsBeforeYieldAndPermission() async throws {
        let (controller, item, service) = menuHandoff()
        controller.isSyntheticRightClickEnabled = { true }
        controller.setSyntheticRightClickEnabled(true)
        controller.requestEventAccess = { XCTFail("must not request permission"); return false }
        controller.readSurfaceWindows = { _ in XCTFail("no route to observe"); return nil }
        service.advertisedActionsReader = { _ in [kAXPressAction as String] }
        service.performAX = { _, _ in XCTFail("must not substitute AXPress"); return .actionUnsupported }
        var folds: [Bool] = []
        controller.setTemporaryCollapsed = { folds.append($0); return true }
        var stages: [String] = []
        controller.onPanelDiagnostic = { _, details in
            if let stage = details["stage"]?.stringValue { stages.append(stage) }
        }
        try await runMenu(item, on: controller)
        XCTAssertEqual(controller.model.messageCode, "windowRouteUnverified")
        XCTAssertEqual(folds, [false])
        XCTAssertTrue(stages.contains("refusal"))
        XCTAssertFalse(stages.contains("send"))
        XCTAssertFalse(controller.model.canRequestEventSynthesisPermission)
        XCTAssertFalse(controller.orderedAside)
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testMenuOpeningDuringFinalIconReadBlocksTheAction() async throws {
        let (controller, item, service) = menuHandoff()
        var menuOpen = false
        service.menuState = { menuOpen ? .open : .closed }
        service.frameReader = { _ in
            menuOpen = true
            return CGRect(x: 1000, y: 190, width: 24, height: 24)
        }
        service.performAX = { _, _ in XCTFail("sent while another menu was open"); return .actionUnsupported }
        try await runMenu(item, on: controller)
        XCTAssertTrue(menuOpen)
        XCTAssertEqual(controller.model.messageCode, "menuOpen")
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertEqual(AXDispatchBarrier.shared.foldDecision(), .allowed)
    }

    func testNonPhysicalActivationsKeepLegacyDiagnostics() {
        let controller = testController()
        let stale = makeItem(folded: true, topology: "stale")
        controller.model.installItemsForTesting([stale])
        var events: [String] = []
        var requestEvents = 0
        controller.onPanelEvent = { events.append("\($0):\($1)") }
        controller.onPanelDiagnostic = { _, _ in requestEvents += 1 }
        for origin in [
            FoldedPanelActionOrigin.tilePress,
            .tileControlClick,
            .retry,
            .controlCLI,
        ] {
            controller.activateForTesting(
                stale,
                intent: .showMenu,
                origin: origin
            )
        }
        XCTAssertEqual(events.count, 4)
        XCTAssertTrue(events.allSatisfy {
            $0 == "panel_activation_refused:predictedNotchRightClickOnly"
        })
        XCTAssertEqual(requestEvents, 0)

        let context = validContext()
        let normal = makeNormalItem(
            topology: FoldedPanelModel.topologyKey(context)
        )
        controller.model.installItemsForTesting([normal])
        var activation: String?
        controller.onActivation = { activation = $0 }
        controller.activateForTesting(normal, intent: .press, origin: .tilePress)
        XCTAssertTrue(controller.hasActiveHandoff)
        controller.close(reason: "test")
        XCTAssertEqual(activation, "test")
        XCTAssertEqual(requestEvents, 0)
    }

    func testPhysicalActivationRouteSharesRequestWithRefusalAndEnd() {
        let controller = testController()
        let stale = makeItem(folded: true, topology: "stale")
        controller.model.installItemsForTesting([stale])
        var route: [String: JSONValue]?
        var terminal: [String: JSONValue]?
        controller.onPanelDiagnostic = { event, details in
            guard event == FoldedPanelDiagnostics.requestEvent else { return }
            switch details["stage"]?.stringValue {
            case "route":
                route = details
            case "refusal", "end":
                terminal = details
            default:
                break
            }
        }

        controller.activateForTesting(
            stale,
            intent: .showMenu,
            origin: .tilePhysicalRightClick
        )
        XCTAssertEqual(route?["outcome"]?.stringValue, "routed")
        let first = route?["request"]?.stringValue ?? ""
        XCTAssertEqual(first.count, 8)
        XCTAssertEqual(terminal?["request"]?.stringValue, first)
        XCTAssertEqual(terminal?["stage"]?.stringValue, "refusal")
        XCTAssertEqual(terminal?["reason"]?.stringValue, "stale")
        XCTAssertEqual(terminal?["send"]?.stringValue, "notSent")

        route = nil
        terminal = nil
        let context = validContext()
        let normal = makeNormalItem(
            topology: FoldedPanelModel.topologyKey(context)
        )
        controller.model.installItemsForTesting([normal])
        controller.activateForTesting(
            normal,
            intent: .showMenu,
            origin: .tilePhysicalRightClick
        )
        XCTAssertTrue(controller.hasActiveHandoff)
        controller.close(reason: "test")
        XCTAssertEqual(route?["outcome"]?.stringValue, "routed")
        let second = route?["request"]?.stringValue ?? ""
        XCTAssertEqual(second.count, 8)
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(terminal?["request"]?.stringValue, second)
        XCTAssertEqual(terminal?["stage"]?.stringValue, "end")
        XCTAssertEqual(terminal?["reason"]?.stringValue, "test")
        XCTAssertEqual(
            terminal.map { Set($0.keys) },
            Set(["request", "stage", "reason"])
        )
    }

    func testRouterPendingIsTheOnlyRouteTruth() {
        var router = FoldedPanelInputRouter()
        let hit = makeEnabledHit()
        XCTAssertNil(router.pendingRightClickItemID)
        XCTAssertEqual(router.handle(event(.rightDown), hit: hit), .consume)
        XCTAssertEqual(router.pendingRightClickItemID, "icon-a")
        XCTAssertEqual(
            router.handle(event(.leftDown, control: true), hit: hit),
            .consume
        )
        XCTAssertNil(router.pendingRightClickItemID)
        XCTAssertEqual(router.handle(event(.rightDown), hit: hit), .consume)
        XCTAssertEqual(
            router.handle(event(.rightUp), hit: hit),
            .showMenu(itemID: "icon-a", origin: .tilePhysicalRightClick)
        )
        XCTAssertNil(router.pendingRightClickItemID)
    }

    func testRouteTerminalClassifiesCancelledAndNotStarted() {
        let hit = makeEnabledHit()
        var busy = hit
        busy.busy = true
        var disabled = hit
        disabled.itemEnabled = false
        disabled.rightClickEnabled = false
        var blank = hit
        blank.itemID = nil
        blank.itemEnabled = false
        blank.rightClickEnabled = false

        func check(
            _ event: FoldedPanelInputEventKind,
            _ action: FoldedPanelInputAction,
            _ hit: FoldedPanelInputHit,
            _ pending: String?,
            _ expected: FoldedPanelInputRouteTerminal?
        ) {
            XCTAssertEqual(
                FoldedPanelController.routeTerminal(
                    event: event,
                    action: action,
                    hit: hit,
                    pendingItemID: pending
                ),
                expected
            )
        }

        check(.rightUp, .consume, hit, "other", .cancelled("tileChanged"))
        check(.rightUp, .consume, busy, "icon-a", .cancelled("busy"))
        check(.rightUp, .consume, disabled, "icon-a", .cancelled("disabled"))
        check(.rightDown, .passThrough, busy, nil, .notStarted("busy"))
        check(.rightDown, .passThrough, blank, nil, nil)
    }

    func testSendDetailsUseRealAXOutcomesAndStableActionAllowlist() {
        let request = "12345678"
        let action = kAXShowMenuAction as String
        let cases: [(AXError, String, Bool)] = [
            (.success, "sent", true),
            (.actionUnsupported, "notSent", false),
            (.cannotComplete, "maybeSent", true),
        ]
        for (error, expected, hold) in cases {
            let details = FoldedPanelController.sendDetails(
                request: request,
                transport: .axAction,
                action: action,
                outcome: FoldedPanelActionService.outcome(for: error),
                hold: hold
            )
            XCTAssertEqual(details["send"]?.stringValue, expected)
            XCTAssertEqual(details["action"]?.stringValue, action)
            XCTAssertEqual(details["hold"]?.boolValue, hold)
            XCTAssertEqual(details["reason"] == nil, expected == "sent")
            XCTAssertNil(details["opened"])
        }
        let dynamic = FoldedPanelController.sendDetails(
            request: request,
            transport: .axAction,
            action: "com.example.dynamic.action",
            outcome: FoldedPanelActionService.outcome(for: .actionUnsupported),
            hold: false
        )
        XCTAssertNil(dynamic["action"])
    }

    func testExpandedPresentReusesFoldedPredictionAndEntersPhysicalCheck() {
        let controller = testController()
        // The panel is opened after hover has already expanded the bar. The old
        // snapshot was collected folded; `collapsed:false` here is not a live
        // measurement of the target.
        let folded = validContext(collapsed: true)
        let expanded = validContext(collapsed: false, separator: nil)
        // The cache key must not include the current collapsed state; otherwise
        // this transition would silently invalidate the snapshot.
        XCTAssertEqual(
            FoldedPanelModel.topologyKey(folded),
            FoldedPanelModel.topologyKey(expanded)
        )
        let row = makeRow(isUnderNotch: true)
        let snapshot = FoldedPanelSnapshot(
            rows: [row],
            capturedAt: Date(),
            topology: FoldedPanelModel.topologyKey(folded),
            generation: 1,
            notice: nil,
            noticeCode: nil
        )
        controller.model.installSnapshotForTesting(snapshot)
        controller.model.present(request: expanded)

        XCTAssertEqual(controller.model.items.count, 1)
        let item = controller.model.items[0]
        XCTAssertTrue(item.isUnderNotch)
        XCTAssertFalse(item.canOpenDirectly)
        XCTAssertFalse(item.opensAfterExpansion)
        // The prediction is reused from the folded snapshot; it is still not a
        // measured occlusion, so a complete physical right-click may enter the
        // existing live check.
        XCTAssertTrue(item.canVerifyWithPhysicalRightClick)

        var expansions: [Bool] = []
        controller.setTemporaryCollapsed = { expansions.append($0); return true }
        controller.context = { expanded }
        var events: [String] = []
        controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }

        activatePhysical(item, on: controller)

        XCTAssertTrue(controller.hasActiveHandoff)
        XCTAssertEqual(controller.model.activeItemID, item.id)
        XCTAssertTrue(expansions.isEmpty, "an already expanded bar must not expand again")

        controller.close(reason: "test")

        XCTAssertFalse(controller.hasActiveHandoff)
        assertNoResolverSend(events)
    }

    func testFoldedVerificationCallsTemporaryExpansionOnceAndStopsOnFailure() async {
        let controller = testController()
        let context = validContext()
        let item = makeItem(
            folded: true,
            topology: FoldedPanelModel.topologyKey(context)
        )
        controller.model.installItemsForTesting([item])
        var expansions: [Bool] = []
        controller.setTemporaryCollapsed = { expansions.append($0); return false }
        var events: [String] = []
        let failed = expectation(description: "expandFailed")
        controller.onPanelEvent = { event, code in
            events.append("\(event):\(code)")
            if event == "panel_activation_refused", code == "expandFailed" {
                failed.fulfill()
            }
        }

        activatePhysical(item, on: controller)
        await fulfillment(of: [failed], timeout: 1)

        XCTAssertEqual(expansions.first, false)
        XCTAssertEqual(expansions.filter { $0 == false }.count, 1)
        XCTAssertTrue(events.contains("panel_activation_refused:expandFailed"))
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertNil(controller.model.activeItemID)
        assertNoResolverSend(events)
    }

    func testHoldBlocksSecondActionDeclaresClosedWithoutResendThenAcceptsNextEntry() {
        let controller = testController()
        let context = validContext()
        let item = makeItem(
            folded: true,
            topology: FoldedPanelModel.topologyKey(context)
        )
        controller.model.installItemsForTesting([item])
        let fake = SurfaceProcessIdentity(
            pid: 4242,
            bundleID: "test.predicted",
            launchDate: nil
        )
        let settlement = controller.settleSendOutcome(
            .maybeSent(code: "test.maybeSent", message: "test"),
            itemID: item.id,
            identity: fake,
            intent: .showMenu,
            transactionAlive: true
        )
        XCTAssertEqual(settlement, .observing)
        XCTAssertTrue(controller.hasSurfaceHold)
        var events: [String] = []
        controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }

        activatePhysical(item, on: controller)
        XCTAssertEqual(events, ["panel_activation_refused:surfaceHoldBlocksNewAction"])
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertNil(controller.model.activeItemID)

        events.removeAll()
        controller.declareNativeSurfaceClosed()
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertTrue(events.contains("panel_surface_hold_cleared:userDeclaredClosed"))
        assertNoResolverSend(events)

        activatePhysical(item, on: controller)
        XCTAssertTrue(controller.hasActiveHandoff)
        XCTAssertEqual(controller.model.activeItemID, item.id)

        controller.close(reason: "test")
        XCTAssertFalse(controller.hasActiveHandoff)
    }

    func testNonPhysicalOriginsRemainBlockedAtThePredictedGate() {
        for origin in [
            FoldedPanelActionOrigin.tilePress,
            .tileControlClick,
            .keyboard,
            .voiceOver,
            .controlCLI,
            .retry,
        ] {
            let controller = testController()
            let item = makeItem(folded: true, topology: "stale")
            controller.model.installItemsForTesting([item])
            var events: [String] = []
            controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }

            controller.activateForTesting(
                item,
                intent: .showMenu,
                origin: origin
            )

            XCTAssertEqual(
                events,
                ["panel_activation_refused:predictedNotchRightClickOnly"],
                "\(origin) must not enter the physical-right-click verification path"
            )
            XCTAssertFalse(controller.hasActiveHandoff)
            XCTAssertNil(controller.model.activeItemID)
        }
    }

    func testPredictedOnlyAccessIsVerificationOnlyNotDirect() {
        let foldedPredicted = FoldedPanelItemAccess(
            isDuplicate: false,
            isUnderNotch: true,
            hasBand: true,
            hasIdentity: true,
            folded: true
        )
        XCTAssertFalse(foldedPredicted.canOpenDirectly)
        XCTAssertFalse(foldedPredicted.opensAfterExpansion)
        XCTAssertTrue(foldedPredicted.canVerifyWithPhysicalRightClick)

        // The snapshot was collected folded; a later expanded presentation must
        // not turn its prediction into a direct click or a measured claim.
        let expandedPredicted = FoldedPanelItemAccess(
            isDuplicate: false,
            isUnderNotch: true,
            hasBand: true,
            hasIdentity: true,
            folded: false
        )
        XCTAssertFalse(expandedPredicted.canOpenDirectly)
        XCTAssertFalse(expandedPredicted.opensAfterExpansion)
        XCTAssertTrue(expandedPredicted.canVerifyWithPhysicalRightClick)

        let unsafe = [
            FoldedPanelItemAccess(
                isDuplicate: true, isUnderNotch: true, hasBand: true,
                hasIdentity: true, folded: true
            ),
            FoldedPanelItemAccess(
                isDuplicate: false, isUnderNotch: true, hasBand: false,
                hasIdentity: true, folded: true
            ),
            FoldedPanelItemAccess(
                isDuplicate: false, isUnderNotch: true, hasBand: true,
                hasIdentity: false, folded: true
            ),
        ]
        for access in unsafe {
            XCTAssertFalse(access.canOpenDirectly)
            XCTAssertFalse(access.opensAfterExpansion)
            XCTAssertFalse(access.canVerifyWithPhysicalRightClick)
        }
    }

    func testPhysicalRightClickRouterAllowsVerificationButControlClickDoesNot() {
        let hit = FoldedPanelInputHit(
            windowNumber: 1,
            panelVisible: true,
            busy: false,
            itemID: "icon-a",
            itemEnabled: false,
            rightClickEnabled: true
        )
        var physical = FoldedPanelInputRouter()
        XCTAssertEqual(
            physical.handle(event(.rightDown), hit: hit),
            .consume
        )
        XCTAssertEqual(
            physical.handle(event(.rightUp), hit: hit),
            .showMenu(itemID: "icon-a", origin: .tilePhysicalRightClick)
        )

        var control = FoldedPanelInputRouter()
        XCTAssertEqual(
            control.handle(event(.leftDown, control: true), hit: hit),
            .passThrough
        )
        XCTAssertEqual(
            control.handle(event(.leftUp, control: false), hit: hit),
            .passThrough
        )
    }

    func testLiveGeometryStillRefusesUnderNotchAndAcceptsVisibleFrame() {
        let external = MenuBarBand(
            displayID: 2,
            displayName: "External",
            displayRect: Rect(x: 0, y: 0, width: 1920, height: 1080),
            bandRect: Rect(x: 0, y: 0, width: 1920, height: 30),
            notchRect: nil
        )
        let builtIn = MenuBarBand(
            displayID: 1,
            displayName: "Built-in",
            displayRect: Rect(x: 1920, y: 188, width: 1470, height: 956),
            bandRect: Rect(x: 1920, y: 188, width: 1470, height: 33),
            notchRect: Rect(x: 2566, y: 188, width: 179, height: 33)
        )
        let separator = CGRect(x: 3100, y: 190, width: 17, height: 22)
        let bands = [external, builtIn]

        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 2580, y: 190, width: 24, height: 24),
                separator: separator,
                bands: bands
            ),
            .underNotch
        )
        XCTAssertEqual(
            FoldedPanelTargetPolicy.check(
                target: CGRect(x: 3000, y: 190, width: 24, height: 24),
                separator: separator,
                bands: bands
            ),
            .reachable
        )
        XCTAssertEqual(
            SyntheticSendGate.decide(SyntheticSendFacts(underNotch: true)),
            .refuse(code: "targetUnderNotch")
        )
    }

    func testResolveRefusesSyntheticWithoutProvenWindowRoute() async throws {
        let element = AXUIElementCreateSystemWide()
        let item = makeItem(folded: true, topology: "", anchor: FoldedPanelElementIdentity(element))
        var request = resolveRequest()
        request.collapsed = false
        let boundary = try XCTUnwrap(request.separator)

        enum Expected {
            case blocked(String)
            case axShowMenu
        }
        typealias Scenario = (
            name: String,
            frame: CGRect,
            action: String,
            syntheticEnabled: Bool,
            root: AXUIElement?,
            expected: Expected
        )

        let visibleFrame = CGRect(x: 1000, y: 190, width: 24, height: 24)
        let coveredFrame = CGRect(x: 600, y: 190, width: 24, height: 24)
        let cases: [Scenario] = [
            ("visibleWithoutWindowRoute", visibleFrame, kAXPressAction, true, element, .blocked("windowRouteUnverified")),
            ("liveUnderNotch", coveredFrame, kAXPressAction, true, element, .blocked("targetUnderNotch")),
            ("targetReplaced", visibleFrame, kAXPressAction, true, nil, .blocked("targetReplaced")),
            ("relayOff", visibleFrame, kAXPressAction, false, element, .blocked("showMenuUnsupported")),
            ("axShowMenu", visibleFrame, kAXShowMenuAction, true, element, .axShowMenu),
        ]

        for scenario in cases {
            let sender = CountingSyntheticSender()
            let service = makeResolveService(
                frame: scenario.frame, root: scenario.root, sender: sender, action: scenario.action
            )
            let resolution = await service.resolveStable(
                item: item,
                request: request,
                boundary: boundary,
                intent: .showMenu,
                origin: .tilePhysicalRightClick,
                syntheticRightClickEnabled: scenario.syntheticEnabled
            )

            switch scenario.expected {
            case .blocked(let expectedCode):
                guard case .blocked(let code, _) = resolution else {
                    XCTFail("\(scenario.name): expected blocked \(expectedCode), got \(resolution)")
                    continue
                }
                XCTAssertEqual(code, expectedCode, scenario.name)
                if expectedCode == "windowRouteUnverified" {
                    let refusal = FoldedPanelController.refusalDetails(
                        code: code,
                        request: "12345678"
                    )
                    XCTAssertEqual(refusal["stage"]?.stringValue, "refusal")
                    XCTAssertEqual(refusal["send"]?.stringValue, "notSent")
                    XCTAssertNil(refusal["transport"])
                    XCTAssertNil(refusal["action"])
                }
            case .axShowMenu:
                guard case .ready(let target) = resolution else {
                    XCTFail("\(scenario.name): expected AXShowMenu target, got \(resolution)")
                    continue
                }
                XCTAssertEqual(target.transport, .axAction, scenario.name)
                XCTAssertEqual(target.action, kAXShowMenuAction as String, scenario.name)
                XCTAssertEqual(
                    FoldedPanelActionService.sendPlan(for: target),
                    .perform(kAXShowMenuAction as String),
                    scenario.name
                )
                service.advertisedActionsReader = { _ in [kAXPressAction as String] }
                service.performAX = { _, _ in XCTFail("menu action disappeared"); return .success }
                let token = UUID()
                XCTAssertTrue(service.lifecycle.begin(token))
                let stale = service.send(target, token: token, syntheticRightClickEnabled: true)
                guard case .notSent(let code, let message) = stale.outcome else { return XCTFail("stale AXShowMenu") }
                // Send-time failures restore an owned expansion, unlike resolver refusals.
                XCTAssertEqual(code, "advertisedActionsChanged")
                XCTAssertFalse(message.contains("保持展开") || message.contains("stays expanded"))
                XCTAssertFalse(stale.barrierClaimed)
                XCTAssertEqual(service.lifecycle.barrier.foldDecision(), .allowed)
            }
            XCTAssertEqual(sender.callCount, 0, scenario.name)
            XCTAssertEqual(sender.preflights, 0, scenario.name)
            XCTAssertEqual(sender.inputReads, 0, scenario.name)
        }
    }

    func testPhysicalMenuTargetsOnlyTheVerifiedButtonInsideThePinnedIcon() async throws {
        let root = AXUIElementCreateSystemWide()
        // Opaque handles only. Every AX read and the action are injected.
        let button = AXUIElementCreateApplication(Int32.max)
        let item = makeItem(folded: true, topology: "", anchor: FoldedPanelElementIdentity(root))
        let request = resolveRequest()
        let boundary = try XCTUnwrap(request.separator)
        let frame = CGRect(x: 1000, y: 190, width: 24, height: 24)
        let sender = CountingSyntheticSender()
        let service = makeResolveService(frame: frame, root: root, sender: sender)
        let neighbour = AXUIElementCreateApplication(Int32.max - 1)
        enum State: CaseIterable {
            case missing, ambiguous, replaced, wrongParent, wrongPID, wrongRole, disabled
            case moved, childMoved, disconnected, lostAction, rootNowHasMenu, stable
        }
        var state = State.stable
        service.elementPID = { _ in state == .wrongPID ? 4243 : 4242 }
        service.menuAttribute = { element, key in
            if CFEqual(element, root) {
                guard key == kAXChildrenAttribute, state != .missing else { return nil }
                if state == .ambiguous { return [button, neighbour] as CFArray }
                return [state == .replaced ? neighbour : button] as CFArray
            }
            switch key {
            case kAXParentAttribute: return state == .wrongParent ? neighbour : root
            case kAXEnabledAttribute: return state == .disabled ? kCFBooleanFalse : kCFBooleanTrue
            case kAXRoleAttribute: return (state == .wrongRole ? kAXMenuRole : kAXButtonRole) as CFString
            default: return nil
            }
        }
        service.advertisedActionsReader = {
            let menu = CFEqual($0, root) ? state == .rootNowHasMenu : state != .lostAction
            return [menu ? kAXShowMenuAction as String : kAXPressAction as String]
        }
        service.activeDisplayIDs = { state == .disconnected ? [2] : [1] }
        service.frameReader = {
            let moved = CFEqual($0, root) ? state == .moved : state == .childMoved
            return moved ? frame.offsetBy(dx: 10, dy: 0) : frame
        }
        var actions = [String]()
        service.performAX = { element, action in
            XCTAssertTrue(CFEqual(element, button))
            actions.append(action)
            return .cannotComplete
        }
        func resolve(_ origin: FoldedPanelActionOrigin, relay: Bool) async -> FoldedPanelTargetResolution {
            await service.resolveStable(
                item: item, request: request, boundary: boundary,
                intent: .showMenu, origin: origin, syntheticRightClickEnabled: relay
            )
        }
        let result = await resolve(.tilePhysicalRightClick, relay: true)
        guard case .ready(let target) = result else {
            return XCTFail("Missing the pinned button's AXShowMenu: \(result)")
        }
        XCTAssertEqual(target.transport, .axAction)
        XCTAssertTrue(CFEqual(target.element, button))
        guard case .ready(let native) = await resolve(.tilePhysicalRightClick, relay: false) else {
            return XCTFail("native menus must not require the synthetic opt-in")
        }
        XCTAssertTrue(CFEqual(native.element, button))
        guard case .blocked = await resolve(.controlCLI, relay: true) else {
            return XCTFail("CLI must not acquire a new menu target")
        }
        for scenario in State.allCases {
            state = scenario
            let token = UUID()
            XCTAssertTrue(service.lifecycle.begin(token))
            let sent = service.send(target, token: token, syntheticRightClickEnabled: true)
            if state == .stable {
                guard case .maybeSent = sent.outcome else { return XCTFail("lost uncertain delivery") }
                XCTAssertTrue(sent.barrierClaimed)
                service.settleBarrier(token: token, outcome: sent.outcome, claimed: sent.barrierClaimed)
            } else {
                guard case .notSent = sent.outcome else { return XCTFail("unsafe send: \(state)") }
                XCTAssertFalse(sent.barrierClaimed)
                XCTAssertEqual(service.lifecycle.barrier.foldDecision(), .allowed)
                XCTAssertTrue(actions.isEmpty)
            }
        }
        XCTAssertEqual(actions, [kAXShowMenuAction as String])
        XCTAssertEqual(sender.callCount, 0)
        XCTAssertEqual(sender.preflights, 0)
        XCTAssertEqual(sender.inputReads, 0)
    }

    func testSendStillRejectsTargetUnderNotchBeforeCallingFakeSender() throws {
        try assertSyntheticRefused(x: 600, code: "targetUnderNotch")
    }

    func testSendRefusesSyntheticWithoutProvenWindowRoute() throws {
        try assertSyntheticRefused(x: 1000, code: "windowRouteUnverified")
    }

    func testPermissionProbeCountsTheSendersActualPreflight() {
        let sender = CountingSyntheticSender()
        let lifecycle = AXDispatchLifecycle(barrier: AXDispatchBarrier())
        let token = UUID()
        XCTAssertTrue(lifecycle.begin(token))
        let result = sender.send(FoldedPanelSyntheticPlan(
            token: token, clickPoint: .zero, lifecycle: lifecycle,
            finalValidation: { XCTFail("permission was refused"); return .valid },
            isStillAuthorized: { true }
        ))
        XCTAssertEqual(sender.callCount, 1)
        XCTAssertEqual(sender.preflights, 1)
        XCTAssertEqual(sender.inputReads, 0)
        guard case .notSent(let code, _) = result else { return XCTFail("permission was refused") }
        XCTAssertEqual(code, "eventAccessDenied")
        XCTAssertEqual(lifecycle.barrier.foldDecision(), .allowed)
    }

    func testPhysicalMenuRechecksThePinnedIconAfterResolution() async throws {
        let root = AXUIElementCreateSystemWide()
        let request = resolveRequest()
        let item = makeItem(folded: true, topology: "", anchor: FoldedPanelElementIdentity(root))
        let frame = CGRect(x: 1000, y: 190, width: 24, height: 24)
        let sender = CountingSyntheticSender()
        let service = makeResolveService(frame: frame, root: root, sender: sender, action: kAXShowMenuAction)
        let result = await service.resolveStable(
            item: item, request: request, boundary: try XCTUnwrap(request.separator),
            intent: .showMenu, origin: .tilePhysicalRightClick
        )
        guard case .ready(let target) = result else { return XCTFail("expected pinned menu") }
        let pinned = MenuBarItemCatalog.MenuBarExtraTarget(
            pid: 4242, bundleID: item.bundleID, identifier: "", title: "", detail: "",
            frame: frame, element: root
        )
        var moved = pinned
        moved.frame.origin.x += 30
        var wrongOwner = pinned
        wrongOwner.pid = 4243
        var calls = 0
        service.performAX = { _, _ in calls += 1; return .success }
        for candidates in [[], [moved], [pinned, pinned], [wrongOwner], [pinned]] {
            service.candidatesProvider = { _, _ in .items(candidates) }
            let token = UUID()
            XCTAssertTrue(service.lifecycle.begin(token))
            let execution = service.send(target, token: token)
            let valid = candidates.count == 1 && candidates.first?.pid == 4242 && candidates.first?.frame == frame
            XCTAssertEqual(execution.barrierClaimed, valid)
            if valid { XCTAssertEqual(execution.outcome, .sent) }
            else if case .notSent = execution.outcome {} else { XCTFail("unverified icon was sent") }
            service.settleBarrier(token: token, outcome: execution.outcome, claimed: execution.barrierClaimed)
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(sender.callCount, 0)
    }

    private func assertSyntheticRefused(x: CGFloat, code: String) throws {
        let request = resolveRequest()
        let frame = CGRect(x: x, y: 190, width: 24, height: 24)
        let element = AXUIElementCreateSystemWide()
        let sender = CountingSyntheticSender()
        let service = makeResolveService(frame: frame, root: element, sender: sender)
        var candidateReads = 0
        service.candidatesProvider = { _, _ in candidateReads += 1; return .items([]) }
        let target = makeSyntheticTarget(
            frame: frame,
            boundary: try XCTUnwrap(request.separator),
            request: request,
            element: element
        )
        let barrier = service.lifecycle.barrier
        let token = UUID()
        XCTAssertTrue(service.lifecycle.begin(token))
        let execution = service.send(
            target,
            token: token,
            syntheticRightClickEnabled: true
        )
        guard case .notSent(let reason, _) = execution.outcome else {
            return XCTFail("expected \(code), got \(execution.outcome)")
        }
        XCTAssertEqual(reason, code)
        XCTAssertEqual(sender.callCount, 0)
        XCTAssertEqual(sender.preflights, 0)
        XCTAssertEqual(sender.inputReads, 0)
        XCTAssertEqual(candidateReads, 0)
        XCTAssertFalse(execution.barrierClaimed)
        XCTAssertEqual(barrier.foldDecision(), .allowed)
    }

    private func event(
        _ kind: FoldedPanelInputEventKind,
        control: Bool = false
    ) -> FoldedPanelInputEvent {
        FoldedPanelInputEvent(
            kind: kind,
            windowNumber: 1,
            controlPressed: control,
            physicalRightNumber: 11
        )
    }

    private func makeNormalItem(topology: String) -> FoldedPanelItem {
        panelTestItem(
            id: "normal",
            bundleID: "test.normal",
            appName: "Test",
            hostPID: 4242,
            canOpenDirectly: true,
            topology: topology
        )
    }

    private func makeEnabledHit() -> FoldedPanelInputHit {
        FoldedPanelInputHit(
            windowNumber: 1,
            panelVisible: true,
            busy: false,
            itemID: "icon-a",
            itemEnabled: true,
            rightClickEnabled: true
        )
    }

    private func activatePhysical(
        _ item: FoldedPanelItem,
        on controller: FoldedPanelController
    ) {
        controller.activateForTesting(
            item,
            intent: .showMenu,
            origin: .tilePhysicalRightClick
        )
    }

    private func assertNoResolverSend(_ events: [String]) {
        XCTAssertFalse(events.contains { $0.hasPrefix("panel_activation_timeout:") })
        XCTAssertFalse(events.contains { $0.hasPrefix("panel_synthetic_send:") })
        XCTAssertFalse(events.contains { $0.hasPrefix("panel_activation_unconfirmed:") })
    }

    private func prepareRelay(
        _ controller: FoldedPanelController, _ item: FoldedPanelItem, _ service: FoldedPanelActionService
    ) -> (FoldedPanelSyntheticSender, FakePointer, FakeEventMaker) {
        controller.isSyntheticRightClickEnabled = { true }
        controller.setSyntheticRightClickEnabled(true)
        controller.requestEventAccess = { XCTFail("no automatic permission request"); return false }
        service.advertisedActionsReader = { _ in [kAXPressAction as String] }
        service.performAX = { _, _ in XCTFail("no AX fallback"); return .actionUnsupported }
        let tester = AXSyntheticHitTester()
        tester.setTimeout = { _, _ in }
        tester.hitReader = { _, point in
            XCTAssertEqual(point, CGPoint(x: 1012, y: 202))
            return (item.anchor?.element, .success)
        }
        tester.parentReader = { _ in nil }
        service.hitTester = tester
        service.elementPID = { _ in 4242 }
        service.positionWindow = { point, band in
            XCTAssertEqual(point, CGPoint(x: 1012, y: 202))
            XCTAssertEqual(band.displayID, 1)
            return 4294967296
        }
        let sender = FoldedPanelSyntheticSender()
        let pointer = FakePointer()
        let events = FakeEventMaker()
        sender.preflight = { true }
        sender.inputState = { .clear }
        sender.pointer = pointer
        sender.events = events
        sender.stabilize = {}
        service.syntheticSender = sender
        return (sender, pointer, events)
    }

    private func menuHandoff() -> (FoldedPanelController, FoldedPanelItem, FoldedPanelActionService) {
        let root = AXUIElementCreateSystemWide()
        let service = makeResolveService(
            frame: CGRect(x: 1000, y: 190, width: 24, height: 24), root: root,
            sender: CountingSyntheticSender(), action: kAXShowMenuAction
        )
        service.lifecycle = .shared
        service.menuChildren = { _ in .readable(hasMenu: false) }
        let controller = testController(service)
        let request = resolveRequest()
        let item = makeItem(folded: true, topology: FoldedPanelModel.topologyKey(request),
                            anchor: FoldedPanelElementIdentity(root))
        controller.model.installItemsForTesting([item])
        var live = request
        controller.context = {
            defer { live.collapsed = false }
            return live
        }
        controller.readSurfaceWindows = { _ in nil }
        return (controller, item, service)
    }

    private func runMenu(_ item: FoldedPanelItem, on controller: FoldedPanelController) async throws {
        let task = try XCTUnwrap(controller.activateForTesting(
            item, intent: .showMenu, origin: .tilePhysicalRightClick
        ))
        await task.value
    }

    private func testController(_ service: FoldedPanelActionService = FoldedPanelActionService()) -> FoldedPanelController {
        let controller = FoldedPanelController(actionService: service)
        controller.processStatus = { _ in .same }
        controller.isAXTrusted = { true }
        controller.model.isAXTrusted = { true }
        controller.model.processStatus = { _, _, _ in .same }
        controller.setTemporaryCollapsed = { _ in true }
        controller.context = { [self] in validContext() }
        return controller
    }

    /// The production topology/entry context, built from memory only. The band
    /// and separator make `hiddenBoundary` non-nil so a valid request can reach
    /// the synchronous handoff; the test cancels it before the async task can
    /// call the service.
    private func validContext(
        collapsed: Bool = true,
        separator: CGRect? = CGRect(x: 1180, y: 2, width: 17, height: 20)
    ) -> FoldedPanelRequest {
        let screen = Rect(x: 0, y: 0, width: 1440, height: 900)
        let band = panelTestBand(
            screen: screen,
            bandRect: Rect(x: 0, y: 0, width: 1440, height: 24)
        )
        return panelTestRequest(
            collapsed: collapsed,
            bands: [band],
            screen: screen,
            arrow: CGRect(x: 1200, y: 2, width: 22, height: 20),
            separator: separator
        )
    }

    private func makeItem(
        folded: Bool,
        topology: String,
        anchor: FoldedPanelElementIdentity? = nil
    ) -> FoldedPanelItem {
        let access = FoldedPanelItemAccess(
            isDuplicate: false,
            isUnderNotch: true,
            hasBand: true,
            hasIdentity: true,
            folded: folded
        )
        return panelTestItem(
            id: "predicted-notch",
            bundleID: "test.predicted",
            appName: "Test",
            hostPID: 4242,
            anchor: anchor,
            isUnderNotch: true,
            canOpenDirectly: access.canOpenDirectly,
            opensAfterExpansion: access.opensAfterExpansion,
            canVerifyWithPhysicalRightClick: access.canVerifyWithPhysicalRightClick,
            topology: topology
        )
    }

    private func resolveRequest() -> FoldedPanelRequest {
        let screen = Rect(x: 0, y: 188, width: 1470, height: 956)
        let notch = CGRect(x: 566, y: 188, width: 179, height: 33)
        let band = panelTestBand(
            displayName: "Built-in",
            screen: screen,
            bandRect: Rect(x: 0, y: 188, width: 1470, height: 33),
            notch: Rect(x: 566, y: 188, width: 179, height: 33)
        )
        return panelTestRequest(
            collapsed: true,
            bands: [band],
            screen: screen,
            notch: notch,
            arrow: CGRect(x: 1120, y: 190, width: 22, height: 20),
            separator: CGRect(x: 1100, y: 190, width: 17, height: 20)
        )
    }

    private func makeResolveService(
        frame: CGRect,
        root: AXUIElement?,
        sender: CountingSyntheticSender,
        action: String = kAXPressAction
    ) -> FoldedPanelActionService {
        let service = FoldedPanelActionService()
        service.lifecycle = AXDispatchLifecycle(barrier: AXDispatchBarrier())
        service.syntheticSender = sender
        service.isAXTrusted = { true }
        service.menuState = { .closed }
        service.processStatus = { _, _, _ in .same }
        service.frameReader = { _ in frame }
        service.activeDisplayIDs = { [1] }
        service.advertisedActionsReader = { _ in [action] }
        service.menuAttribute = { _, _ in nil }
        service.elementPID = { _ in nil }
        service.positionWindow = { _, _ in nil }
        let tester = AXSyntheticHitTester()
        tester.setTimeout = { _, _ in }
        tester.hitReader = { _, _ in (nil, .failure) }
        tester.parentReader = { _ in nil }
        service.hitTester = tester
        service.candidatesProvider = { _, _ in
            guard let root else { return .items([]) }
            return .items([.init(
                pid: 4242, bundleID: "test.predicted", identifier: "", title: "", detail: "",
                frame: frame, element: root
            )])
        }
        return service
    }

    private func makeSyntheticTarget(
        frame: CGRect,
        boundary: CGRect,
        request: FoldedPanelRequest,
        element: AXUIElement
    ) -> FoldedPanelTarget {
        FoldedPanelTarget(
            pid: 4242,
            launchDate: nil,
            bundleID: "test.predicted",
            intent: .showMenu,
            action: "",
            frame: frame,
            hiddenBoundary: boundary,
            bands: request.bands,
            targetBandDisplayID: 1,
            separatorBandDisplayID: 1,
            element: element,
            origin: .tilePhysicalRightClick,
            transport: .syntheticRightClick
        )
    }

    private func makeRow(isUnderNotch: Bool) -> FoldedPanelRow {
        FoldedPanelRow(
            sourceID: "snapshot",
            hostPID: 4242,
            launchDate: nil,
            anchor: FoldedPanelElementIdentity(AXUIElementCreateSystemWide()),
            bundleID: "test.predicted",
            appName: "Test",
            title: "",
            detail: "",
            globalFrame: CGRect(x: 100, y: 2, width: 24, height: 24),
            identifier: "snapshot",
            isDuplicateID: false,
            isOnScreen: true,
            isUnderNotch: isUnderNotch,
            bandDisplayID: 1,
            bundleOrdinal: 1,
            bundleCount: 1,
            sourceOrdinal: 1
        )
    }
}
