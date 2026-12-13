import AppKit
import TaskCore

struct Activity: Identifiable {
    let app: NSRunningApplication
    let name: String
    let usage: AppUsage?
    let canQuit: Bool

    var id: NSRunningApplication { app }
    var pid: Int32 { app.processIdentifier }

    var scope: String {
        guard let usage else { return "无法读取" }
        if usage.memorySampleCount < usage.processCount {
            return "内存已读 \(usage.memorySampleCount)/\(usage.processCount)"
        }
        if usage.cpuSampleCount > 0 && usage.cpuSampleCount < usage.processCount {
            return "CPU 已读 \(usage.cpuSampleCount)/\(usage.processCount)"
        }
        return usage.processCount > 1 ? "\(usage.processCount) 个进程" : "仅主进程"
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedStandardContains(query) || String(pid).contains(query)
    }
}

@MainActor
final class ActivityModel {
    var onChange: (() -> Void)?
    private(set) var rows: [Activity] = []
    private(set) var sampledAt: Date?
    private(set) var pending: Set<NSRunningApplication> = []
    private(set) var notice: String?
    private(set) var order = ListOrder(
        column: SortColumn(rawValue: UserDefaults.standard.string(forKey: "column") ?? "") ?? .memory,
        descending: !UserDefaults.standard.bool(forKey: "ascending")
    )

    private let coordinator = QuitCoordinator()
    private var clearNotice: Task<Void, Never>?
    private var sampling: Task<Void, Never>?
    private var needsAppList = true
    var holdOrder = false {
        didSet {
            guard oldValue != holdOrder else { return }
            if !holdOrder { sortRows() }
            onChange?()
        }
    }

    func select(_ column: SortColumn) {
        order.select(column)
        UserDefaults.standard.set(order.column.rawValue, forKey: "column")
        UserDefaults.standard.set(!order.descending, forKey: "ascending")
        sortRows()
        onChange?()
    }

    private func sortRows() {
        let order = order
        rows.sort { a, b in
            switch order.column {
            case .cpu where a.usage?.cpuPercent != b.usage?.cpuPercent:
                return order.precedes(a.usage?.cpuPercent, b.usage?.cpuPercent)
            case .memory where a.usage?.footprintBytes != b.usage?.footprintBytes:
                return order.precedes(a.usage?.footprintBytes, b.usage?.footprintBytes)
            default:
                let result = a.name.localizedStandardCompare(b.name)
                if result == .orderedSame { return a.pid < b.pid }
                return order.column == .name && order.descending ? result == .orderedDescending : result == .orderedAscending
            }
        }
    }

    var interval: Int {
        let setting = UserDefaults.standard.integer(forKey: "refreshSeconds")
        return [1, 2, 5].contains(setting) ? setting : 2
    }

    func startSampling() {
        sampling?.cancel()
        sampling = Task { await observe(every: interval) }
    }

    private func observe(every seconds: Int) async {
        let sampler = ResourceSampler()
        let workspace = NSWorkspace.shared
        let changes = workspace.observe(\.runningApplications, options: []) { [weak self] _, _ in
            Task { @MainActor in self?.needsAppList = true }
        }
        defer { changes.invalidate() }
        var apps: [NSRunningApplication] = []
        var first = true
        while !Task.isCancelled {
            if first || needsAppList {
                needsAppList = false
                apps = workspace.runningApplications.filter {
                    $0.activationPolicy == .regular && $0.processIdentifier > 1 &&
                        $0 != .current && !$0.isTerminated
                }
            }
            let targets = apps.map { AppTarget(pid: $0.processIdentifier, bundlePath: $0.bundleURL?.path) }
            let readings = await sampler.sample(targets)
            guard !Task.isCancelled else { return }
            let old = Dictionary(uniqueKeysWithValues: rows.map { ($0.app, $0) })
            var next = apps.compactMap { app -> Activity? in
                guard !app.isTerminated else { return nil }
                let usage = readings[app.processIdentifier]
                let prior = old[app]
                let canQuit = prior?.usage?.startTime == usage?.startTime && prior?.canQuit == true
                    || coordinator.canQuit(app, startTime: usage?.startTime)
                return Activity(
                    app: app, name: app.localizedName ?? app.bundleIdentifier ?? "PID \(app.processIdentifier)",
                    usage: usage, canQuit: canQuit
                )
            }
            if holdOrder && !first {
                let positions = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.app, $0) })
                next.sort { positions[$0.app, default: .max] < positions[$1.app, default: .max] }
            }
            rows = next
            if first || !holdOrder { sortRows() }
            sampledAt = .now
            onChange?()
            // A quick second sample gives CPU values without a full refresh interval of delay.
            let delay: Duration = first ? .milliseconds(500) : .seconds(seconds)
            first = false
            do { try await Task.sleep(for: delay) } catch { return }
        }
    }
}

extension ActivityModel {
    func dismissPanel() {
        onChange = nil
        sampling?.cancel()
        sampling = nil
        rows = []
        sampledAt = nil
        holdOrder = false
    }

    func quit(_ row: Activity) {
        guard row.canQuit, !pending.contains(row.app),
              rows.contains(where: { $0.app == row.app && $0.usage?.startTime == row.usage?.startTime }),
              let sampledAt, Date.now.timeIntervalSince(sampledAt) < 7 else {
            message("数据已过期，请等待刷新")
            return
        }
        pending.insert(row.app)
        coordinator.requestQuit(row.app, startTime: row.usage?.startTime) { [weak self] status in
            guard let self else { return }
            if status != .sent { pending.remove(row.app) }
            switch status {
            case .sent: message("已请求 \(row.name) 退出")
            case .terminated, .relaunched:
                rows.removeAll { $0.app == row.app }
                message("\(row.name) 已" + (status == .terminated ? "退出" : "重新启动"))
            case .stillRunning: message("\(row.name) 仍在运行，可切回检查")
            case .failed: message("未能向 \(row.name) 发送请求")
            case .blocked: message("无法确认 \(row.name) 的退出权限或身份")
            }
        }
    }

    func message(_ value: String) {
        notice = value
        onChange?()
        clearNotice?.cancel()
        clearNotice = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.notice = nil
            self?.onChange?()
        }
    }
}
