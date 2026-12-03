import AppKit
import BarFoldProtocol
import SwiftUI

@MainActor
final class NotchPanelController: NSObject, NSWindowDelegate {
    private static let loadingSize = CGSize(width: 240, height: 56)
    private static let statusSize = CGSize(width: 340, height: 148)

    private struct Request {
        var geometry: NotchPanelGeometry
        var arrowMinX: Double?
        var screens: [Rect]
        var targetScreen: Rect
        var trigger: String
    }

    private(set) var window: NotchPanelWindow?
    let model = NotchPanelModel()

    private let actionService = NotchPanelActionService()
    private var hostingView: NSHostingView<NotchPanelView>?
    private var becameKey = false
    private var presentedAt = Date.distantPast
    private var screens: [Rect] = []
    private var notchRect: Rect?
    private var pointerTimer: Timer?
    private var outsideSince: Date?
    private var hasPointerEntered = false
    private var isLoading = false
    private var pendingAnchor: NSRect?
    private var loadDeadlineTimer: Timer?
    private var revealTimer: Timer?
    private var requestedAt = Date.distantPast
    private var outcomeReported = false
    private var trigger = "hover"
    private var lastRequest: Request?
    private var isPerformingAction = false
    private var actionToken = UUID()
    private var isClosing = false

    var isCollapsed: () -> Bool = { false }
    var isMenuOpen: () -> Bool = { MenuBarProbe.hasOpenMenu() }
    var onOutcome: ((NotchPanelLoadOutcome, Int) -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?

    var isVisible: Bool {
        window?.isVisible == true
    }

    /// True while a scan is pending or the window is visible. Auto-collapse
    /// must be held for both so a slow first scan cannot collapse the bar before
    /// the panel has a chance to appear.
    var isActive: Bool {
        isLoading || window != nil
    }

    func present(
        geometry: NotchPanelGeometry,
        arrowMinX: Double?,
        screens: [Rect],
        targetScreen: Rect,
        trigger: String
    ) {
        close(reason: "replace")

        becameKey = false
        isLoading = true
        requestedAt = Date()
        outcomeReported = false
        // Hover and arrow clicks start in the menu bar; a hotkey may fire while
        // the pointer is elsewhere, so it waits for the pointer to enter.
        hasPointerEntered = trigger != "hotkey"
        pendingAnchor = NotchScreenReader.panelFrame(
            for: geometry,
            contentSize: Self.loadingSize
        )
        self.trigger = trigger
        self.screens = screens
        self.notchRect = Rect(
            x: Double(geometry.notchRect.minX),
            y: Double(geometry.notchRect.minY),
            width: Double(geometry.notchRect.width),
            height: Double(geometry.notchRect.height)
        )
        lastRequest = Request(
            geometry: geometry,
            arrowMinX: arrowMinX,
            screens: screens,
            targetScreen: targetScreen,
            trigger: trigger
        )

        model.onChange = { [weak self] in
            self?.modelChanged()
        }
        startPointerTracking()
        startDeadline()
        startReveal()

        model.load(
            arrowMinX: arrowMinX,
            screens: screens,
            notch: self.notchRect,
            targetScreen: targetScreen
        )
    }

    func retryLoad() {
        guard let request = lastRequest, window != nil else { return }
        isLoading = true
        requestedAt = Date()
        outcomeReported = false
        pendingAnchor = NotchScreenReader.panelFrame(
            for: request.geometry,
            contentSize: Self.loadingSize
        )
        showWindow(size: Self.loadingSize, layout: nil, terminal: false)
        model.setMessage(nil)
        model.onChange = { [weak self] in
            self?.modelChanged()
        }
        startDeadline()
        model.load(
            arrowMinX: request.arrowMinX,
            screens: request.screens,
            notch: notchRect,
            targetScreen: request.targetScreen
        )
    }

    private func modelChanged() {
        switch model.state {
        case .ready:
            guard !isCollapsed() else {
                close(reason: "collapsed")
                return
            }
            guard let geometry = lastRequest?.geometry else { return }
            let layout = NotchPanelGridLayout.make(
                itemCount: model.items.count,
                available: geometry.availableContentSize
            )
            showWindow(size: layout.panelSize, layout: layout, terminal: true)
            if window != nil {
                report(.ready(count: model.items.count))
            }
        case .empty:
            if window != nil {
                close(reason: "empty")
            } else {
                finishPendingWithoutWindow()
            }
            report(.empty)
        case .permissionDenied:
            showWindow(size: Self.statusSize, layout: nil, terminal: true)
            report(.permissionDenied)
        case .timedOut:
            showWindow(size: Self.statusSize, layout: nil, terminal: true)
            report(.timedOut(milliseconds: elapsedMilliseconds))
        case .failed(let message):
            showWindow(size: Self.statusSize, layout: nil, terminal: true)
            report(.failed(message))
        case .idle, .loading:
            break
        }
    }

    /// `terminal == false` shows the loading shell but keeps the pending load
    /// alive: the 3s deadline, load token, pointer anchor and auto-collapse hold
    /// all remain until ready/empty/permissionDenied/timeout/close. A terminal
    /// call releases the pending state and is the only path allowed to cancel
    /// the deadline.
    private func showWindow(
        size: CGSize,
        layout: NotchPanelGridLayout.Result?,
        terminal: Bool
    ) {
        revealTimer?.invalidate()
        revealTimer = nil
        if terminal {
            loadDeadlineTimer?.invalidate()
            loadDeadlineTimer = nil
            pendingAnchor = nil
            isLoading = false
        }

        guard let request = lastRequest else { return }
        let frame = NotchScreenReader.panelFrame(
            for: request.geometry,
            contentSize: size
        )

        if let panel = window {
            hostingView?.rootView = makeRoot(layout: layout)
            panel.setFrame(frame, display: true)
            return
        }

        if trigger == "hover" {
            let pointer = NSEvent.mouseLocation
            let inAnchor = request.geometry.notchRect.contains(pointer)
            let inMenuBar = MenuBarGeometry.isInMenuBar(
                point: Point(x: Double(pointer.x), y: Double(pointer.y)),
                screens: ScreenMapping.descriptors,
                systemThickness: ScreenMapping.systemThickness
            )
            guard inAnchor || inMenuBar else {
                close(reason: "pointer-left")
                return
            }
        }

        presentedAt = Date()
        let hosting = NSHostingView(rootView: makeRoot(layout: layout))
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]

        let panel = NotchPanelWindow(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.animationBehavior = .none
        panel.contentView = hosting
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close(reason: "esc") }
        panel.setFrame(frame, display: true)

        hostingView = hosting
        window = panel
        panel.orderFrontRegardless()
        panel.makeKey()
        startPointerTracking()
    }

    private func makeRoot(layout: NotchPanelGridLayout.Result?) -> NotchPanelView {
        NotchPanelView(
            model: model,
            layout: layout,
            onActivate: { [weak self] item in self?.activate(item) },
            onClose: { [weak self] in self?.close(reason: "button") },
            onRetry: { [weak self] in self?.retryLoad() },
            onOpenAccessibilitySettings: { [weak self] in
                self?.onOpenAccessibilitySettings?()
            }
        )
    }

    func close(reason: String) {
        guard !isClosing else { return }
        isClosing = true
        defer { isClosing = false }
        isLoading = false
        pendingAnchor = nil
        hasPointerEntered = false
        outsideSince = nil
        loadDeadlineTimer?.invalidate()
        loadDeadlineTimer = nil
        revealTimer?.invalidate()
        revealTimer = nil
        pointerTimer?.invalidate()
        pointerTimer = nil
        isPerformingAction = false
        actionToken = UUID()
        lastRequest = nil
        if let panel = window {
            panel.delegate = nil
            panel.onCancel = nil
            panel.orderOut(nil)
            panel.contentView = nil
        }
        window = nil
        hostingView = nil
        model.onChange = nil
        model.reset()
    }

    private func finishPendingWithoutWindow() {
        guard isLoading else { return }
        isLoading = false
        pendingAnchor = nil
        loadDeadlineTimer?.invalidate()
        loadDeadlineTimer = nil
        revealTimer?.invalidate()
        revealTimer = nil
        pointerTimer?.invalidate()
        pointerTimer = nil
        outsideSince = nil
        lastRequest = nil
        model.onChange = nil
        model.reset()
    }

    private func cancelPendingLoad(reason: String) {
        if window != nil {
            close(reason: reason)
        } else {
            finishPendingWithoutWindow()
        }
    }

    private func handleTimeout() {
        guard isLoading || window != nil else { return }
        model.setTimedOut()
    }

    private var elapsedMilliseconds: Int {
        guard requestedAt != Date.distantPast else { return 0 }
        return max(0, Int(Date().timeIntervalSince(requestedAt) * 1000))
    }

    private func report(_ outcome: NotchPanelLoadOutcome) {
        guard !outcomeReported else { return }
        outcomeReported = true
        onOutcome?(outcome, elapsedMilliseconds)
    }

    private func startDeadline() {
        loadDeadlineTimer?.invalidate()
        let deadline = Timer(timeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleTimeout()
            }
        }
        RunLoop.main.add(deadline, forMode: .common)
        loadDeadlineTimer = deadline
    }

    private func startReveal() {
        revealTimer?.invalidate()
        let timer = Timer(timeInterval: 0.15, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isLoading, self.window == nil else { return }
                self.showWindow(size: Self.loadingSize, layout: nil, terminal: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        revealTimer = timer
    }

    private func startPointerTracking() {
        pointerTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tickPointer()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    private func tickPointer() {
        // Permission can be revoked while the panel is already visible. Check
        // on the existing 0.25s timer, invalidate any in-flight load/action and
        // replace stale rows with the permission explanation. Never request
        // permission from here.
        if !AXIsProcessTrusted(), (window != nil || isLoading) {
            if model.state != .permissionDenied {
                isPerformingAction = false
                actionToken = UUID()
                model.setPermissionDenied()
            }
        }

        if isMenuOpen() {
            outsideSince = nil
            if !isPerformingAction {
                if window != nil {
                    close(reason: "menu")
                } else if isLoading {
                    cancelPendingLoad(reason: "menu")
                }
            }
            return
        }

        let point = NSEvent.mouseLocation
        let inMenuBar = MenuBarGeometry.isInMenuBar(
            point: Point(x: Double(point.x), y: Double(point.y)),
            screens: ScreenMapping.descriptors,
            systemThickness: ScreenMapping.systemThickness
        )

        if isLoading {
            guard trigger == "hover" else { return }
            let inPanel = window?.frame.contains(point) ?? false
            if inPanel || (pendingAnchor?.contains(point) ?? false) || inMenuBar {
                return
            }
            cancelPendingLoad(reason: "pointer-left")
            return
        }

        guard let window else { return }
        let inPanel = window.frame.contains(point)
        if inPanel || inMenuBar {
            hasPointerEntered = true
            outsideSince = nil
            return
        }

        // A hotkey-triggered panel can appear while the pointer is elsewhere.
        // Do not dismiss it before the pointer has ever entered the panel/menu
        // bar; after that, the normal outside delay applies.
        guard hasPointerEntered else { return }
        if let outsideSince {
            if Date().timeIntervalSince(outsideSince) >= 2 {
                close(reason: "outside")
            }
        } else {
            outsideSince = Date()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        becameKey = true
    }

    func windowDidResignKey(_ notification: Notification) {
        guard becameKey,
              Date().timeIntervalSince(presentedAt) > 0.2 else { return }
        close(reason: "resign")
    }

    private func activate(_ item: NotchPanelItem) {
        guard window != nil, !isPerformingAction else { return }
        guard AXIsProcessTrusted() else {
            model.setPermissionDenied()
            return
        }
        guard item.capability.canOpenMenu else {
            if let reason = item.unavailableReason {
                model.setMessage(reason)
            }
            return
        }

        isPerformingAction = true
        let token = UUID()
        actionToken = token
        model.setMessage(L10n.t("正在打开真实菜单…", "Opening the real menu…"))

        let service = actionService
        let screens = self.screens
        let notch = notchRect
        Task.detached(priority: .userInitiated) {
            let outcome = service.activate(item: item, screens: screens, notch: notch)
            await MainActor.run { [weak self] in
                guard let self, self.actionToken == token, self.window != nil else { return }
                self.isPerformingAction = false
                switch outcome {
                case .activated:
                    // The target app owns the menu/popup and its position. Close
                    // our panel so the real UI can take focus.
                    self.close(reason: "menu")
                case .blocked(let message), .failed(let message):
                    self.model.setMessage(message)
                }
            }
        }
    }
}
