import AppKit
import TaskCore

final class ActivityCell: NSTableCellView {
    var focusChanged: ((Bool) -> Void)?
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let scope = NSTextField(labelWithString: "")
    private let cpu = NSTextField(labelWithString: "")
    private let memory = NSTextField(labelWithString: "")
    private let switchButton = RowButton()
    private let quitButton = RowButton()
    private var spinner: NSProgressIndicator?
    private var cpuFraction = 0.0
    private var memoryFraction = 0.0
    private var hovering = false
    private var overQuit = false

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.imageScaling = .scaleProportionallyUpOrDown
        name.font = .systemFont(ofSize: 13, weight: .medium)
        scope.font = .systemFont(ofSize: 11)
        scope.textColor = .secondaryLabelColor
        for view in [icon, name, scope] {
            view.setAccessibilityElement(false) // Described by the switch button.
            addSubview(view)
        }
        for field in [cpu, memory] {
            field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            field.alignment = .right
            addSubview(field)
        }
        cpu.toolTip = "单核满载为 100%，多核可超过 100%。短横线表示暂无读数。"
        memory.toolTip = "已读进程的内存足迹之和，色条按当前列表的最大值缩放。"
        for button in [switchButton, quitButton] {
            button.title = ""
            button.isBordered = false
            button.target = button
            button.action = #selector(RowButton.invoke)
            addSubview(button)
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [
            .inVisibleRect, .activeAlways, .mouseEnteredAndExited, .mouseMoved
        ], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        hovering = false
        overQuit = false
        switchButton.resetTarget()
        quitButton.resetTarget()
        icon.image = nil
        spinner?.stopAnimation(nil)
        spinner?.removeFromSuperview()
        spinner = nil
    }

    override func layout() {
        super.layout()
        let right = bounds.width - 13
        let appEnd = right - 42 - 92 - 73
        switchButton.frame = NSRect(x: 17, y: 0, width: max(0, appEnd - 17), height: 48)
        icon.frame = NSRect(x: 17, y: 8, width: 32, height: 32)
        name.frame = NSRect(x: 57, y: 8, width: max(0, appEnd - 57), height: 17)
        scope.frame = NSRect(x: 57, y: 26, width: name.frame.width, height: 15)
        cpu.frame = NSRect(x: appEnd, y: 12, width: 75, height: 16)
        memory.frame = NSRect(x: cpu.frame.maxX, y: 12, width: 92, height: 16)
        quitButton.frame = NSRect(x: right - 28, y: 9, width: 28, height: 30)
        spinner?.frame = NSRect(x: right - 22, y: 16, width: 16, height: 16)
    }

    func configure(row: Activity, pending: Bool, maxCPU: Double, maxMemory: UInt64,
                   activate: @escaping () -> Void, quit: @escaping () -> Void) {
        let changed = switchButton.app != row.app || switchButton.startTime != row.usage?.startTime
        let detail = pending ? "等待退出…" : row.scope
        if switchButton.app != row.app {
            icon.image = row.app.icon ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
        }
        if changed || name.stringValue != row.name || scope.stringValue != detail {
            name.stringValue = row.name
            scope.stringValue = detail
            switchButton.toolTip = "切换到 \(row.name) · PID \(row.pid)"
            switchButton.setAccessibilityLabel("切换到 \(row.name)，\(detail)")
        }
        switchButton.bind(row, activate)
        cpu.stringValue = MetricText.cpu(row.usage?.cpuPercent)
        memory.stringValue = MetricText.memory(row.usage?.footprintBytes)
        cpuFraction = (row.usage?.cpuPercent ?? 0) / max(1, maxCPU)
        memoryFraction = MetricText.memoryFraction(row.usage?.footprintBytes, maximum: maxMemory)
        quitButton.bind(row, quit)
        let enabled = row.canQuit && !pending
        if changed || quitButton.isEnabled != enabled || quitButton.isHidden != pending {
            quitButton.isEnabled = enabled
            quitButton.isHidden = pending
            quitButton.toolTip = row.canQuit ? "退出 \(row.name)" : "受保护的应用或身份尚未确认"
            quitButton.setAccessibilityLabel(quitButton.toolTip)
            updateQuitImage()
        }
        if pending && spinner == nil {
            let progress = NSProgressIndicator()
            progress.style = .spinning
            progress.controlSize = .small
            addSubview(progress)
            progress.startAnimation(nil)
            spinner = progress
            needsLayout = true
        } else if !pending {
            spinner?.stopAnimation(nil)
            spinner?.removeFromSuperview()
            spinner = nil
        }
        needsDisplay = true
    }

    private func updateQuitImage() {
        let enabled = quitButton.isEnabled
        let symbol = enabled ? (overQuit ? "xmark.circle.fill" : "xmark.circle") : "lock"
        quitButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: enabled ? 16 : 12, weight: .regular))
        quitButton.contentTintColor = overQuit && enabled ? .systemRed : .secondaryLabelColor
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        if !hovering { hovering = true; needsDisplay = true }
        let inside = quitButton.frame.contains(convert(event.locationInWindow, from: nil))
        if inside != overQuit { overQuit = inside; updateQuitImage() }
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        overQuit = false
        updateQuitImage()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if hovering {
            NSColor.labelColor.withAlphaComponent(0.065).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 0), xRadius: 11, yRadius: 11).fill()
        }
        drawBar(end: cpu.frame.maxX - 2, fraction: cpuFraction, color: .systemBlue)
        drawBar(end: memory.frame.maxX - 2, fraction: memoryFraction, color: .systemTeal)
    }

    private func drawBar(end: CGFloat, fraction: Double, color: NSColor) {
        var bar = NSRect(x: end - 56, y: 32, width: 56, height: 3)
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        guard fraction > 0 else { return }
        bar.size.width *= min(1, fraction)
        color.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

// A refresh can reuse this cell between mouse-down and mouse-up.
private final class RowButton: NSButton {
    private(set) var app: NSRunningApplication?
    private(set) var startTime: UInt64?
    private var handler: (() -> Void)?
    private var pressed: (NSRunningApplication?, UInt64?)?

    override var acceptsFirstResponder: Bool { isEnabled && !isHidden }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        (superview as? ActivityCell)?.focusChanged?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        (superview as? ActivityCell)?.focusChanged?(false)
        return true
    }

    func resetTarget() {
        app = nil
        startTime = nil
        handler = nil
    }

    func bind(_ row: Activity, _ handler: @escaping () -> Void) {
        app = row.app
        startTime = row.usage?.startTime
        self.handler = handler
    }

    override func mouseDown(with event: NSEvent) {
        pressed = (app, startTime)
        super.mouseDown(with: event)
        pressed = nil
    }

    @objc func invoke() {
        if let pressed, pressed != (app, startTime) { return }
        if isEnabled { handler?() }
    }
}
