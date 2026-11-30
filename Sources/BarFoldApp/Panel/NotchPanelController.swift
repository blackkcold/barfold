import AppKit
import BarFoldProtocol
import SwiftUI

@MainActor
final class NotchPanelController: NSObject, NSWindowDelegate {
    private(set) var window: NotchPanelWindow?
    let model = NotchPanelModel()

    private let actionService = NotchPanelActionService()
    private var becameKey = false
    private var presentedAt = Date.distantPast
    private var screens: [Rect] = []
    private var notchRect: Rect?
    private var pointerTimer: Timer?
    private var outsideSince: Date?
    private var isLoading = false
    private var pendingAnchor: NSRect?
    private var loadDeadlineTimer: Timer?

    var isCollapsed: () -> Bool = { false }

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
        anchor: NSRect,
        notch: NSRect,
        arrowMinX: Double?,
        screens: [Rect],
        targetScreen: Rect
    ) {
        close(reason: "replace")

        becameKey = false
        isLoading = true
        pendingAnchor = anchor
        self.screens = screens
        self.notchRect = Rect(
            x: Double(notch.minX),
            y: Double(notch.minY),
            width: Double(notch.width),
            height: Double(notch.height)
        )
        model.onChange = { [weak self] in
            guard let self else { return }
            switch self.model.state {
            case .ready:
                guard !self.isCollapsed() else {
                    self.close(reason: "collapsed")
                    return
                }
                self.showWindow(anchor: anchor)
            case .empty, .permissionDenied, .failed:
                self.finishPendingWithoutWindow()
            case .idle, .loading:
                break
            }
        }

        startPointerTracking()
        loadDeadlineTimer?.invalidate()
        let deadline = Timer(timeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelPendingLoad(reason: "timeout")
            }
        }
        RunLoop.main.add(deadline, forMode: .common)
        loadDeadlineTimer = deadline

        model.load(
            arrowMinX: arrowMinX,
            screens: screens,
            notch: self.notchRect,
            targetScreen: targetScreen
        )
    }

    private func showWindow(anchor: NSRect) {
        guard window == nil else { return }
        loadDeadlineTimer?.invalidate()
        loadDeadlineTimer = nil
        pendingAnchor = nil
        let pointer = NSEvent.mouseLocation
        let inAnchor = anchor.contains(pointer)
        let inMenuBar = MenuBarGeometry.isInMenuBar(
            point: Point(x: Double(pointer.x), y: Double(pointer.y)),
            screens: ScreenMapping.descriptors,
            systemThickness: ScreenMapping.systemThickness
        )
        guard inAnchor || inMenuBar else {
            close(reason: "pointer-left")
            return
        }

        isLoading = false
        presentedAt = Date()

        let root = NotchPanelView(
            model: model,
            onActivate: { [weak self] item in self?.activate(item) },
            onClose: { [weak self] in self?.close(reason: "button") }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: anchor.size)
        hosting.autoresizingMask = [.width, .height]

        let panel = NotchPanelWindow(
            contentRect: anchor,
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
        panel.setFrame(anchor, display: true)

        window = panel
        panel.orderFrontRegardless()
        panel.makeKey()
        startPointerTracking()
    }

    func close(reason: String) {
        isLoading = false
        pendingAnchor = nil
        loadDeadlineTimer?.invalidate()
        loadDeadlineTimer = nil
        pointerTimer?.invalidate()
        pointerTimer = nil
        outsideSince = nil
        if let panel = window {
            panel.delegate = nil
            panel.onCancel = nil
            panel.orderOut(nil)
            panel.contentView = nil
        }
        window = nil
        model.onChange = nil
        model.reset()
    }

    private func finishPendingWithoutWindow() {
        guard isLoading else { return }
        isLoading = false
        pendingAnchor = nil
        loadDeadlineTimer?.invalidate()
        loadDeadlineTimer = nil
        pointerTimer?.invalidate()
        pointerTimer = nil
        outsideSince = nil
        model.onChange = nil
        model.reset()
    }

    private func cancelPendingLoad(reason: String) {
        finishPendingWithoutWindow()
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
        if MenuBarProbe.hasOpenMenu() {
            outsideSince = nil
            return
        }
        let point = NSEvent.mouseLocation
        let inMenuBar = MenuBarGeometry.isInMenuBar(
            point: Point(x: Double(point.x), y: Double(point.y)),
            screens: ScreenMapping.descriptors,
            systemThickness: ScreenMapping.systemThickness
        )
        if isLoading {
            if let pendingAnchor, pendingAnchor.contains(point) || inMenuBar {
                return
            }
            cancelPendingLoad(reason: "pointer-left")
            return
        }
        guard let window else { return }
        let inPanel = window.frame.contains(point)
        if inPanel || inMenuBar {
            outsideSince = nil
            return
        }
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
        guard window != nil else { return }
        model.setMessage(L10n.t("正在尝试打开…", "Trying to open…"))
        let service = actionService
        let screens = self.screens
        let notch = notchRect
        Task.detached(priority: .userInitiated) {
            let outcome = service.perform(item, screens: screens, notch: notch)
            await MainActor.run { [weak self] in
                guard let self, self.window != nil else { return }
                switch outcome {
                case .completed:
                    self.close(reason: "action")
                case .sentUnconfirmed:
                    self.model.setMessage(L10n.t(
                        "已发送一次操作，但未能确认菜单出现；未重试。",
                        "Sent one action but could not confirm a menu appeared; not retried."
                    ))
                case .blocked(let message), .failed(let message):
                    self.model.setMessage(message)
                }
            }
        }
    }
}
