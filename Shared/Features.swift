import CoreData
import Foundation

// MARK: - Optional features

/// Optional features a budget can turn on in Settings → Features. They're stored on the
/// budget, so both spouses see the same features.
enum BudgetFeature: String, CaseIterable, Identifiable {
    case plan, paySchedule, emergencyFund, leftoverSweep, averages
    case givingRecipients, reimbursements, nonMonthlyBills, debts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plan: "Monthly Plan"
        case .paySchedule: "Paycheck Schedule"
        case .emergencyFund: "Emergency Fund Goal"
        case .leftoverSweep: "Leftover to Savings"
        case .averages: "Averages and Suggested Limits"
        case .givingRecipients: "Giving by Recipient"
        case .reimbursements: "Reimbursements"
        case .nonMonthlyBills: "Yearly Bills and Insurance"
        case .debts: "Debt Payoff"
        }
    }

    var summary: String {
        switch self {
        case .plan: "Budgeted vs. actual for the month: paychecks, bills and spending, and what's left."
        case .paySchedule: "Each person's pay schedule, so the plan expects every paycheck, including third-paycheck months."
        case .emergencyFund: "A goal sized as 3 to 6 months of your expenses, which updates as your budget changes."
        case .leftoverSweep: "At the start of a month, move last month's leftover money into a goal."
        case .averages: "Your 3- and 6-month averages next to each limit, with a suggestion when a limit is off."
        case .givingRecipients: "Giving totals for each church or charity, and a year-end statement for taxes."
        case .reimbursements: "Mark expenses you'll be paid back for (FSA, HSA, insurance, work) and match the money when it comes."
        case .nonMonthlyBills: "Bills due every 3, 6 or 12 months, insurance policies with renewal dates, and what to set aside each month."
        case .debts: "Loans and card balances with a payoff date, and how much sooner extra payments get you there."
        }
    }

    var systemImage: String {
        switch self {
        case .plan: "list.bullet.clipboard"
        case .paySchedule: "calendar.badge.clock"
        case .emergencyFund: "lifepreserver"
        case .leftoverSweep: "arrow.down.to.line.circle"
        case .averages: "chart.line.uptrend.xyaxis"
        case .givingRecipients: "heart.text.square"
        case .reimbursements: "arrow.uturn.backward.circle"
        case .nonMonthlyBills: "calendar.badge.exclamationmark"
        case .debts: "creditcard.trianglebadge.exclamationmark"
        }
    }
}

extension Household {
    var features: Set<BudgetFeature> {
        Set((enabledFeatures ?? "").split(separator: ",").compactMap { BudgetFeature(rawValue: String($0)) })
    }

    func isEnabled(_ feature: BudgetFeature) -> Bool { features.contains(feature) }

    func setEnabled(_ feature: BudgetFeature, _ on: Bool) {
        var set = features
        if on { set.insert(feature) } else { set.remove(feature) }
        enabledFeatures = set.map(\.rawValue).sorted().joined(separator: ",").nilIfEmpty
    }

    var paySchedulesList: [PaySchedule] {
        ((paySchedules as? Set<PaySchedule>) ?? []).filter(\.isActive)
            .sorted { ($0.personName ?? "", $0.createdAt ?? .distantPast) < ($1.personName ?? "", $1.createdAt ?? .distantPast) }
    }

    var debtsList: [Debt] {
        ((debts as? Set<Debt>) ?? []).filter(\.isActive).sorted { $0.balanceCents > $1.balanceCents }
    }
}

// MARK: - Reset tools

@MainActor
enum ResetTools {
    /// Rollover starts over this month: carry from earlier months is dropped.
    static func restartRollover(in household: Household, category: BudgetCategory? = nil, from date: Date = .now) throws {
        let start = BudgetStore.monthInterval(for: date).start
        if let category { category.rolloverStartDate = start } else { household.rolloverStartDate = start }
        try BudgetStore.save()
    }

    /// Forgets which category each merchant goes in (learned from your picks).
    /// Merchant names stay.
    static func clearMerchantRules(in household: Household) throws {
        for rule in (household.merchantRules as? Set<MerchantRule>) ?? [] {
            if rule.displayName?.nilIfEmpty != nil { rule.category = nil } else { BudgetStore.context.delete(rule) }
        }
        try BudgetStore.save()
    }

    /// Forgets card names and cardholder names chosen in imports, on this device.
    static func forgetImportNames() {
        for key in ["cardNames", "lastImportCard", "cardholderNames", ImportHistory.key] {
            AppConfig.sharedDefaults.removeObject(forKey: key)
        }
    }

    /// Deletes the expenses and income added by the most recent import on this device.
    @discardableResult
    static func undoLastImport(in household: Household) throws -> Int {
        let ids = ImportHistory.lastImportIDs
        guard !ids.isEmpty else { return 0 }
        var removed = 0
        let expenses = Expense.request()
        expenses.predicate = NSPredicate(format: "household == %@ AND externalID IN %@", household, ids)
        for e in (try? BudgetStore.context.fetch(expenses)) ?? [] { BudgetStore.context.delete(e); removed += 1 }
        let incomes = Income.request()
        incomes.predicate = NSPredicate(format: "household == %@ AND externalID IN %@", household, ids)
        for i in (try? BudgetStore.context.fetch(incomes)) ?? [] { BudgetStore.context.delete(i); removed += 1 }
        try BudgetStore.save()
        ImportHistory.clear()
        return removed
    }
}

/// Remembers what the last import added, so it can be undone.
enum ImportHistory {
    static let key = "lastImportIDs"
    static let dateKey = "lastImportDate"

    static var lastImportIDs: [String] { AppConfig.sharedDefaults.stringArray(forKey: key) ?? [] }
    static var lastImportDate: Date? { AppConfig.sharedDefaults.object(forKey: dateKey) as? Date }

    static func record(_ ids: [String]) {
        AppConfig.sharedDefaults.set(ids, forKey: key)
        AppConfig.sharedDefaults.set(Date.now, forKey: dateKey)
    }

    static func clear() {
        AppConfig.sharedDefaults.removeObject(forKey: key)
        AppConfig.sharedDefaults.removeObject(forKey: dateKey)
    }
}

// MARK: - Monthly plan

/// Budgeted vs. actual for one month: expected paychecks, bills and spending.
struct MonthPlan {
    struct Paycheck: Identifiable {
        let id: String
        let name: String
        let person: String
        let date: Date
        let expectedCents: Int64
        let receivedCents: Int64?
    }

    struct BillLine: Identifiable {
        let id: NSManagedObjectID
        let bill: RecurringBill
        let dueDate: Date
        let paidCents: Int64?
    }

    var paychecks: [Paycheck] = []
    /// Income logged this month that doesn't match an expected paycheck.
    var otherIncomeCents: Int64 = 0
    var bills: [BillLine] = []
    /// Category limits, without categories that only hold bills.
    var spendingBudgetCents: Int64 = 0
    var spentCents: Int64 = 0
    var goalSetAsideCents: Int64 = 0
    /// What to put away each month for bills due every few months.
    var nonMonthlySetAsideCents: Int64 = 0

    var expectedIncomeCents: Int64 { paychecks.reduce(0) { $0 + $1.expectedCents } }
    var receivedIncomeCents: Int64 { paychecks.reduce(0) { $0 + ($1.receivedCents ?? 0) } + otherIncomeCents }
    var billsCents: Int64 { bills.reduce(0) { $0 + $1.bill.amountCents } }
    var billsPaidCents: Int64 { bills.reduce(0) { $0 + ($1.paidCents ?? 0) } }

    /// Expected income minus bills, spending, goals and set-asides.
    var plannedLeftoverCents: Int64 {
        max(expectedIncomeCents, receivedIncomeCents) - billsCents - spendingBudgetCents
            - goalSetAsideCents - nonMonthlySetAsideCents
    }

    /// Money in so far minus everything spent so far (bills included).
    var actualLeftoverCents: Int64 { receivedIncomeCents - spentCents }

    var hasThirdPaycheck: Bool {
        Dictionary(grouping: paychecks, by: \.person).values.contains { $0.count >= 3 }
    }
}

@MainActor
extension BudgetStore {
    static func plan(for household: Household, month: Date) -> MonthPlan {
        var plan = MonthPlan()
        let interval = monthInterval(for: month)
        let expenses = self.expenses(in: household, month: month).filter { !$0.excludeFromBudget }
        let incomes = self.incomes(in: household, month: month)
        plan.spentCents = expenses.reduce(0) { $0 + $1.amountCents }

        // Paychecks: match logged income to each expected payday (same person, within 5 days).
        var unmatched = incomes
        if household.isEnabled(.paySchedule) {
            for schedule in household.paySchedulesList {
                for (n, day) in schedule.paydays(in: month).enumerated() {
                    let match = unmatched.enumerated()
                        .filter { _, income in
                            guard let date = income.date, abs(date.timeIntervalSince(day)) <= 5 * 86_400 else { return false }
                            return income.spenderName == nil || schedule.personName == nil
                                || income.spenderName == schedule.personName
                        }
                        .min { abs($0.element.amountCents - schedule.amountCents) < abs($1.element.amountCents - schedule.amountCents) }
                    if let match { unmatched.remove(at: match.offset) }
                    let ordinal = ["1st", "2nd", "3rd", "4th", "5th"][min(n, 4)]
                    plan.paychecks.append(MonthPlan.Paycheck(
                        id: "\(schedule.objectID.uriRepresentation())-\(n)",
                        name: "\(schedule.personName ?? schedule.displayName)'s \(ordinal) paycheck",
                        person: schedule.personName ?? "",
                        date: day, expectedCents: schedule.amountCents,
                        receivedCents: match?.element.amountCents))
                }
            }
        }
        plan.otherIncomeCents = unmatched.reduce(0) { $0 + $1.amountCents }

        // Bills due this month, paid when the bill's expense was posted or a matching one exists.
        var billCategoryIDs = Set<NSManagedObjectID>()
        for bill in RecurringBills.bills(in: household) where bill.isActive && bill.isDue(in: month) {
            if let category = bill.category { billCategoryIDs.insert(category.objectID) }
            let posted = expenses.first { $0.externalID == RecurringBills.externalID(for: bill, month: month) }
            let key = (bill.merchant ?? bill.displayName).lowercased()
            let similar = posted ?? expenses.first { e in
                let m = (e.merchant ?? "").lowercased()
                return !key.isEmpty && (m.contains(key) || key.contains(m) && !m.isEmpty)
                    && abs(e.amountCents - bill.amountCents) <= max(bill.amountCents / 5, 500)
            }
            plan.bills.append(MonthPlan.BillLine(id: bill.objectID, bill: bill,
                                                 dueDate: RecurringBills.dueDate(for: bill, in: interval.start),
                                                 paidCents: similar?.amountCents))
        }
        plan.bills.sort { $0.dueDate < $1.dueDate }

        // Spending budget: category limits, minus categories that only hold bills (their bills
        // are counted above), so nothing is counted twice.
        let income = incomes.reduce(0) { $0 + $1.amountCents }
        let billTotalsByCategory = Dictionary(grouping: plan.bills.filter { $0.bill.category != nil },
                                              by: { $0.bill.category!.objectID })
            .mapValues { $0.reduce(Int64(0)) { $0 + $1.bill.amountCents } }
        plan.spendingBudgetCents = household.activeCategories.reduce(0) { total, category in
            let limit = category.limit(income: max(income, plan.expectedIncomeCents))
            let bills = billTotalsByCategory[category.objectID] ?? 0
            return total + max(limit - bills, 0)
        }
        plan.goalSetAsideCents = household.activeGoals.reduce(0) { $0 + $1.monthlyCents }
        if household.isEnabled(.nonMonthlyBills) {
            plan.nonMonthlySetAsideCents = RecurringBills.bills(in: household)
                .filter { $0.isActive && $0.interval > 1 }
                .reduce(0) { $0 + $1.monthlySetAsideCents }
        }
        return plan
    }

    // MARK: Emergency fund

    /// A month of expenses: category limits, plus bills outside them, plus set-asides for
    /// bills that aren't monthly.
    static func monthlyExpenses(for household: Household, month: Date = .now) -> Int64 {
        let plan = plan(for: household, month: month)
        let monthlyBills = RecurringBills.bills(in: household).filter { $0.isActive && $0.interval == 1 }
            .reduce(Int64(0)) { $0 + $1.amountCents }
        let setAside = RecurringBills.bills(in: household).filter { $0.isActive && $0.interval > 1 }
            .reduce(Int64(0)) { $0 + $1.monthlySetAsideCents }
        return plan.spendingBudgetCents + monthlyBills + setAside
    }

    /// Keeps emergency-fund goals sized to N months of the current expenses.
    static func refreshEmergencyTargets(in household: Household) {
        let goals = household.activeGoals.filter { $0.kind == "emergency" && $0.monthsOfExpenses > 0 }
        guard !goals.isEmpty else { return }
        let month = monthlyExpenses(for: household)
        var changed = false
        for goal in goals {
            let target = month * Int64(goal.monthsOfExpenses)
            if target > 0, goal.targetCents != target { goal.targetCents = target; changed = true }
        }
        if changed { try? save() }
    }

    // MARK: Leftover to savings

    static func monthKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// Last month's leftover money, when it hasn't been moved to a goal or dismissed yet.
    static func unsweptLeftover(in household: Household, now: Date = .now) -> (month: Date, cents: Int64)? {
        guard household.isEnabled(.leftoverSweep),
              let last = Calendar.current.date(byAdding: .month, value: -1, to: monthInterval(for: now).start)
        else { return nil }
        let key = monthKey(last)
        let dismissed = AppConfig.sharedDefaults.stringArray(forKey: "dismissedSweeps") ?? []
        guard !dismissed.contains(key) else { return nil }
        let swept = GoalContribution.request()
        swept.predicate = NSPredicate(format: "household == %@ AND sweepMonth == %@", household, key)
        guard ((try? context.count(for: swept)) ?? 0) == 0 else { return nil }

        let summary = summary(for: household, month: last)
        let income = incomeTotal(in: household, month: last)
        let leftover = income > 0 ? income - summary.totalSpentCents : summary.totalRemainingCents
        return leftover > 0 ? (last, leftover) : nil
    }

    static func sweep(_ cents: Int64, from month: Date, into goal: Goal) throws {
        let entry = try contribute(cents, to: goal, note: "Left over in \(month.formatted(.dateTime.month(.wide)))", date: .now)
        entry.sweepMonth = monthKey(month)
        try save()
    }

    static func dismissSweep(for month: Date) {
        var dismissed = AppConfig.sharedDefaults.stringArray(forKey: "dismissedSweeps") ?? []
        dismissed.append(monthKey(month))
        AppConfig.sharedDefaults.set(Array(dismissed.suffix(24)), forKey: "dismissedSweeps")
    }

    /// Everything moved from leftovers into goals.
    static func totalSwept(in household: Household) -> Int64 {
        let request = GoalContribution.request()
        request.predicate = NSPredicate(format: "household == %@ AND sweepMonth != nil", household)
        return ((try? context.fetch(request)) ?? []).reduce(0) { $0 + $1.amountCents }
    }

    // MARK: Averages

    struct CategoryAverage: Identifiable {
        let id: NSManagedObjectID
        let category: BudgetCategory
        let limitCents: Int64
        let average3: Int64
        let average6: Int64
        let monthsWithData: Int
        /// A rounded limit to suggest, when the current one is well off the 3-month average.
        var suggestedLimit: Int64? {
            guard monthsWithData >= 2, limitCents > 0 || average3 > 0 else { return nil }
            let diff = abs(average3 - limitCents)
            guard diff >= max(limitCents / 10, 1_000) else { return nil }
            // Round up to the next $10.
            return ((average3 + 999) / 1_000) * 1_000
        }
    }

    /// Spending per category over the last 3 and 6 full months.
    static func averages(for household: Household, now: Date = .now) -> [CategoryAverage] {
        let calendar = Calendar.current
        let thisMonth = monthInterval(for: now).start
        guard let sixAgo = calendar.date(byAdding: .month, value: -6, to: thisMonth),
              let threeAgo = calendar.date(byAdding: .month, value: -3, to: thisMonth) else { return [] }
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@ AND excludeFromBudget == NO AND date >= %@ AND date < %@",
                                        household, sixAgo as NSDate, thisMonth as NSDate)
        let expenses = (try? context.fetch(request)) ?? []
        let income = incomeTotal(in: household, month: now)
        return household.activeCategories.map { category in
            let mine = expenses.filter { $0.category == category }
            let months = Set(mine.compactMap { $0.date.map { monthInterval(for: $0).start } })
            let six = mine.reduce(Int64(0)) { $0 + $1.amountCents }
            let three = mine.filter { ($0.date ?? .distantPast) >= threeAgo }.reduce(Int64(0)) { $0 + $1.amountCents }
            return CategoryAverage(id: category.objectID, category: category,
                                   limitCents: category.limit(income: income),
                                   average3: three / 3, average6: six / 6, monthsWithData: months.count)
        }
    }

    // MARK: Giving

    struct GivingRecipient: Identifiable {
        var id: String { name }
        let name: String
        let totalCents: Int64
        let gifts: [Expense]
        /// The raw merchant names behind this recipient (empty for gifts with no merchant).
        var rawNames: [String] = []
    }

    static func givingByRecipient(in household: Household, year: Int) -> [GivingRecipient] {
        let calendar = Calendar.current
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(byAdding: .year, value: 1, to: start) else { return [] }
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@ AND category.isGiving == YES AND excludeFromBudget == NO AND date >= %@ AND date < %@",
                                        household, start as NSDate, end as NSDate)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
        let gifts = (try? context.fetch(request)) ?? []
        // Grouped by merchant name, so a charity that shows up under several raw names
        // (a new card processor, a cut-off statement name) is one recipient.
        let label: (Expense) -> String = { $0.merchantName ?? $0.category?.displayName ?? "Giving" }
        return Dictionary(grouping: gifts) { MerchantNames.groupKey(label($0)) }
            .map { _, gifts in
                let name = Dictionary(grouping: gifts, by: label).max { $0.value.count < $1.value.count }?.key ?? "Giving"
                return GivingRecipient(name: name, totalCents: gifts.reduce(0) { $0 + $1.amountCents }, gifts: gifts,
                                       rawNames: Array(Set(gifts.compactMap { $0.merchant?.nilIfEmpty })).sorted())
            }
            .sorted { $0.totalCents > $1.totalCents }
    }

    // MARK: Reimbursements

    /// Reimbursable expenses not yet matched to money coming back.
    static func pendingReimbursements(in household: Household) -> [Expense] {
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@ AND isReimbursable == YES", household)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        let reimbursable = (try? context.fetch(request)) ?? []
        let matched = Set(matchedReimbursementIDs(in: household))
        return reimbursable.filter { $0.id.map { !matched.contains($0) } ?? true }
    }

    static func matchedReimbursementIDs(in household: Household) -> [UUID] {
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@ AND reimbursesExpenseID != nil", household)
        return ((try? context.fetch(request)) ?? []).compactMap(\.reimbursesExpenseID)
    }

    /// Refunds (negative expenses) from the last 6 months not yet matched to an expense.
    static func unmatchedRefunds(in household: Household) -> [Expense] {
        let since = Calendar.current.date(byAdding: .month, value: -6, to: .now) ?? .distantPast
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@ AND amountCents < 0 AND reimbursesExpenseID == nil AND date >= %@",
                                        household, since as NSDate)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        return (try? context.fetch(request)) ?? []
    }

    static func match(refund: Expense, to expense: Expense) throws {
        refund.reimbursesExpenseID = expense.id
        if refund.category == nil { refund.category = expense.category }
        try save()
    }
}

// MARK: - Debt payoff

enum DebtPayoff {
    struct Projection {
        let months: Int
        let interestCents: Int64
        var payoffDate: Date { Calendar.current.date(byAdding: .month, value: months, to: .now) ?? .now }
    }

    /// Month-by-month payoff with interest. nil when the payment doesn't cover the interest.
    static func project(balanceCents: Int64, aprPercent: Double, paymentCents: Int64) -> Projection? {
        guard balanceCents > 0 else { return Projection(months: 0, interestCents: 0) }
        guard paymentCents > 0 else { return nil }
        let rate = aprPercent / 100 / 12
        var balance = Double(balanceCents)
        var interest = 0.0
        var months = 0
        while balance > 0.5 && months < 600 {
            let charge = balance * rate
            guard Double(paymentCents) > charge else { return nil }
            interest += charge
            balance = balance + charge - Double(paymentCents)
            months += 1
        }
        return months >= 600 ? nil : Projection(months: months, interestCents: Int64(interest.rounded()))
    }
}
