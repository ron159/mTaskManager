import AppKit
import TaskCore

// Only this check's own child receives quit requests. It cancels once, then accepts.
final class FixtureDelegate: NSObject, NSApplicationDelegate {
    var cancelled = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if cancelled { return .terminateNow }
        cancelled = true
        let marker = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("cancelled")
        FileManager.default.createFile(atPath: marker.path, contents: nil)
        return .terminateCancel
    }
}

struct CheckFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

@MainActor
func runCheck(identifier: String) async throws {
    let work = URL(fileURLWithPath: CommandLine.arguments[0])
        .deletingLastPathComponent().resolvingSymlinksInPath()
    let bundle = work.appendingPathComponent("Fixture.app", isDirectory: true)
    let launch = NSWorkspace.OpenConfiguration()
    launch.activates = false
    launch.addsToRecentItems = false
    launch.promptsUserIfNeeded = false
    launch.createsNewApplicationInstance = true
    launch.arguments = ["--fixture"]
    let app = try await NSWorkspace.shared.openApplication(at: bundle, configuration: launch)
    let pid = app.processIdentifier
    for _ in 0..<100 {
        if app.isFinishedLaunching { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    guard app.isFinishedLaunching, !app.isTerminated, app.bundleIdentifier == identifier,
          app.bundleURL?.resolvingSymlinksInPath().path == bundle.path else {
        throw CheckFailure("Could not verify isolated fixture identity")
    }

    let sampler = ResourceSampler()
    let targets = [AppTarget(pid: pid, bundlePath: bundle.path)]
    let first = await sampler.sample(targets)[pid]
    try await Task.sleep(for: .milliseconds(500))
    let second = await sampler.sample(targets)[pid]
    guard let first, first.cpuPercent == nil, first.processCount == 2,
          first.memorySampleCount == 2, first.cpuSampleCount == 0, let second,
          second.startTime == first.startTime, second.startTime > 0,
          second.processCount == 2, second.memorySampleCount == 2, second.cpuSampleCount == 2,
          let cpu = second.cpuPercent, cpu.isFinite, cpu >= 0,
          let memory = second.footprintBytes, memory > 0 else {
        throw CheckFailure("Invalid sample for \(bundle.path): \(String(describing: first)), \(String(describing: second))")
    }
    print("Fixture PID \(pid) + helper, CPU \(cpu)%, footprint \(memory) bytes")

    let panel = ActivityModel()
    panel.startSampling()
    for _ in 0..<60 {
        if panel.rows.contains(where: { $0.app == app && $0.usage?.cpuPercent != nil }) { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    guard let row = panel.rows.first(where: { $0.app == app }),
          row.pid == pid, row.usage?.startTime == second.startTime,
          row.app.bundleIdentifier == identifier, row.app.bundleURL?.resolvingSymlinksInPath().path == bundle.path,
          row.canQuit, row.usage?.processCount == 2, row.usage?.cpuSampleCount == 2,
          row.matches(String(pid)) else { throw CheckFailure("Fixture missing from panel") }

    let coordinator = QuitCoordinator()
    guard !coordinator.canQuit(app, startTime: second.startTime &+ 1) else {
        throw CheckFailure("Mismatched process start time was accepted")
    }
    // Bind only the verified fixture. A refresh or change in sort order cannot retarget this cell.
    let cell = ActivityCell(frame: NSRect(x: 0, y: 0, width: 436, height: 48))
    panel.onChange = { [weak panel] in
        guard let panel else { return }
        cell.configure(row: row, pending: panel.pending.contains(app), maxCPU: cpu, maxMemory: memory,
                       activate: {}, quit: { [weak panel] in panel?.quit(row) })
    }
    panel.onChange?()
    guard let button = cell.subviews.compactMap({ $0 as? NSButton })
        .first(where: { $0.accessibilityLabel() == "退出 \(row.name)" }) else {
        throw CheckFailure("Fixture row has no quit button")
    }
    for expected in [QuitStatus.stillRunning, .terminated] {
        guard coordinator.canQuit(app, startTime: second.startTime), button.isEnabled, !button.isHidden else {
            throw CheckFailure("Fixture unavailable or ineligible")
        }
        button.performClick(nil)
        guard panel.pending == [app], !button.isEnabled, button.isHidden else {
            throw CheckFailure("Row did not enter the pending state for the fixture alone")
        }
        for _ in 0..<160 {
            if panel.pending.isEmpty { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard panel.pending.isEmpty else { throw CheckFailure("Fixture quit remained pending") }
        if expected == .stillRunning {
            let marker = work.appendingPathComponent("cancelled")
            guard !app.isTerminated, FileManager.default.fileExists(atPath: marker.path),
                  panel.rows.contains(where: { $0.app == app }), button.isEnabled, !button.isHidden else {
                throw CheckFailure("The fixture did not cancel the first quit request")
            }
        } else if !app.isTerminated || panel.rows.contains(where: { $0.app == app }) {
            throw CheckFailure("Fixture did not exit and leave the list")
        }
        print("Fixture row button: pending → \(expected)")
    }
    panel.dismissPanel()
    try await Task.sleep(for: .milliseconds(700))
    guard panel.sampledAt == nil, panel.rows.isEmpty else {
        throw CheckFailure("Sampling continued after closing the panel")
    }
    print("Panel sampling stopped after dismissal")
}

// The helper shares the app bundle and exits on EOF when its parent goes away.
if CommandLine.arguments.last == "--helper" {
    _ = FileHandle.standardInput.readDataToEndOfFile()
    exit(0)
}

let app = NSApplication.shared
if CommandLine.arguments.last == "--fixture" {
    let helper = Process()
    helper.executableURL = Bundle.main.executableURL
    helper.arguments = ["--helper"]
    helper.standardInput = Pipe()
    try helper.run()
    let delegate = FixtureDelegate()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { exit(2) }
    withExtendedLifetime((delegate, helper)) { app.run() }
} else if let identifier = CommandLine.arguments.last, identifier.hasPrefix("local.mtaskmanager.fixture.") {
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        do {
            try await runCheck(identifier: identifier)
            print("Live check passed")
            exit(0)
        } catch {
            print("Live check failed: \(error)")
            exit(1)
        }
    }
    app.run()
} else {
    exit(2)
}
