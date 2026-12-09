import CoreData
import Foundation

/// Bills that are added to the budget automatically each month.
///
/// Only the budget's owner's devices post them, so two phones don't both add the same
/// bill before iCloud syncs. Each posted expense carries "bill:<bill id>:<yyyy-MM>" in
/// `externalID`, so a bill is never added twice in a month.
@MainActor
enum RecurringBills {
    static func bills(in household: Household) -> [RecurringBill] {
        ((household.recurringBills as? Set<RecurringBill>) ?? [])
            .sorted { ($0.dayOfMonth, $0.displayName) < ($1.dayOfMonth, $1.displayName) }
    }

    @discardableResult
    static func add(name: String, merchant: String?, amountCents: Int64, dayOfMonth: Int,
                    category: BudgetCategory?, spender: String?, to household: Household) throws -> RecurringBill {
        let bill = BudgetStore.insert(RecurringBill.self, near: household, in: BudgetStore.context)
        bill.id = UUID()
        bill.createdAt = .now
        bill.household = household
        update(bill, name: name, merchant: merchant, amountCents: amountCents, dayOfMonth: dayOfMonth,
               category: category, spender: spender, isActive: true)
        try BudgetStore.save()
        return bill
    }

    static func update(_ bill: RecurringBill, name: String, merchant: String?, amountCents: Int64,
                       dayOfMonth: Int, category: BudgetCategory?, spender: String?, isActive: Bool) {
        bill.name = name
        bill.merchant = merchant?.nilIfEmpty
        bill.amountCents = amountCents
        bill.dayOfMonth = Int16(min(max(dayOfMonth, 1), 31))
        bill.category = category
        bill.spenderName = spender?.nilIfEmpty
        bill.isActive = isActive
    }

    /// The day this month the bill is due (the 31st becomes the 30th in a 30-day month).
    static func dueDate(for bill: RecurringBill, in month: Date = .now) -> Date {
        let calendar = Calendar.current
        let start = BudgetStore.monthInterval(for: month).start
        let days = calendar.range(of: .day, in: .month, for: start)?.count ?? 28
        let day = min(Int(bill.dayOfMonth), days)
        let date = calendar.date(byAdding: .day, value: day - 1, to: start) ?? start
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
    }

    static func externalID(for bill: RecurringBill, month: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month], from: month)
        return String(format: "bill:%@:%04d-%02d", bill.id?.uuidString ?? "?", components.year ?? 0, components.month ?? 0)
    }

    static func isPosted(_ bill: RecurringBill, month: Date = .now) -> Bool {
        let request = Expense.request()
        request.predicate = NSPredicate(format: "externalID == %@", externalID(for: bill, month: month))
        request.fetchLimit = 1
        return ((try? BudgetStore.context.count(for: request)) ?? 0) > 0
    }

    /// Bills not yet added this month, soonest first.
    static func upcoming(in household: Household, month: Date = .now) -> [RecurringBill] {
        bills(in: household).filter { $0.isActive && $0.isDue(in: month) && !isPosted($0, month: month) }
    }

    /// Adds every bill that's due by now this month and hasn't been added yet.
    /// Returns the bills that were posted.
    @discardableResult
    static func postDue(now: Date = .now) -> [RecurringBill] {
        guard let household = BudgetStore.currentHousehold(),
              PersistenceController.shared.isOwner(of: household) else { return [] }
        var posted: [RecurringBill] = []
        for bill in bills(in: household) where bill.isActive && bill.isDue(in: now) {
            let due = dueDate(for: bill, in: now)
            guard due <= now, !isPosted(bill, month: now) else { continue }
            _ = try? BudgetStore.addExpense(
                amountCents: bill.amountCents, category: bill.category, merchant: bill.merchant ?? bill.displayName,
                note: nil, date: due, source: .recurring, household: household,
                spender: bill.spenderName, externalID: externalID(for: bill, month: now), save: false)
            posted.append(bill)
        }
        if !posted.isEmpty { try? BudgetStore.save() }
        return posted
    }
}
