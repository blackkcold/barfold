import AppKit

/// A borderless panel that can take keyboard focus without activating BarFold.
final class NotchPanelWindow: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Weak registry of the real tile views inside the panel.
///
/// It only turns a window point into an item id for the panel's local input
/// monitor. It is not an accessibility element, is not focusable and never
/// receives mouse events; the SwiftUI Button above it keeps its normal
/// behaviour.
@MainActor
final class FoldedPanelTileRegistry {
    private struct Entry {
        weak var view: NSView?
    }

    private var entries: [String: Entry] = [:]

    func register(_ itemID: String, view: NSView) {
        entries[itemID] = Entry(view: view)
    }

    func unregister(_ itemID: String, view: NSView) {
        guard let entry = entries[itemID], entry.view === view else { return }
        entries[itemID] = nil
    }

    func itemID(at point: NSPoint, in window: NSWindow) -> String? {
        for (itemID, entry) in entries {
            guard let view = entry.view,
                  view.window === window,
                  !view.isHiddenOrHasHiddenAncestor else { continue }
            let local = view.convert(point, from: nil)
            if view.bounds.contains(local) { return itemID }
        }
        return nil
    }

    func removeAll() {
        entries.removeAll()
    }
}
