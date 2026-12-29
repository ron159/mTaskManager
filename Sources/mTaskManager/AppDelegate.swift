import AppKit
import ServiceManagement

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let panel = ActivityPopover()

    static func main() {
        if CommandLine.arguments.dropFirst().first == "--login-item" {
            exit(SMAppService.mainApp.runLoginItemCommand(Array(CommandLine.arguments.dropFirst(2))))
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let mainMenu = NSMenu()
        let appMenu = NSMenu()
        mainMenu.addItem(withTitle: "mTaskManager", action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: "退出 mTaskManager", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "编辑")
        mainMenu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = mainMenu

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.image = makeStatusIcon()
        button.toolTip = "mTaskManager · 应用活动"
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            statusItem.expandedInterfaceDelegate = self
            panel.didClose = { [weak self] in self?.statusItem.expandedInterfaceSession?.cancel() }
            return
        }
        #endif
        button.target = self
        button.action = #selector(toggle(_:))
    }

    @objc private func toggle(_ sender: NSStatusBarButton) {
        if panel.isShown { panel.close() }
        else { expand(sender) }
    }

    private func expand(_ button: NSStatusBarButton) {
        // A system-initiated expansion need not deliver a local mouse event.
        // Only use a pointer in the menu bar while the item has no frame.
        let fromKeyboard = NSApp.currentEvent?.type == .keyDown
        panel.show(below: button, click: fromKeyboard ? nil : NSEvent.mouseLocation)
    }
}

#if compiler(>=6.4)
@available(macOS 27, *)
extension AppDelegate: @MainActor NSStatusItemExpandedInterfaceDelegate {
    func statusItem(_ statusItem: NSStatusItem, didBegin session: NSStatusItemExpandedInterfaceSession) {
        if let button = statusItem.button { expand(button) }
        if !panel.isShown { session.cancel() }
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        panel.close()
    }
}
#endif
