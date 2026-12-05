import Foundation
import WidgetKit

/// One category's numbers for a month.
struct CategorySummary: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var emoji: String
    var limitCents: Int64
    var spentCents: Int64

    var remainingCents: Int64 { limitCents - spentCents }
    var isOver: Bool { limitCents > 0 && spentCents > limitCents }
    var progress: Double {
        guard limitCents > 0 else { return spentCents > 0 ? 1 : 0 }
        return min(Double(spentCents) / Double(limitCents), 1)
    }
}

/// A month of budget numbers. Built from Core Data in the app and extension, and saved as
/// JSON in the App Group so the widget can show it without opening the database.
struct MonthSummary: Codable, Hashable, Sendable {
    var month: Date
    var householdName: String
    var categories: [CategorySummary]
    var spentBySpender: [String: Int64]

    var totalLimitCents: Int64 { categories.reduce(0) { $0 + $1.limitCents } }
    var totalSpentCents: Int64 { categories.reduce(0) { $0 + $1.spentCents } }
    var totalRemainingCents: Int64 { totalLimitCents - totalSpentCents }
    var progress: Double {
        guard totalLimitCents > 0 else { return 0 }
        return min(Double(totalSpentCents) / Double(totalLimitCents), 1)
    }

    /// If the snapshot is from an earlier month, show the new month with nothing spent yet.
    func rolledForward(to date: Date, calendar: Calendar = .current) -> MonthSummary {
        guard !calendar.isDate(month, equalTo: date, toGranularity: .month) else { return self }
        var copy = self
        copy.month = date
        copy.categories = categories.map { var c = $0; c.spentCents = 0; return c }
        copy.spentBySpender = [:]
        return copy
    }

    static let sample = MonthSummary(
        month: .now,
        householdName: "Our Budget",
        categories: [
            CategorySummary(id: UUID(), name: "Groceries", emoji: "🛒", limitCents: 80_000, spentCents: 51_240),
            CategorySummary(id: UUID(), name: "Gas", emoji: "⛽️", limitCents: 30_000, spentCents: 12_800),
            CategorySummary(id: UUID(), name: "Dining Out", emoji: "🍔", limitCents: 25_000, spentCents: 26_115),
            CategorySummary(id: UUID(), name: "Kids", emoji: "🧸", limitCents: 20_000, spentCents: 4_500),
        ],
        spentBySpender: ["Me": 52_000, "Partner": 42_655]
    )
}

enum SnapshotStore {
    private static var url: URL { AppConfig.containerURL.appendingPathComponent("widget-snapshot.json") }

    static func write(_ summary: MonthSummary) {
        do {
            let data = try JSONEncoder().encode(summary)
            try data.write(to: url, options: .atomic)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            print("SnapshotStore write failed: \(error)")
        }
    }

    static func read() -> MonthSummary? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(MonthSummary.self, from: data)
    }
}
