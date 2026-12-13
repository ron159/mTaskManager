import AppKit
import ProcMetrics
#if SWIFTUI_PANEL
import SwiftUI
#endif

// The production C bridge reads ri_phys_footprint and the user + system CPU ticks.
private struct Sample {
    let time = mach_absolute_time()
    var counts = PMCounters()

    init() {
        let pid = getpid()
        precondition(pm_counters(pid, pm_identity(pid).startTime, &counts))
    }

    func log(_ label: String, since start: Sample? = nil) {
        var result = label + String(format: " footprint=%.2fMiB", Double(counts.footprintBytes) / 1_048_576)
        if let start {
            let cpu = 100 * Double(counts.cpuTicks - start.counts.cpuTicks) / Double(time - start.time)
            result += String(format: " CPU=%.3f%%", cpu)
        }
        print(result)
    }
}

@MainActor
private func run() async throws {
    let interaction = CommandLine.arguments.contains("--interaction")
    let domain = Bundle.main.bundleIdentifier
    if interaction && domain?.hasPrefix("local.mtaskmanager.panel.") != true {
        throw Failure("Missing isolated preferences domain")
    }
    defer {
        if interaction, let domain { UserDefaults.standard.removePersistentDomain(forName: domain) }
    }
    let model = ActivityModel()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    defer { NSStatusBar.system.removeStatusItem(item) }
    guard let button = item.button else { throw Failure("Missing status button") }
    button.image = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "Panel checks")
    try await Task.sleep(for: .milliseconds(600))

    var anchor: NSView = button
    var surrogate: NSWindow?
    defer { surrogate?.orderOut(nil) }
    let rect = button.window?.convertToScreen(button.convert(button.bounds, to: nil)) ?? .zero
    print("status item frame=\(String(describing: button.window?.frame)), button=\(rect)")
    if button.window?.frame.isEmpty != false || !NSScreen.screens.contains(where: { $0.frame.contains(rect) }) {
        // A fully transparent test anchor when the menu bar has no space for this extra.
        guard let screen = NSScreen.main else { throw Failure("No screen") }
        let bounds = NSRect(x: screen.frame.midX, y: screen.frame.maxY - 24, width: 24, height: 24)
        let host = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        host.alphaValue = 0
        host.ignoresMouseEvents = true
        host.orderBack(nil)
        surrogate = host
        anchor = host.contentView!
    }
    print("anchor=\(anchor === button ? "NSStatusItem" : "test NSView")")
    #if SWIFTUI_PANEL
    let host = NSPopover()
    host.behavior = .transient
    #else
    let host = ActivityPopover(model: model)
    if interaction {
        try checkPlacement()
        host.show(below: NSView())
        guard !host.isShown, host.popover == nil, model.sampledAt == nil else {
            throw Failure("Unanchored popup or background sampling")
        }
        if let screen = NSScreen.main, button.window?.frame.isEmpty == true, button.window?.isVisible == true {
            // Exercise the real status item while it still has no layout.
            // Only the click coordinate is supplied by this test.
            host.show(below: button, click: NSPoint(x: screen.frame.midX, y: screen.frame.midY))
            guard host.popover == nil else { throw Failure("Accepted a click outside the menu bar") }
            let click = NSPoint(x: screen.frame.maxX - 45, y: screen.frame.maxY - 8)
            host.show(below: button, click: click)
            host.popover?.ignoresMouseEvents = true
            try await Task.sleep(for: .milliseconds(600))
            guard let popup = host.popover, popup.parent === button.window, popup.isVisible,
                  screen.frame.contains(popup.frame), popup.frame.maxY < click.y,
                  popup.frame.maxX >= click.x, model.sampledAt != nil else {
                throw Failure("Status item with a delayed layout failed to expand")
            }
            print("Zero-height NSStatusItem with test click location: \(popup.frame)")
            host.close()
        }
    }
    #endif
    if !interaction { Sample().log("cold") }
    for cycle in 1...5 {
        let start = Sample()
        #if SWIFTUI_PANEL
        host.contentViewController = NSHostingController(rootView: ActivityPanel(model: model, dismiss: {}))
        model.startSampling()
        host.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        weak var popup = host
        #else
        host.show(below: anchor)
        weak var popup = host.popover
        #endif
        weak var controller: NSViewController?
        controller = popup?.contentViewController
        weak var content: NSView?
        content = controller?.view
        content?.window?.ignoresMouseEvents = true
        try await Task.sleep(for: .milliseconds(1400))
        #if !SWIFTUI_PANEL
        guard popup?.parent === anchor.window, popup?.canBecomeMain == false, popup?.isMovable == false,
              popup?.styleMask.contains(.titled) == false else { throw Failure("Detached menu panel") }
        #endif
        guard host.isShown, let frame = content?.window?.frame, !frame.isEmpty,
              content?.window?.isVisible == true else {
            throw Failure("No visible popup")
        }
        guard !model.rows.isEmpty, model.sampledAt != nil,
              model.rows.contains(where: { $0.usage?.cpuPercent != nil && $0.usage?.footprintBytes != nil }) else {
            throw Failure("Missing CPU or footprint")
        }
        if cycle == 1 { print("popover frame=\(frame)") }
        let source = anchor.window!.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        guard frame.minX <= source.midX, frame.maxX >= source.midX, abs(frame.maxY - source.minY) < 32 else {
            throw Failure("Popup is not below the anchor: \(frame) vs \(source)")
        }
        if interaction {
            #if !SWIFTUI_PANEL
            try await checkInteraction(in: content, model: model)
            #endif
        } else {
            let processes = model.rows.reduce(0) { $0 + ($1.usage?.processCount ?? 0) }
            Sample().log("show \(cycle) apps=\(model.rows.count) processes=\(processes)", since: start)
            host.close()
        }
        #if SWIFTUI_PANEL
        model.dismissPanel()
        host.contentViewController = nil
        #endif
        try await Task.sleep(for: .milliseconds(700))
        #if !SWIFTUI_PANEL
        guard host.popover == nil else { throw Failure("Closed popover retained by host") }
        #endif
        guard !host.isShown, model.sampledAt == nil, model.rows.isEmpty,
              controller == nil, content == nil else {
            throw Failure("Sampling or panel retained after dismissal")
        }
        if interaction {
            #if !SWIFTUI_PANEL
            Sample().log("after interaction")
            host.show(below: anchor)
            host.popover?.ignoresMouseEvents = true
            try await Task.sleep(for: .milliseconds(650))
            guard let menu = host.popover, menu.isVisible, menu.canBecomeKey, model.sampledAt != nil else {
                throw Failure("Menu unavailable after reopening")
            }
            // The background test application may have no foreground focus.
            menu.delegate?.windowDidResignKey?(Notification(name: NSWindow.didResignKeyNotification, object: menu))
            try await Task.sleep(for: .milliseconds(150))
            guard !host.isShown, menu.parent == nil, model.sampledAt == nil else {
                throw Failure("Menu retained after losing focus")
            }
            print("Reopen and resign-key handler passed")
            #endif
            print("Interaction checks passed")
            return
        }
        Sample().log("hide \(cycle) released=true")
    }
    let settled = Sample()
    try await Task.sleep(for: .seconds(10))
    Sample().log("idle 10s", since: settled)
    guard model.rows.isEmpty, model.sampledAt == nil else {
        throw Failure("Sampling restarted while closed")
    }
}

struct Failure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    do {
        try await run()
        exit(0)
    } catch {
        print("Panel check failed: \(error)")
        exit(1)
    }
}
app.run()
