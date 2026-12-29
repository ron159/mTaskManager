#if !SWIFTUI_PANEL
import AppKit
import TaskCore

@MainActor
func checkPlacement() throws {
    let size = ActivityPanelController.size
    for screen in [NSRect(x: 0, y: 0, width: 1440, height: 900),
                   NSRect(x: -1920, y: -340, width: 1920, height: 1080)] {
        for x in [screen.minX + 12, screen.midX, screen.maxX - 12] {
            let button = NSRect(x: x - 11, y: screen.maxY - 28, width: 22, height: 26)
            let frame = ActivityPopover.frame(below: button, in: screen, size: size)
            guard screen.contains(frame), frame.maxY == button.minY - 5,
                  frame.minX <= x, frame.maxX >= x,
                  x != screen.midX || frame.midX == x else { throw Failure("Invalid menu position") }
        }
    }
}

private extension NSView {
    // Never search inside an app cell for controls to activate.
    func find<T: NSView>(_ type: T.Type, where matches: (T) -> Bool = { _ in true }) -> T? {
        if self is ActivityCell { return nil }
        if let view = self as? T, matches(view) { return view }
        for child in subviews {
            if let view = child.find(type, where: matches) { return view }
        }
        return nil
    }
}

@MainActor
private func checkPanelCorners(_ content: NSView) throws {
    guard let panel = content as? NSVisualEffectView, panel.window?.isOpaque == false,
          let mask = panel.maskImage, let image = mask.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        throw Failure("Missing rounded material mask on transparent panel")
    }
    let pixels = NSBitmapImageRep(cgImage: image)
    for x in [0, image.width / 2, image.width - 1] {
        for y in [0, image.height / 2, image.height - 1] {
            let corner = x != image.width / 2 && y != image.height / 2
            guard pixels.colorAt(x: x, y: y)?.alphaComponent == (corner ? 0 : 1) else {
                throw Failure("Unexpected panel mask opacity at (\(x), \(y))")
            }
        }
    }
}

@MainActor
private func checkRows(_ table: NSTableView, _ rows: [Activity]) throws {
    if rows.isEmpty && table.numberOfRows == 0 { return }
    let range = table.rows(in: table.visibleRect)
    guard table.numberOfRows == rows.count, range.length > 0, NSMaxRange(range) <= rows.count else {
        throw Failure("Expected \(rows.count) rows, found \(table.numberOfRows), visible \(range)")
    }
    for index in range.location..<NSMaxRange(range) {
        guard let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ActivityCell else {
            throw Failure("Missing visible app cell \(index)")
        }
        let row = rows[index]
        let fields = cell.subviews.compactMap { $0 as? NSTextField }.filter { $0.alignment == .right }
            .sorted { $0.frame.minX < $1.frame.minX }
        let buttons = cell.subviews.compactMap { $0 as? NSButton }.sorted { $0.frame.minX < $1.frame.minX }
        let expected = [MetricText.cpu(row.usage?.cpuPercent), MetricText.memory(row.usage?.footprintBytes)]
        guard fields.map(\.stringValue) == expected,
              buttons.count == 2, buttons.allSatisfy({ $0.accessibilityLabel()?.isEmpty == false && $0.action != nil }),
              buttons[0].toolTip?.hasSuffix("PID \(row.pid)") == true, buttons[1].isEnabled == row.canQuit,
              buttons[0].frame.maxX <= fields[0].frame.minX, fields[0].frame.maxX <= fields[1].frame.minX,
              fields[1].frame.maxX <= buttons[1].frame.minX else {
            throw Failure("Invalid readings, accessibility, buttons or layout for row \(index)")
        }
    }
}

@MainActor
func checkInteraction(in content: NSView?, model: ActivityModel) async throws {
    guard let content, let window = content.window, let table = content.find(NSTableView.self),
          let search = content.find(NSButton.self, where: { $0.accessibilityLabel() == "搜索应用" }) else {
        throw Failure("Missing panel controls")
    }
    try checkPanelCorners(content)
    try checkRows(table, model.rows)
    let last = table.numberOfRows - 1
    for index in [last, 0] {
        table.scrollRowToVisible(index)
        try await Task.sleep(for: .milliseconds(150))
        guard table.visibleRect.intersects(table.rect(ofRow: index)) else { throw Failure("Scroll failed") }
        try checkRows(table, model.rows)
    }
    print("Checked visible cells, readings, action labels and layout across \(table.numberOfRows) rows")

    guard let cell = table.view(atColumn: 0, row: 0, makeIfNecessary: false) as? ActivityCell,
          let focus = cell.subviews.compactMap({ $0 as? NSButton }).first,
          window.makeFirstResponder(focus), window.firstResponder === focus else {
        throw Failure("Cannot focus the app switch button")
    }
    guard model.holdOrder else { throw Failure("Keyboard focus did not pause reordering") }

    // Deliver these events only to the test popover's own window.
    func key(_ text: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                          timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, characters: text,
                                          charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else {
            throw Failure("Could not construct key event")
        }
        return event
    }
    guard try window.performKeyEquivalent(with: key("f", code: 3, modifiers: .command)),
          let field = content.find(NSSearchField.self), let editor = field.currentEditor(),
          window.firstResponder === editor, let first = model.rows.first else {
        throw Failure("Cmd-F did not focus the search field")
    }
    for query in [String(first.pid), first.name, UUID().uuidString, "", String(first.pid)] {
        field.stringValue = query
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        try await Task.sleep(for: .milliseconds(100))
        try checkRows(table, model.rows.filter { $0.matches(query) })
    }
    guard !model.holdOrder else { throw Failure("Order remained paused with focus in search") }
    window.sendEvent(try key("\u{1b}", code: 53))
    try await Task.sleep(for: .milliseconds(100))
    guard window.isVisible, field.isHidden || field.window == nil else { throw Failure("Esc did not cancel search") }
    try checkRows(table, model.rows)
    search.performClick(nil)
    guard content.find(NSSearchField.self) != nil else { throw Failure("Search button did not reopen search") }
    search.performClick(nil)
    guard content.find(NSSearchField.self) == nil else { throw Failure("Search button did not cancel search") }
    print("Search button, Cmd-F, PID and name, no matches, clear and Escape passed")

    var expected = model.order
    for column in [SortColumn.cpu, .cpu, .name, .memory] {
        guard let header = content.find(NSButton.self, where: { $0.title == column.title }) else {
            throw Failure("Missing sort header \(column.title)")
        }
        expected.select(column)
        header.performClick(nil)
        try await Task.sleep(for: .milliseconds(100))
        guard model.order == expected, ActivityModel().order == expected else {
            throw Failure("Sort changed incorrectly or did not persist")
        }
        try checkRows(table, model.rows)
    }
    print("Sort headers and direction changes passed")
    window.sendEvent(try key("\u{1b}", code: 53))
    try await Task.sleep(for: .milliseconds(100))
    guard !window.isVisible, model.rows.isEmpty else { throw Failure("Esc did not dismiss the popover") }
}
#endif
