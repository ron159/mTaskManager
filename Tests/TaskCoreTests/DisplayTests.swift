import Testing
@testable import TaskCore

@Test func missingMetricsAreLastInEitherDirection() {
    var order = ListOrder()
    let data: [Int?] = [nil, 0, 9, 80, nil]
    #expect(data.sorted(by: order.precedes) == [80, 9, 0, nil, nil])
    order.select(.memory)
    #expect(data.sorted(by: order.precedes) == [0, 9, 80, nil, nil])
    order.select(.cpu)
    #expect(order.descending)
    order.select(.name)
    #expect(!order.descending)
}

@Test func metricsKeepUnitsAndDistinguishMissingFromZero() {
    #expect(MetricText.memory(nil) == "—")
    #expect(MetricText.memory(131_072) == "<1 MiB")
    #expect(MetricText.memory(1024 * 1024) == "1 MiB")
    #expect(MetricText.memory(1024 * 1024 * 1024) == "1.00 GiB")
    #expect(MetricText.cpu(nil) == "—")
    #expect(MetricText.cpu(0) == "0.0%")
    #expect(MetricText.cpu(0.04) == "<0.1%")
    #expect(MetricText.cpu(138.4) == "138%")
}

@Test func memoryBarsScaleBytesNumerically() {
    let gib: UInt64 = 1_073_741_824
    #expect(MetricText.memoryFraction(2 * gib, maximum: 8 * gib) == 0.25)
    #expect(MetricText.memoryFraction(8 * gib, maximum: 8 * gib) == 1)
    #expect(MetricText.memoryFraction(nil, maximum: 0) == 0)
}
