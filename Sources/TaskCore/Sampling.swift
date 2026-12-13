import Darwin
import ProcMetrics

public struct AppTarget: Sendable {
    public let pid: Int32
    public let bundlePath: String?

    public init(pid: Int32, bundlePath: String?) {
        self.pid = pid
        self.bundlePath = bundlePath
    }
}

public struct AppUsage: Sendable {
    public let pid: Int32
    public let startTime: UInt64
    public let cpuPercent: Double?
    public let footprintBytes: UInt64?
    public let processCount: Int
    public let cpuSampleCount: Int
    public let memorySampleCount: Int
}

/// The same opaque identity used for sampling and for preflight checks on app actions.
/// Processes that do not belong to this user and processes exiting are excluded.
public func processStartTime(_ pid: Int32) -> UInt64? {
    let startTime = pm_identity(pid).startTime
    return startTime == 0 ? nil : startTime
}

struct ProcessIdentity {
    let pid: Int32
    let parentPID: Int32
    let startTime: UInt64

    static func lookup(_ pid: Int32) -> Self? {
        let identity = pm_identity(pid)
        guard identity.startTime > 0 else { return nil }
        return Self(pid: pid, parentPID: identity.parentPID, startTime: identity.startTime)
    }
}

struct ProcessReading {
    let startTime: UInt64
    let cpuTicks: UInt64
    let footprintBytes: UInt64
    let uptime: UInt64
    let continuousTime: UInt64

    static func read(_ identity: ProcessIdentity) -> Self? {
        var counters = PMCounters()
        guard pm_counters(identity.pid, identity.startTime, &counters) else { return nil }
        return Self(
            startTime: identity.startTime,
            cpuTicks: counters.cpuTicks,
            footprintBytes: counters.footprintBytes,
            uptime: mach_absolute_time(),
            continuousTime: mach_continuous_time()
        )
    }

    static let ticksPerSecond: Double = {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return 1e9 * Double(scale.denom) / Double(scale.numer)
    }()

    func cpuPercent(since last: Self) -> Double? {
        guard startTime == last.startTime, cpuTicks >= last.cpuTicks,
              uptime > last.uptime, continuousTime > last.continuousTime else { return nil }
        // Darwin CPU times and mach_absolute_time use the same ticks. Only the
        // continuous clock advances through sleep, which invalidates the interval.
        let elapsed = Double(uptime - last.uptime)
        let continuous = Double(continuousTime - last.continuousTime)
        guard abs(continuous - elapsed) < Self.ticksPerSecond * 0.1,
              elapsed <= Self.ticksPerSecond * 12 else { return nil }
        return Double(cpuTicks - last.cpuTicks) * 100 / elapsed
    }
}

struct SamplingState {
    private var previous: [Int32: ProcessReading] = [:]

    mutating func collect(
        _ targets: [AppTarget],
        processes: [ProcessIdentity],
        insideBundle: (Int32, String) -> Bool,
        read: (ProcessIdentity) -> ProcessReading?
    ) -> [Int32: AppUsage] {
        let roots = Set(targets.map(\.pid))
        let children = Dictionary(grouping: processes, by: \.parentPID)
        let apps = processes.filter { roots.contains($0.pid) }
        var assigned = roots
        var current: [Int32: ProcessReading] = [:]
        var result: [Int32: AppUsage] = [:]

        for app in apps {
            let path = targets.first { $0.pid == app.pid }?.bundlePath
            var pending = [app]
            var count = 0, cpuCount = 0, memoryCount = 0
            var cpu = 0.0
            var bytes: UInt64 = 0
            while let process = pending.popLast() {
                count += 1
                if let reading = read(process) {
                    bytes += reading.footprintBytes
                    memoryCount += 1
                    if let last = previous[process.pid], let usage = reading.cpuPercent(since: last) {
                        cpu += usage
                        cpuCount += 1
                    }
                    current[process.pid] = reading
                }

                // Descend only through a verified, unbroken chain inside this bundle.
                guard let path, let candidates = children[process.pid] else { continue }
                for child in candidates where !assigned.contains(child.pid) {
                    guard child.startTime >= process.startTime, insideBundle(child.pid, path) else { continue }
                    assigned.insert(child.pid)
                    pending.append(child)
                }
            }
            result[app.pid] = AppUsage(
                pid: app.pid, startTime: app.startTime,
                cpuPercent: cpuCount == 0 ? nil : cpu,
                footprintBytes: memoryCount == 0 ? nil : bytes,
                processCount: count, cpuSampleCount: cpuCount, memorySampleCount: memoryCount
            )
        }
        previous = current
        return result
    }
}

public actor ResourceSampler {
    private var state = SamplingState()

    public init() {}

    public func reset() {
        state = SamplingState()
    }

    public func sample(_ targets: [AppTarget]) -> [Int32: AppUsage] {
        guard !targets.isEmpty else {
            reset()
            return [:]
        }
        var pids = Set(targets.map(\.pid))
        if targets.contains(where: { $0.bundlePath != nil }) {
            let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
            if bytes > 0 {
                // Allow for new processes appearing since the sizing call.
                let stride = MemoryLayout<Int32>.stride
                var buffer = [Int32](repeating: 0, count: Int(bytes) / stride + 128)
                let capacity = Int32(buffer.count * stride)
                let used = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &buffer, capacity)
                if used > 0 {
                    pids.formUnion(buffer.prefix(Int(used) / stride))
                }
            }
        }
        return state.collect(
            targets,
            processes: pids.compactMap(ProcessIdentity.lookup),
            insideBundle: { pm_inside_bundle($0, $1) },
            read: ProcessReading.read
        )
    }
}
