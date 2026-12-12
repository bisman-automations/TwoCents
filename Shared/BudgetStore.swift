import CoreData

/// Budget operations shared by the app, the Messages extension and the App Intents.
@MainActor
enum BudgetStore {
    static var persistence: PersistenceController { .shared }
    static var context: NSManagedObjectContext { persistence.container.viewContext }

    // MARK: Household

    /// The budget you picked in Settings → Budgets; otherwise one shared with you;
    /// otherwise your own.
    static func preferredHousehold(from households: [Household]) -> Household? {
        if let selected = AppConfig.selectedHouseholdID,
           let match = households.first(where: { $0.id?.uuidString == selected && !$0.isDeleted }) {
            return match
        }
        let sharedStore = persistence.sharedStore
        return households.first { $0.objectID.persistentStore == sharedStore && sharedStore != nil }
            ?? households.first
    }

    static func currentHousehold(in context: NSManagedObjectContext? = nil) -> Household? {
        let ctx = context ?? self.context
        let request = Household.request()
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        return preferredHousehold(from: (try? ctx.fetch(request)) ?? [])
    }

    @discardableResult
    static func makeHousehold(name: String, in context: NSManagedObjectContext,
                              store: NSPersistentStore?) -> Household {
        let household = Household(context: context)
        if let store { context.assign(household, to: store) }
        household.id = UUID()
        household.name = name
        household.createdAt = .now
        return household
    }

    static func createHousehold(name: String) throws -> Household {
        let household = makeHousehold(name: name, in: context, store: persistence.privateStore)
        addStarterCategories(to: household, in: context)
        try save()
        return household
    }

    static func addStarterCategories(to household: Household, in context: NSManagedObjectContext) {
        let starters: [(String, String, Int64)] = [
            ("Groceries", "🛒", 800_00),
            ("Gas", "⛽️", 300_00),
            ("Dining Out", "🍔", 250_00),
            ("Household", "🏠", 150_00),
            ("Kids", "🧸", 200_00),
            ("Fun", "🎉", 150_00),
            ("Other", "💵", 100_00),
        ]
        for (index, starter) in starters.enumerated() {
            let category = insert(BudgetCategory.self, near: household, in: context)
            category.id = UUID()
            category.name = starter.0
            category.emoji = starter.1
            category.monthlyLimitCents = starter.2
            category.sortOrder = Int16(index)
            category.household = household
        }
    }

    /// New objects must live in the same store (private or shared) as the household
    /// they belong to, or Core Data refuses to relate them.
    static func insert<T: NSManagedObject>(_ type: T.Type, near household: Household,
                                           in context: NSManagedObjectContext) -> T {
        let object = T(context: context)
        if let store = household.objectID.persistentStore {
            context.assign(object, to: store)
        }
        return object
    }

    // MARK: Categories

    static func allCategories() -> [BudgetCategory] {
        currentHousehold()?.activeCategories ?? []
    }

    static func categories(in household: Household) -> [BudgetCategory] {
        household.activeCategories
    }

    static func category(id: UUID) -> BudgetCategory? {
        let request = BudgetCategory.request()
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    static func category(named name: String) -> BudgetCategory? {
        let target = name.trimmingCharacters(in: .whitespaces).lowercased()
        return allCategories().first { $0.displayName.lowercased() == target }
    }

    /// The "Other" category, created if it's missing, for entries nobody categorized.
    static func fallbackCategory(in household: Household) -> BudgetCategory {
        if let other = household.activeCategories.first(where: { $0.displayName.lowercased() == "other" }) {
            return other
        }
        let category = insert(BudgetCategory.self, near: household, in: context)
        category.id = UUID()
        category.name = "Other"
        category.emoji = "💵"
        category.sortOrder = Int16(household.activeCategories.count)
        category.household = household
        return category
    }

    @discardableResult
    static func addCategory(name: String, emoji: String, limitCents: Int64, to household: Household) throws -> BudgetCategory {
        let category = insert(BudgetCategory.self, near: household, in: context)
        category.id = UUID()
        category.name = name
        category.emoji = emoji
        category.monthlyLimitCents = limitCents
        category.sortOrder = Int16((household.activeCategories.map(\.sortOrder).max() ?? -1) + 1)
        category.household = household
        try save()
        return category
    }

    /// Sets the overall monthly budget; nil or 0 goes back to the category total.
    static func setOverallBudget(_ cents: Int64?, for household: Household) throws {
        let value = max(cents ?? 0, 0)
        if let record = household.overallBudgetRecord {
            record.monthlyLimitCents = value
        } else if value > 0 {
            let record = insert(BudgetCategory.self, near: household, in: context)
            record.id = UUID()
            record.name = Household.overallBudgetMarker
            record.isArchived = true
            record.sortOrder = Int16.min
            record.monthlyLimitCents = value
            record.household = household
        }
        try save()
    }

    // MARK: Merchants

    nonisolated static func merchantKey(_ merchant: String) -> String {
        merchant.lowercased()
            .folding(options: [.diacriticInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }

    /// The category this merchant was filed under last time, if any.
    static func suggestedCategory(forMerchant merchant: String, in household: Household? = nil) -> BudgetCategory? {
        let key = merchantKey(merchant)
        guard !key.isEmpty, let household = household ?? currentHousehold() else { return nil }
        let request = MerchantRule.request()
        request.predicate = NSPredicate(format: "household == %@ AND merchantKey == %@", household, key)
        request.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: false)]
        request.fetchLimit = 1
        guard let rule = try? context.fetch(request).first else { return nil }
        if let category = rule.category { return category }
        // A merchant name shares one category across all its raw names.
        guard let name = rule.displayName?.nilIfEmpty else { return nil }
        return MerchantNames.rules(named: name, in: household, context: context)
            .filter { $0.category != nil }
            .max { ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast) }?.category
    }

    static func learn(merchant: String, category: BudgetCategory, household: Household) {
        let key = merchantKey(merchant)
        guard !key.isEmpty else { return }
        let request = MerchantRule.request()
        request.predicate = NSPredicate(format: "household == %@ AND merchantKey == %@", household, key)
        let rule = (try? context.fetch(request).first) ?? {
            let r = insert(MerchantRule.self, near: household, in: context)
            r.id = UUID()
            r.merchantKey = key
            r.household = household
            return r
        }()
        rule.category = category
        rule.updatedAt = .now
        // Every raw name of the same merchant follows the new category.
        if let name = rule.displayName?.nilIfEmpty {
            for sibling in MerchantNames.rules(named: name, in: household, context: context) where sibling != rule {
                sibling.category = category
                sibling.updatedAt = .now
            }
        }
    }

    // MARK: Expenses

    @discardableResult
    static func addExpense(amountCents: Int64, category: BudgetCategory?, merchant: String?,
                           note: String?, date: Date = .now, source: ExpenseSource,
                           household: Household, spender: String? = nil, externalID: String? = nil,
                           tags: String? = nil, receipt: Data? = nil, card: String? = nil,
                           save shouldSave: Bool = true) throws -> Expense {
        let expense = insert(Expense.self, near: household, in: context)
        expense.id = UUID()
        expense.amountCents = amountCents
        expense.category = category
        expense.merchant = merchant?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        expense.note = note?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        expense.date = date
        expense.createdAt = .now
        expense.spenderName = spender?.nilIfEmpty ?? AppConfig.spenderName.nilIfEmpty ?? "Someone"
        expense.source = source.rawValue
        expense.externalID = externalID
        expense.tags = Expense.joinTags([tags ?? ""])
        expense.receiptImage = receipt
        expense.paymentCard = card?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        expense.household = household
        if let merchant = expense.merchant, let category {
            learn(merchant: merchant, category: category, household: household)
        }
        if shouldSave { try save() }
        return expense
    }

    static func update(_ expense: Expense, amountCents: Int64, category: BudgetCategory?,
                       merchant: String?, note: String?, date: Date, tags: String? = nil) throws {
        if let tags { expense.tags = Expense.joinTags([tags]) }
        expense.amountCents = amountCents
        expense.category = category
        expense.merchant = merchant?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        expense.note = note?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        expense.date = date
        if let merchant = expense.merchant, let category, let household = expense.household {
            learn(merchant: merchant, category: category, household: household)
        }
        try save()
    }

    static func delete(_ object: NSManagedObject) throws {
        context.delete(object)
        try save()
    }

    static func expense(id: UUID) -> Expense? {
        let request = Expense.request()
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    /// Cards used before in this budget, most used first, for suggestions and filters.
    static func knownCards(in household: Household) -> [String] {
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@ AND paymentCard != nil", household)
        var counts: [String: Int] = [:]
        for expense in (try? context.fetch(request)) ?? [] {
            if let card = expense.paymentCard { counts[card, default: 0] += 1 }
        }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }

    static func expense(externalID: String) -> Expense? {
        let request = Expense.request()
        request.predicate = NSPredicate(format: "externalID == %@", externalID)
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    /// Wallet automations can fire twice for one tap; skip an identical entry seconds later.
    static func hasRecentDuplicate(amountCents: Int64, merchant: String, within seconds: TimeInterval = 180) -> Bool {
        guard let household = currentHousehold() else { return false }
        let request = Expense.request()
        request.predicate = NSPredicate(
            format: "household == %@ AND amountCents == %lld AND merchant ==[c] %@ AND createdAt >= %@",
            household, amountCents, merchant, Date.now.addingTimeInterval(-seconds) as NSDate
        )
        request.fetchLimit = 1
        return ((try? context.count(for: request)) ?? 0) > 0
    }

    // MARK: Summaries

    nonisolated static func monthInterval(for date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: .month, for: date) ?? DateInterval(start: date, duration: 0)
    }

    static func expenses(in household: Household, month: Date) -> [Expense] {
        let interval = monthInterval(for: month)
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@ AND date >= %@ AND date < %@",
                                        household, interval.start as NSDate, interval.end as NSDate)
        return (try? context.fetch(request)) ?? []
    }

    static func summary(for household: Household, month: Date = .now) -> MonthSummary {
        summary(month: month, household: household,
                categories: household.activeCategories,
                expenses: expenses(in: household, month: month),
                incomeCents: incomeTotal(in: household, month: month))
    }

    /// Pure calculation, so views can feed it live @FetchRequest results.
    static func summary(month: Date, household: Household?, categories: [BudgetCategory],
                        expenses: [Expense], incomeCents: Int64? = nil) -> MonthSummary {
        let income = incomeCents ?? household.map { incomeTotal(in: $0, month: month) } ?? 0
        var spentByCategory: [NSManagedObjectID: Int64] = [:]
        var uncategorized: Int64 = 0
        var bySpender: [String: Int64] = [:]
        for expense in expenses where !expense.excludeFromBudget {
            if let category = expense.category, !category.isArchived {
                spentByCategory[category.objectID, default: 0] += expense.amountCents
            } else {
                uncategorized += expense.amountCents
            }
            bySpender[expense.spenderName ?? "Someone", default: 0] += expense.amountCents
        }
        var rows = categories.map {
            CategorySummary(id: $0.id ?? UUID(), name: $0.displayName, emoji: $0.displayEmoji,
                            limitCents: $0.limit(income: income),
                            spentCents: spentByCategory[$0.objectID] ?? 0,
                            carryCents: $0.rolloverEnabled ? carry(for: $0, before: month) : 0)
        }
        if uncategorized > 0 {
            rows.append(CategorySummary(id: UUID(), name: "Uncategorized", emoji: "❔",
                                        limitCents: 0, spentCents: uncategorized))
        }
        return MonthSummary(month: month, householdName: household?.displayName ?? "Our Budget",
                            categories: rows, spentBySpender: bySpender,
                            overallLimitCents: household?.overallBudgetCents,
                            incomeCents: income,
                            goalMonthlyCents: household?.activeGoals.reduce(0) { $0 + $1.monthlyCents } ?? 0)
    }

    /// How much a rollover category carries into `month`: for each earlier month (up to a
    /// year back, starting with its first expense), the limit minus what was spent, added up.
    static func carry(for category: BudgetCategory, before month: Date) -> Int64 {
        guard category.rolloverEnabled else { return 0 }
        let calendar = Calendar.current
        let monthStart = monthInterval(for: month).start
        guard var earliestAllowed = calendar.date(byAdding: .month, value: -12, to: monthStart) else { return 0 }
        // "Start rollover over" (Settings → Reset): ignore months before the restart.
        if let restart = [category.rolloverStartDate, category.household?.rolloverStartDate].compactMap({ $0 }).max() {
            earliestAllowed = max(earliestAllowed, monthInterval(for: restart).start)
            guard earliestAllowed < monthStart else { return 0 }
        }

        let request = Expense.request()
        request.predicate = NSPredicate(format: "category == %@ AND excludeFromBudget == NO AND date >= %@ AND date < %@",
                                        category, earliestAllowed as NSDate, monthStart as NSDate)
        let expenses = (try? context.fetch(request)) ?? []
        guard let firstDate = expenses.compactMap(\.date).min() else { return 0 }

        var spentByMonth: [Date: Int64] = [:]
        for expense in expenses {
            guard let date = expense.date else { continue }
            spentByMonth[monthInterval(for: date).start, default: 0] += expense.amountCents
        }
        var incomeByMonth: [Date: Int64] = [:]
        if category.usesIncomePercent, let household = category.household {
            let incomeRequest = Income.request()
            incomeRequest.predicate = NSPredicate(format: "household == %@ AND date >= %@ AND date < %@",
                                                  household, earliestAllowed as NSDate, monthStart as NSDate)
            for income in (try? context.fetch(incomeRequest)) ?? [] {
                guard let date = income.date else { continue }
                incomeByMonth[monthInterval(for: date).start, default: 0] += income.amountCents
            }
        }
        var carry: Int64 = 0
        var cursor = monthInterval(for: firstDate).start
        while cursor < monthStart {
            carry += category.limit(income: incomeByMonth[cursor] ?? 0) - (spentByMonth[cursor] ?? 0)
            cursor = calendar.date(byAdding: .month, value: 1, to: cursor) ?? monthStart
        }
        return carry
    }

    static func remaining(in category: BudgetCategory, month: Date = .now) -> Int64 {
        guard let household = category.household else { return 0 }
        let spent = expenses(in: household, month: month)
            .filter { $0.category == category && !$0.excludeFromBudget }
            .reduce(0) { $0 + $1.amountCents }
        return category.limit(income: incomeTotal(in: household, month: month))
            + carry(for: category, before: month) - spent
    }

    // MARK: Income

    static func incomes(in household: Household, month: Date) -> [Income] {
        let interval = monthInterval(for: month)
        let request = Income.request()
        request.predicate = NSPredicate(format: "household == %@ AND date >= %@ AND date < %@",
                                        household, interval.start as NSDate, interval.end as NSDate)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        return (try? context.fetch(request)) ?? []
    }

    static func incomeTotal(in household: Household, month: Date) -> Int64 {
        incomes(in: household, month: month).reduce(0) { $0 + $1.amountCents }
    }

    @discardableResult
    static func addIncome(amountCents: Int64, source: String?, date: Date = .now,
                          household: Household, spender: String? = nil, externalID: String? = nil,
                          save shouldSave: Bool = true) throws -> Income {
        let income = insert(Income.self, near: household, in: context)
        income.id = UUID()
        income.amountCents = amountCents
        income.source = source?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        income.date = date
        income.createdAt = .now
        income.spenderName = spender?.nilIfEmpty ?? AppConfig.spenderName.nilIfEmpty ?? "Someone"
        income.externalID = externalID
        income.household = household
        if shouldSave { try save() }
        return income
    }

    // MARK: Goals

    @discardableResult
    static func addGoal(name: String, emoji: String, targetCents: Int64, monthlyCents: Int64,
                        targetDate: Date?, household: Household) throws -> Goal {
        let goal = insert(Goal.self, near: household, in: context)
        goal.id = UUID()
        goal.name = name.trimmingCharacters(in: .whitespaces)
        goal.emoji = emoji
        goal.targetCents = targetCents
        goal.monthlyCents = monthlyCents
        goal.targetDate = targetDate
        goal.createdAt = .now
        goal.household = household
        try save()
        return goal
    }

    /// Positive amounts add to the goal; negative amounts take money out.
    @discardableResult
    static func contribute(_ amountCents: Int64, to goal: Goal, note: String? = nil,
                           date: Date = .now) throws -> GoalContribution {
        guard let household = goal.household else { throw CocoaError(.validationMissingMandatoryProperty) }
        let entry = insert(GoalContribution.self, near: household, in: context)
        entry.id = UUID()
        entry.amountCents = amountCents
        entry.date = date
        entry.note = note?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        entry.spenderName = AppConfig.spenderName.nilIfEmpty ?? "Someone"
        entry.goal = goal
        entry.household = household
        try save()
        return entry
    }

    // MARK: Giving

    /// Everything spent this calendar year in categories marked as giving.
    static func givingTotal(in household: Household, year: Date = .now) -> Int64 {
        guard let interval = Calendar.current.dateInterval(of: .year, for: year) else { return 0 }
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@ AND category.isGiving == YES AND excludeFromBudget == NO AND date >= %@ AND date < %@",
                                        household, interval.start as NSDate, interval.end as NSDate)
        return ((try? context.fetch(request)) ?? []).reduce(0) { $0 + $1.amountCents }
    }

    // MARK: Splitting

    /// Replaces one expense with several parts (same merchant, date and person), one per
    /// category. The parts share a split group ID so they can be shown together.
    static func split(_ expense: Expense, into parts: [(category: BudgetCategory?, amountCents: Int64)]) throws {
        guard let household = expense.household, parts.count >= 2 else { return }
        let group = expense.splitGroupID ?? UUID()
        expense.splitGroupID = group
        expense.amountCents = parts[0].amountCents
        expense.category = parts[0].category
        for part in parts.dropFirst() {
            let copy = insert(Expense.self, near: household, in: context)
            copy.id = UUID()
            copy.amountCents = part.amountCents
            copy.category = part.category
            copy.merchant = expense.merchant
            copy.note = expense.note
            copy.tags = expense.tags
            copy.date = expense.date
            copy.createdAt = .now
            copy.spenderName = expense.spenderName
            copy.source = expense.source
            copy.splitGroupID = group
            copy.paymentCard = expense.paymentCard
            copy.household = household
        }
        try save()
    }

    static func splitParts(of expense: Expense) -> [Expense] {
        guard let group = expense.splitGroupID, let household = expense.household else { return [expense] }
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@ AND splitGroupID == %@", household, group as CVarArg)
        request.sortDescriptors = [NSSortDescriptor(key: "amountCents", ascending: false)]
        return (try? context.fetch(request)) ?? [expense]
    }

    // MARK: Saving

    static func save() throws {
        guard context.hasChanges else { return }
        try context.save()
        refreshSnapshot()
    }

    /// Rewrites the widget's copy of this month's numbers.
    static func refreshSnapshot() {
        guard let household = currentHousehold() else { return }
        SnapshotStore.write(summary(for: household))
        BudgetNotifier.checkCategoryAlerts()
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
