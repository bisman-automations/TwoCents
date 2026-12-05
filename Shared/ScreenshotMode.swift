import Foundation
import CoreData

/// App Store screenshot mode. The UI tests launch the app with `-screenshots`: the store
/// is in memory (no iCloud), filled with demo data, and onboarding is skipped.
/// `-screenshotScene messages-compact|messages-expanded` shows the Messages app views.
enum ScreenshotMode {
    static let isActive = ProcessInfo.processInfo.arguments.contains("-screenshots")

    static var scene: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-screenshotScene"), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    /// (category, merchant, cents, spender, source)
    private static let demoExpenses: [(String, String, Int64, String, ExpenseSource)] = [
        ("Groceries", "Costco", 214_67, "Mike", .wallet),
        ("Dining Out", "Chipotle", 31_84, "Mike", .wallet),
        ("Gas", "Shell", 54_12, "Mike", .wallet),
        ("Groceries", "Trader Joe's", 86_42, "Sarah", .messages),
        ("Kids", "Target", 41_99, "Sarah", .messages),
        ("Dining Out", "Olive Garden", 89_20, "Sarah", .messages),
        ("Household", "Home Depot", 52_33, "Mike", .wallet),
        ("Groceries", "Target", 113_29, "Sarah", .app),
        ("Dining Out", "Starbucks", 12_65, "Sarah", .wallet),
        ("Gas", "Holiday", 48_90, "Sarah", .wallet),
        ("Fun", "AMC Theatres", 45_00, "Mike", .wallet),
        ("Groceries", "Aldi", 64_18, "Mike", .siri),
        ("Dining Out", "Pizza Ranch", 64_55, "Mike", .app),
        ("Household", "Amazon", 36_89, "Sarah", .app),
        ("Kids", "Scholastic", 22_50, "Sarah", .app),
        ("Dining Out", "Panera", 49_88, "Sarah", .wallet),
        ("Gas", "Cenex", 39_11, "Mike", .siri),
        ("Groceries", "Hy-Vee", 133_66, "Sarah", .wallet),
        ("Dining Out", "Culver's", 20_18, "Mike", .wallet),
    ]

    @MainActor
    static func seed() {
        AppConfig.spenderName = "Sarah"
        let context = BudgetStore.context
        guard BudgetStore.currentHousehold() == nil else { return }

        let household = BudgetStore.makeHousehold(name: "Our Budget", in: context,
                                                  store: PersistenceController.shared.privateStore)
        BudgetStore.addStarterCategories(to: household, in: context)
        try? BudgetStore.setOverallBudget(2_200_00, for: household)   // $250 left unassigned
        let categories = Dictionary(uniqueKeysWithValues: household.activeCategories.map { ($0.displayName, $0) })

        // Spread the expenses over the month so far, newest last.
        let calendar = Calendar.current
        let monthStart = BudgetStore.monthInterval(for: .now).start
        let daysSoFar = max(calendar.component(.day, from: .now), 1)
        for (index, item) in demoExpenses.enumerated() {
            let day = index * daysSoFar / demoExpenses.count
            let base = calendar.date(byAdding: .day, value: day, to: monthStart) ?? .now
            let date = min(base.addingTimeInterval(Double(8 + index % 11) * 3600), .now)

            let expense = BudgetStore.insert(Expense.self, near: household, in: context)
            expense.id = UUID()
            expense.amountCents = item.2
            expense.merchant = item.1
            expense.category = categories[item.0]
            expense.spenderName = item.3
            expense.source = item.4.rawValue
            expense.date = date
            expense.createdAt = date
            expense.household = household
        }
        try? context.save()
    }
}
