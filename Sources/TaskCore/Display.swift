import Foundation

public enum SortColumn: String, CaseIterable, Sendable {
    case name, cpu, memory

    public var title: String {
        switch self {
        case .name: "应用"
        case .cpu: "CPU"
        case .memory: "内存"
        }
    }
}

public struct ListOrder: Equatable, Sendable {
    public private(set) var column: SortColumn
    public private(set) var descending: Bool

    public init(column: SortColumn = .memory, descending: Bool = true) {
        self.column = column
        self.descending = descending
    }

    public mutating func select(_ column: SortColumn) {
        descending = self.column == column ? !descending : column != .name
        self.column = column
    }

    // Missing measurements always sort last, including when sorting upwards.
    public func precedes<T: Comparable>(_ a: T?, _ b: T?) -> Bool {
        guard let a else { return false }
        guard let b else { return true }
        return descending ? a > b : a < b
    }
}

public enum MetricText {
    public static func memoryFraction(_ bytes: UInt64?, maximum: UInt64) -> Double {
        guard let bytes, maximum > 0 else { return 0 }
        return min(1, Double(bytes) / Double(maximum))
    }

    public static func memory(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        let mib = Double(bytes) / 1_048_576
        if mib >= 1024 { return String(format: "%.2f GiB", mib / 1024) }
        if mib > 0 && mib < 1 { return "<1 MiB" }
        return String(format: "%.0f MiB", mib)
    }

    public static func cpu(_ percent: Double?) -> String {
        guard let percent, percent.isFinite, percent >= 0 else { return "—" }
        if percent > 0 && percent < 0.1 { return "<0.1%" }
        return String(format: percent < 100 ? "%.1f%%" : "%.0f%%", percent)
    }
}
