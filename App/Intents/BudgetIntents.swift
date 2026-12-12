import AppIntents
import Foundation

// MARK: - Category entity

struct CategoryEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Budget Category"
    static let defaultQuery = CategoryQuery()

    let id: UUID
    let name: String
    let emoji: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(emoji) \(name)")
    }

    init(_ category: BudgetCategory) {
        id = category.id ?? UUID()
        name = category.displayName
        emoji = category.displayEmoji
    }
}

struct CategoryQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [CategoryEntity] {
        BudgetStore.allCategories()
            .filter { $0.id.map(identifiers.contains) ?? false }
            .map(CategoryEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [CategoryEntity] {
        BudgetStore.allCategories()
            .filter { $0.displayName.localizedCaseInsensitiveContains(string) }
            .map(CategoryEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [CategoryEntity] {
        BudgetStore.allCategories().map(CategoryEntity.init)
    }
}

enum BudgetIntentError: Error, CustomLocalizedStringResourceConvertible {
    case noBudget
    case invalidAmount

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noBudget: "Open Two Cents and create or join a budget first."
        case .invalidAmount: "The amount needs to be more than zero."
        }
    }
}

// MARK: - Log expense (Siri, Shortcuts, Spotlight)

struct LogExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Expense"
    static let description = IntentDescription("Adds an expense to your shared budget.")

    @Parameter(title: "Amount", requestValueDialog: "How much was it?")
    var amount: Double

    @Parameter(title: "Category", requestValueDialog: "Which category?")
    var category: CategoryEntity?

    @Parameter(title: "Merchant")
    var merchant: String?

    @Parameter(title: "Note")
    var note: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) for \(\.$category)") {
            \.$merchant
            \.$note
        }
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let household = BudgetStore.currentHousehold() else { throw BudgetIntentError.noBudget }
        let cents = Money.cents(from: amount)
        guard cents > 0 else { throw BudgetIntentError.invalidAmount }

        let picked = category.flatMap { BudgetStore.category(id: $0.id) }
            ?? merchant.flatMap { BudgetStore.suggestedCategory(forMerchant: $0, in: household) }
            ?? BudgetStore.fallbackCategory(in: household)

        try BudgetStore.addExpense(amountCents: cents, category: picked, merchant: merchant,
                                   note: note, source: .siri, household: household)
        let left = BudgetStore.remaining(in: picked)
        let leftText = left >= 0 ? "\(Money.format(left)) left" : "\(Money.format(-left)) over"
        return .result(dialog: "Logged \(Money.format(cents)) to \(picked.displayName). \(leftText) this month.")
    }
}

// MARK: - What's left

struct BudgetRemainingIntent: AppIntent {
    static let title: LocalizedStringResource = "Budget Remaining"
    static let description = IntentDescription("Tells you how much is left this month, overall or in one category.")

    @Parameter(title: "Category")
    var category: CategoryEntity?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Double> {
        guard let household = BudgetStore.currentHousehold() else { throw BudgetIntentError.noBudget }
        if let entity = category, let picked = BudgetStore.category(id: entity.id) {
            let left = BudgetStore.remaining(in: picked)
            let text = left >= 0
                ? "You have \(Money.format(left)) left for \(picked.displayName) this month."
                : "\(picked.displayName) is \(Money.format(-left)) over budget this month."
            return .result(value: Double(left) / 100, dialog: IntentDialog(stringLiteral: text))
        }
        let summary = BudgetStore.summary(for: household)
        let left = summary.totalRemainingCents
        let text = left >= 0
            ? "You have \(Money.format(left)) left this month, out of \(Money.format(summary.totalLimitCents))."
            : "You're \(Money.format(-left)) over budget this month."
        return .result(value: Double(left) / 100, dialog: IntentDialog(stringLiteral: text))
    }
}

// MARK: - Wallet transaction automation

/// Meant for a Shortcuts "Transaction" automation: when you tap a card in Wallet,
/// Shortcuts passes the amount, merchant and card here, and the expense is filed under
/// whatever category that merchant was given last time.
struct LogWalletTransactionIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Wallet Transaction"
    static let description = IntentDescription(
        "Logs a Wallet card purchase. Use it in a Shortcuts Transaction automation so every tap is logged automatically."
    )

    @Parameter(title: "Amount")
    var amount: Double

    @Parameter(title: "Merchant")
    var merchant: String?

    @Parameter(title: "Card or Pass")
    var card: String?

    /// The transaction's name in Wallet. Used when there's no merchant (Apple Cash, say).
    @Parameter(title: "Name")
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) at \(\.$merchant)") {
            \.$card
            \.$name
        }
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let household = BudgetStore.currentHousehold() else { throw BudgetIntentError.noBudget }
        let cents = Money.cents(from: abs(amount))
        guard cents > 0 else { throw BudgetIntentError.invalidAmount }

        let merchant = merchant?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? "Wallet purchase"
        if BudgetStore.hasRecentDuplicate(amountCents: cents, merchant: merchant) {
            return .result(dialog: "Already logged.")
        }
        let category = BudgetStore.suggestedCategory(forMerchant: merchant, in: household)
            ?? BudgetStore.fallbackCategory(in: household)
        try BudgetStore.addExpense(amountCents: cents, category: category, merchant: merchant,
                                   note: nil, source: .wallet, household: household,
                                   card: card?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty)
        return .result(dialog: "Logged \(Money.format(cents)) at \(merchant) to \(category.displayName).")
    }
}

// MARK: - Siri phrases

struct BudgetShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogExpenseIntent(),
            phrases: [
                "Log an expense in \(.applicationName)",
                "Add an expense to \(.applicationName)",
                "Log \(\.$category) in \(.applicationName)",
                "Add \(\.$category) to \(.applicationName)",
            ],
            shortTitle: "Log Expense",
            systemImageName: "plus.circle.fill"
        )
        AppShortcut(
            intent: BudgetRemainingIntent(),
            phrases: [
                "How much is left in \(.applicationName)",
                "What's left in \(.applicationName)",
                "How much is left for \(\.$category) in \(.applicationName)",
            ],
            shortTitle: "What's Left",
            systemImageName: "chart.pie.fill"
        )
    }

    static let shortcutTileColor: ShortcutTileColor = .lime
}
