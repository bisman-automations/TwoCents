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

    /// A made-up Apple Card export for the import screenshot (`-screenshotScene import`).
    static let demoImportCSV = """
    Transaction Date,Clearing Date,Description,Merchant,Category,Type,Amount (USD),Purchased By
    12/04/2026,12/05/2026,"HY-VEE #1234",Hy-Vee,Grocery,Purchase,96.18,Sarah Sample
    12/04/2026,12/05/2026,"TARGET 00012345",Target,Shopping,Purchase,48.27,Sarah Sample
    12/03/2026,12/04/2026,"SHELL OIL 5744",Shell,Gas,Purchase,51.60,Mike Sample
    12/03/2026,12/04/2026,"PANERA BREAD #601",Panera Bread,Restaurants,Purchase,23.94,Mike Sample
    12/02/2026,12/03/2026,"RETURN TARGET 00012345",Target,Shopping,Credit,-19.99,Sarah Sample
    12/01/2026,12/02/2026,"ACH DEPOSIT INTERNET TRANSFER",Payment,Payment,Payment,-800.00,Mike Sample
    """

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
            expense.paymentCard = item.3 == "Mike" ? "Apple Card" : "Chase Freedom"
            expense.date = date
            expense.createdAt = date
            expense.household = household
        }

        // 1.2: a paycheck, a giving category and a couple of goals.
        let income = BudgetStore.insert(Income.self, near: household, in: context)
        income.id = UUID(); income.amountCents = 2_450_00; income.source = "Paycheck"
        income.date = monthStart; income.createdAt = monthStart; income.spenderName = "Mike"; income.household = household
        let giving = BudgetStore.insert(BudgetCategory.self, near: household, in: context)
        giving.id = UUID(); giving.name = "Tithe"; giving.emoji = "⛪️"; giving.incomePercent = 5
        giving.isGiving = true; giving.sortOrder = -1; giving.household = household
        for (offset, cents) in [(0, Int64(61_25)), (7, 61_25)] {
            let tithe = BudgetStore.insert(Expense.self, near: household, in: context)
            let date = min(calendar.date(byAdding: .day, value: offset, to: monthStart) ?? .now, .now)
            tithe.id = UUID(); tithe.amountCents = cents; tithe.merchant = "St. Joseph Parish"
            tithe.category = giving; tithe.spenderName = "Mike"; tithe.source = ExpenseSource.app.rawValue
            tithe.date = date; tithe.createdAt = date; tithe.household = household
        }
        for (name, emoji, target, monthly, saved) in [("Christmas", "🎄", Int64(800_00), Int64(100_00), Int64(560_00)),
                                                       ("Vacation", "🏖️", 2_500_00, 150_00, 900_00)] {
            let goal = BudgetStore.insert(Goal.self, near: household, in: context)
            goal.id = UUID(); goal.name = name; goal.emoji = emoji; goal.targetCents = target
            goal.monthlyCents = monthly; goal.createdAt = monthStart; goal.household = household
            let entry = BudgetStore.insert(GoalContribution.self, near: household, in: context)
            entry.id = UUID(); entry.amountCents = saved; entry.date = monthStart; entry.spenderName = "Sarah"
            entry.goal = goal; entry.household = household
        }
        try? context.save()
    }
}
