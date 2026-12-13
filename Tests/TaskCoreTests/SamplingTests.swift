import Darwin
import Testing
@testable import TaskCore

private func process(_ pid: Int32, parent: Int32 = 1, start: UInt64 = 100) -> ProcessIdentity {
    ProcessIdentity(pid: pid, parentPID: parent, startTime: start)
}

private func reading(
    start: UInt64 = 100, ticks: UInt64, uptime: UInt64, sleep: UInt64 = 0
) -> ProcessReading {
    ProcessReading(
        startTime: start, cpuTicks: ticks, footprintBytes: 128,
        uptime: uptime, continuousTime: uptime + sleep
    )
}

@Test func ratiosUseOneCoreAsOneHundredPercentAndRejectDiscontinuities() {
    let last = reading(ticks: 50, uptime: 10_000)
    #expect(reading(ticks: 250, uptime: 10_100).cpuPercent(since: last) == 200)
    #expect(reading(ticks: 50, uptime: 10_100).cpuPercent(since: last) == 0)
    #expect(reading(ticks: 49, uptime: 10_100).cpuPercent(since: last) == nil)
    #expect(reading(ticks: 51, uptime: 10_000).cpuPercent(since: last) == nil)
    #expect(reading(start: 101, ticks: 51, uptime: 10_100).cpuPercent(since: last) == nil)
    let second = UInt64(ProcessReading.ticksPerSecond)
    #expect(reading(ticks: 51, uptime: 10_100, sleep: second).cpuPercent(since: last) == nil)
    #expect(reading(ticks: 51, uptime: 10_000 + 15 * second).cpuPercent(since: last) == nil)
}

@Test func eachAppIncludesOnlyItsOwnUnbrokenBundleChain() {
    let root = AppTarget(pid: 10, bundlePath: "/A.app")
    let other = AppTarget(pid: 20, bundlePath: "/A.app")
    let processes = [
        process(10), process(11, parent: 10), process(12, parent: 11),
        process(13, parent: 10), process(14, parent: 13), // External executable in the middle.
        process(15, parent: 10, start: 99), // Child older than a reused parent PID.
        process(20, parent: 10), process(21, parent: 20), process(30)
    ]
    var state = SamplingState()
    let snapshot = state.collect(
        [root, other, root], processes: processes,
        insideBundle: { pid, path in pid != 13 && path == "/A.app" },
        read: { _ in reading(ticks: 100, uptime: 1_000) }
    )
    #expect(snapshot.count == 2)
    #expect(snapshot[10]?.processCount == 3)
    #expect(snapshot[10]?.footprintBytes == 384)
    #expect(snapshot[10]?.cpuSampleCount == 0)
    #expect(snapshot[20]?.processCount == 2)
    #expect(snapshot[20]?.footprintBytes == 256)
}

@Test func missedReadingsArePartialAndCannotSupplyTheNextBaseline() {
    var state = SamplingState()
    var tick: UInt64 = 0
    func next(_ readable: Set<Int32>) -> AppUsage? {
        tick += 100
        return state.collect(
            [AppTarget(pid: 10, bundlePath: "/A.app")],
            processes: [process(10), process(11, parent: 10)],
            insideBundle: { _, _ in true },
            read: { readable.contains($0.pid) ? reading(ticks: tick, uptime: tick * 2) : nil }
        )[10]
    }
    #expect(next([10, 11])?.cpuPercent == nil)
    #expect(next([10, 11])?.cpuPercent == 100)
    let partial = next([10])
    #expect(partial?.cpuPercent == 50)
    #expect(partial?.footprintBytes == 128)
    #expect(partial?.memorySampleCount == 1)
    #expect(partial?.processCount == 2)
    let recovered = next([10, 11])
    #expect(recovered?.cpuSampleCount == 1)
    #expect(recovered?.memorySampleCount == 2)
    let unavailable = next([])
    #expect(unavailable?.memorySampleCount == 0)
    #expect(unavailable?.footprintBytes == nil)
    #expect(next([10, 11])?.cpuPercent == nil)
}

@Test func realProcessFootprintAndBaselineReset() async throws {
    let pid = getpid()
    let target = AppTarget(pid: pid, bundlePath: nil)
    let sampler = ResourceSampler()
    let first = try #require(await sampler.sample([target])[pid])
    #expect(first.startTime == processStartTime(pid))
    #expect(first.processCount == 1)
    #expect((first.footprintBytes ?? 0) > 0)
    #expect(first.cpuPercent == nil)
    let second = try #require(await sampler.sample([target])[pid])
    #expect(second.cpuPercent != nil)
    await sampler.reset()
    #expect(await sampler.sample([target])[pid]?.cpuPercent == nil)
    #expect(await sampler.sample([]).isEmpty)
    #expect(processStartTime(0) == nil)
    #expect(processStartTime(1) == nil)
    #expect(processStartTime(-1) == nil)
}
