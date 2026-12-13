import AppKit

// A nonactivating child of the status button's window. It never participates
// in window switching and can't be moved or detached from the menu bar.
private final class MenuDropDown: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class ActivityPopover: NSObject, NSWindowDelegate {
    private let model: ActivityModel
    private(set) var popover: NSPanel?
    private weak var anchor: NSView?
    private var outsideClick: Any?
    var didClose: (() -> Void)?
    var isShown: Bool { popover?.isVisible == true }

    init(model: ActivityModel = ActivityModel()) {
        self.model = model
    }

    static func frame(below button: NSRect, in screen: NSRect, size: NSSize) -> NSRect {
        let x = min(max(screen.minX + 8, button.midX - size.width / 2), screen.maxX - size.width - 8)
        return NSRect(x: x.rounded(), y: button.minY - size.height - 5, width: size.width, height: size.height)
    }

    private func frame(below button: NSView, size: NSSize) -> NSRect? {
        guard let window = button.window, window.isVisible, !window.frame.isEmpty else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) }) else {
            return nil
        }
        return Self.frame(below: rect, in: screen.frame, size: size)
    }

    private func clickFrame(_ point: NSPoint?) -> NSRect? {
        guard let point, let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return nil }
        let barHeight = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        let bottom = screen.frame.maxY - barHeight
        guard point.y >= bottom else { return nil }
        let rect = NSRect(x: point.x, y: bottom, width: 0, height: barHeight)
        return Self.frame(below: rect, in: screen.frame, size: ActivityPanelController.size)
    }

    func show(below button: NSView, click: NSPoint? = nil) {
        guard popover == nil, let parent = button.window, parent.isVisible,
              let frame = frame(below: button, size: ActivityPanelController.size) ?? clickFrame(click) else { return }
        let popup = MenuDropDown(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        popup.backgroundColor = .clear
        popup.isOpaque = false
        popup.hasShadow = true
        popup.isMovable = false
        popup.isExcludedFromWindowsMenu = true
        popup.collectionBehavior = [.transient, .fullScreenAuxiliary, .ignoresCycle]
        popup.animationBehavior = .none
        popup.hidesOnDeactivate = false
        popup.level = .popUpMenu
        popup.contentViewController = ActivityPanelController(model: model) { [weak self] in self?.close() }
        popup.delegate = self
        popover = popup
        anchor = button
        parent.addChildWindow(popup, ordered: .above)
        popup.makeKeyAndOrderFront(nil)
        guard popup.parent === parent, popup.isVisible else { close(); return }
        model.startSampling()
        // An accessory can show a menu without becoming the active app. In
        // that case an outside click need not generate a resign-key event.
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] _ in self?.close()
        }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(reposition), name: name, object: parent)
        }
    }

    @objc private func reposition() {
        guard let popover, let anchor, let frame = frame(below: anchor, size: popover.frame.size) else {
            close()
            return
        }
        popover.setFrameOrigin(frame.origin)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    func close() {
        guard let popup = popover else { return }
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
        NotificationCenter.default.removeObserver(self)
        popover = nil
        anchor = nil
        popup.delegate = nil
        model.dismissPanel()
        popup.orderOut(nil)
        popup.parent?.removeChildWindow(popup)
        popup.contentViewController = nil
        didClose?()
    }
}
