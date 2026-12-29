import AppKit
import ServiceManagement
import TaskCore

private final class PanelView: NSVisualEffectView {
    // AppKit uses this mask for both the behind-window material and the window shadow.
    static let materialMask: NSImage = {
        let radius: CGFloat = 22
        let side = 2 * radius + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        return mask
    }()

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { nextResponder?.cancelOperation(self) }
        else { super.keyDown(with: event) }
    }
}

final class ActivityPanelController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    static let size = NSSize(width: 436, height: 512)
    private let model: ActivityModel
    private let loginItem: any LoginItemService
    private let dismiss: () -> Void
    private let heading = NSTextField(labelWithString: "应用活动")
    private let count = NSTextField(labelWithString: "")
    private let searchButton = NSButton()
    private var search: NSSearchField?
    private var headers: [NSButton] = []
    private let quitLabel = NSTextField(labelWithString: "退出")
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private var hovering = false
    private var rowFocused = false
    private let placeholder = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let statusIcon = NSImageView()
    private var rows: [Activity] = []
    private var peakCPU = 0.0
    private var peakMemory: UInt64 = 0

    init(model: ActivityModel, loginItem: any LoginItemService = SMAppService.mainApp, dismiss: @escaping () -> Void) {
        self.model = model
        self.loginItem = loginItem
        self.dismiss = dismiss
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = Self.size
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let panel = PanelView(frame: NSRect(origin: .zero, size: preferredContentSize))
        panel.material = .popover
        panel.blendingMode = .behindWindow
        panel.state = .active
        panel.maskImage = PanelView.materialMask
        view = panel
        buildHeader()
        buildTable()
        buildFooter()
        model.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(view)
    }

    private func buildHeader() {
        heading.font = .systemFont(ofSize: 17, weight: .bold)
        heading.frame = NSRect(x: 15, y: 15, width: 77, height: 24)
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        count.textColor = .secondaryLabelColor
        count.alignment = .center
        count.frame = NSRect(x: 95, y: 18, width: 34, height: 18)
        count.wantsLayer = true
        count.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        count.layer?.cornerRadius = 9
        view.addSubview(heading)
        view.addSubview(count)
        addTool(searchButton, x: 353, action: #selector(toggleSearch))
        searchButton.keyEquivalent = "f"
        searchButton.keyEquivalentModifierMask = .command
        updateSearchButton()
        let more = NSButton()
        more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "更多选项")
        more.toolTip = "更多选项"
        addTool(more, x: 391, action: #selector(options(_:)))

        for (index, column) in SortColumn.allCases.enumerated() {
            let button = NSButton(title: column.title, target: self, action: #selector(sort(_:)))
            button.isBordered = false
            button.tag = index
            button.imagePosition = .imageTrailing
            button.alignment = column == .name ? .left : .right
            button.font = .systemFont(ofSize: 12, weight: .medium)
            headers.append(button)
            view.addSubview(button)
        }
        quitLabel.font = .systemFont(ofSize: 12, weight: .medium)
        quitLabel.textColor = .secondaryLabelColor
        quitLabel.alignment = .right
        view.addSubview(quitLabel)
        updateHeaders()
    }

    private func addTool(_ button: NSButton, x: CGFloat, action: Selector) {
        let glass = NSGlassEffectView(frame: NSRect(x: x, y: 13, width: 28, height: 28))
        glass.cornerRadius = 14
        #if compiler(>=6.4)
        if #available(macOS 27, *) { glass.effectIsInteractive = true }
        #endif
        button.frame = glass.bounds
        button.isBordered = false
        button.title = ""
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        glass.contentView = button
        view.addSubview(glass)
    }

    private func updateHeaders() {
        for (index, button) in headers.enumerated() {
            let active = SortColumn.allCases[index] == model.order.column
            let symbol = model.order.descending ? "chevron.down" : "chevron.up"
            let tint: NSColor = active ? .controlAccentColor : .secondaryLabelColor
            button.contentTintColor = tint
            button.attributedTitle = NSAttributedString(string: button.title, attributes: [.foregroundColor: tint])
            button.image = active ? NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold)) : nil
            button.setAccessibilityValue(active ? (model.order.descending ? "降序" : "升序") : "")
        }
    }

    @objc private func sort(_ button: NSButton) {
        model.select(SortColumn.allCases[button.tag])
        updateHeaders()
    }

    private func buildTable() {
        scroll.frame = NSRect(x: 0, y: 85, width: 436, height: 384)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.style = .plain
        table.backgroundColor = .clear
        table.headerView = nil
        table.rowHeight = 48
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: .init("activity"))
        column.resizingMask = .autoresizingMask
        column.width = scroll.contentSize.width
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        scroll.documentView = table
        layoutHeaders()
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(layoutHeaders),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
        scroll.addTrackingArea(NSTrackingArea(rect: .zero, options: [
            .mouseEnteredAndExited, .inVisibleRect, .activeAlways
        ], owner: self))
        view.addSubview(scroll)
        for y in [80, 473] {
            let separator = NSBox(frame: NSRect(x: 16, y: y, width: 404, height: 1))
            separator.boxType = .separator
            view.addSubview(separator)
        }
        placeholder.frame = NSRect(x: 16, y: 266, width: 404, height: 22)
        placeholder.alignment = .center
        placeholder.textColor = .secondaryLabelColor
        view.addSubview(placeholder)
    }

    @objc private func layoutHeaders() {
        let right = scroll.contentSize.width - 13
        headers[0].frame = NSRect(x: 17, y: 52, width: right - 224, height: 26)
        headers[1].frame = NSRect(x: right - 207, y: 52, width: 73, height: 26)
        headers[2].frame = NSRect(x: right - 134, y: 52, width: 92, height: 26)
        quitLabel.frame = NSRect(x: right - 42, y: 57, width: 42, height: 18)
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        model.holdOrder = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        model.holdOrder = rowFocused
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let id = column?.identifier else { return nil }
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? ActivityCell ?? ActivityCell(frame: .zero)
        cell.identifier = id
        cell.focusChanged = { [weak self] focused in
            guard let self else { return }
            rowFocused = focused
            if focused { model.holdOrder = true }
            else {
                // Wait for Tab to transfer focus before allowing a reorder.
                DispatchQueue.main.async { [weak self] in
                    guard let self, view.window != nil else { return }
                    model.holdOrder = hovering || rowFocused
                }
            }
        }
        configure(cell, row: rows[row])
        return cell
    }

    private func configure(_ cell: ActivityCell, row: Activity) {
        cell.configure(row: row, pending: model.pending.contains(row.id), maxCPU: peakCPU, maxMemory: peakMemory,
                       activate: { [weak self] in
            if row.app.activate() { self?.dismiss() }
            else { self?.model.message("未能切换到 \(row.name)") }
        }, quit: { [weak self] in self?.model.quit(row) })
    }

    private func refresh() {
        let query = search?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let next = model.rows.filter { $0.matches(query) }
        let changed = !rows.elementsEqual(next, by: { $0.id == $1.id })
        rows = next
        peakCPU = rows.compactMap { $0.usage?.cpuPercent }.max() ?? 0
        peakMemory = rows.compactMap { $0.usage?.footprintBytes }.max() ?? 0
        count.stringValue = String(rows.count)
        placeholder.isHidden = !rows.isEmpty
        if rows.isEmpty {
            placeholder.stringValue = model.sampledAt == nil ? "正在读取应用…" :
                (query.isEmpty ? "没有运行中的应用" : "未找到匹配的应用")
        }
        if changed {
            table.reloadData()
            view.needsLayout = true
        } else {
            table.enumerateAvailableRowViews { [self] rowView, index in
                if rows.indices.contains(index), let cell = rowView.view(atColumn: 0) as? ActivityCell {
                    configure(cell, row: rows[index])
                }
            }
        }
        refreshStatus()
    }

    private func buildFooter() {
        statusIcon.frame = NSRect(x: 17, y: 486, width: 14, height: 14)
        statusIcon.contentTintColor = .secondaryLabelColor
        status.textColor = .secondaryLabelColor
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        status.lineBreakMode = .byTruncatingMiddle
        view.addSubview(statusIcon)
        view.addSubview(status)
        let monitor = NSButton(title: "活动监视器", target: self, action: #selector(openMonitor))
        monitor.frame = NSRect(x: 341, y: 480, width: 80, height: 26)
        monitor.bezelStyle = .inline
        monitor.isBordered = false
        monitor.alignment = .right
        monitor.font = .systemFont(ofSize: 11)
        monitor.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: nil)
        monitor.imagePosition = .imageLeading
        monitor.contentTintColor = .controlAccentColor
        monitor.attributedTitle = NSAttributedString(string: monitor.title, attributes: [.foregroundColor: NSColor.controlAccentColor])
        view.addSubview(monitor)
    }

    private func refreshStatus() {
        statusIcon.isHidden = model.notice != nil || model.sampledAt == nil
        let x: CGFloat = statusIcon.isHidden ? 15 : 35
        status.frame = NSRect(x: x, y: 485, width: 318 - x, height: 16)
        status.toolTip = model.notice
        if let notice = model.notice {
            status.stringValue = notice
        } else if let date = model.sampledAt {
            let symbol = model.holdOrder ? "lock" : "arrow.triangle.2.circlepath"
            statusIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            let label = model.holdOrder ? "顺序已固定" : "每 \(model.interval) 秒更新"
            status.stringValue = label + "   " + date.formatted(.dateTime.hour().minute().second())
        }
    }

    @objc private func openMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor"),
              NSWorkspace.shared.open(url) else {
            model.message("无法打开活动监视器")
            return
        }
        dismiss()
    }

    @objc private func toggleSearch() {
        if let search {
            view.window?.makeFirstResponder(view)
            search.removeFromSuperview()
            self.search = nil
        } else {
            let field = NSSearchField(frame: NSRect(x: 16, y: 13, width: 326, height: 28))
            field.placeholderString = "搜索应用或 PID"
            field.delegate = self
            search = field
            view.addSubview(field)
            view.window?.makeFirstResponder(field)
        }
        updateSearchButton()
        refresh()
    }

    private func updateSearchButton() {
        let visible = search != nil
        heading.isHidden = visible
        count.isHidden = visible
        let label = visible ? "取消搜索" : "搜索应用"
        searchButton.image = NSImage(systemSymbolName: visible ? "xmark" : "magnifyingglass", accessibilityDescription: label)
        searchButton.setAccessibilityLabel(label)
        searchButton.toolTip = visible ? label : "搜索应用或 PID (⌘F)"
    }

    func controlTextDidChange(_ notification: Notification) {
        refresh()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        toggleSearch()
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        if search != nil { toggleSearch() }
        else { dismiss() }
    }

    @objc private func options(_ sender: NSButton) {
        let point = NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.maxY : 0)
        makeOptionsMenu().popUp(positioning: nil, at: point, in: sender)
    }

    func makeOptionsMenu() -> NSMenu {
        let menu = NSMenu()
        let interval = NSMenu()
        menu.addItem(withTitle: "刷新间隔", action: nil, keyEquivalent: "").submenu = interval
        for seconds in [1, 2, 5] {
            let item = interval.addItem(withTitle: "每 \(seconds) 秒", action: #selector(changeInterval(_:)), keyEquivalent: "")
            item.target = self
            item.tag = seconds
            item.state = seconds == model.interval ? .on : .off
        }
        let login = menu.addItem(withTitle: "登录时启动", action: #selector(toggleLoginItem(_:)), keyEquivalent: "")
        login.target = self
        switch loginItem.status {
        case .enabled:
            login.state = .on
        case .notRegistered, .notFound:
            login.state = .off
        case .requiresApproval:
            login.state = .mixed
            login.title = "登录时启动（待批准）"
            login.toolTip = "点击取消登录时启动"
            menu.addItem(withTitle: "打开登录项设置…", action: #selector(openLoginSettings), keyEquivalent: "").target = self
        @unknown default:
            login.title = "打开登录项设置…"
            login.action = #selector(openLoginSettings)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "关于 mTaskManager", action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(withTitle: "退出 mTaskManager", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    @objc private func toggleLoginItem(_ item: NSMenuItem) {
        let enable = item.state == .off
        let action = enable ? "开启" : "关闭"
        do {
            switch try loginItem.setLoginItemEnabled(enable) {
            case .enabled where enable, .notRegistered where !enable:
                model.message("已\(action)登录时启动")
            case .requiresApproval:
                model.message("请从更多菜单打开登录项设置并允许 mTaskManager")
            default:
                model.message("未能确认登录项状态，请检查系统设置")
            }
        } catch {
            model.message("无法\(action)登录时启动：\(error.localizedDescription)")
        }
    }

    @objc private func openLoginSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    @objc private func changeInterval(_ item: NSMenuItem) {
        guard view.window?.isVisible == true else { return }
        UserDefaults.standard.set(item.tag, forKey: "refreshSeconds")
        model.startSampling()
    }

    @objc private func about() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        model.message("mTaskManager \(version) (\(build))  ·  应用活动")
    }
}
