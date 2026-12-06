import Foundation
import WidgetKit

/// One category's numbers for a month.
struct CategorySummary: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var emoji: String
    var limitCents: Int64
    var spentCents: Int64
    /// Rolled over from earlier months: positive if money was left, negative if overspent.
    var carryCents: Int64 = 0

    /// This month's limit plus anything rolled over.
    var availableCents: Int64 { limitCents + carryCents }
    var remainingCents: Int64 { availableCents - spentCents }
    var isOver: Bool { (limitCents > 0 || carryCents != 0) && spentCents > availableCents }
    var progress: Double {
        guard availableCents > 0 else { return spentCents > 0 ? 1 : 0 }
        return min(Double(spentCents) / Double(availableCents), 1)
    }
}

/// A month of budget numbers. Built from Core Data in the app and extension, and saved as
/// JSON in the App Group so the widget can show it without opening the database.
struct MonthSummary: Codable, Hashable, Sendable {
    var month: Date
    var householdName: String
    var categories: [CategorySummary]
    var spentBySpender: [String: Int64]
    /// Set when the household has an overall monthly budget above (or below) the
    /// category limits. nil means the budget is the sum of the categories.
    var overallLimitCents: Int64? = nil
    /// Income logged this month (nil in snapshots written before 1.2).
    var incomeCents: Int64? = nil
    /// What the active savings goals set aside each month.
    var goalMonthlyCents: Int64? = nil

    /// Income not yet given a job: income minus category limits and goal amounts.
    /// nil until some income is logged for the month.
    var leftToAssignCents: Int64? {
        guard let incomeCents, incomeCents > 0 else { return nil }
        return incomeCents - categoryLimitCents - (goalMonthlyCents ?? 0)
    }

    var categoryLimitCents: Int64 { categories.reduce(0) { $0 + $1.limitCents } }
    var totalCarryCents: Int64 { categories.reduce(0) { $0 + $1.carryCents } }
    /// The month's budget (overall amount or category total) plus rolled-over money.
    var totalLimitCents: Int64 { (overallLimitCents ?? categoryLimitCents) + totalCarryCents }
    /// Overall budget not assigned to any category (negative if categories add up to more).
    var unassignedCents: Int64? { overallLimitCents.map { $0 - categoryLimitCents } }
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
        spentBySpender: ["Me": 52_000, "Spouse": 42_655]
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
