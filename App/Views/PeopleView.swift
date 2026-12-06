import SwiftUI
import Charts
import CoreData

/// Who-spent-what breakdown for a month.
struct PeopleView: View {
    let household: Household
    @State private var month = Date.now

    var body: some View {
        NavigationStack {
            SpenderBreakdown(household: household, month: month)
                .navigationTitle("Who Spent")
                .navigationSubtitle(MonthPicker.label(for: month))
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { MonthPicker(month: $month) }
                }
        }
    }
}

private struct SpenderBreakdown: View {
    let household: Household
    @FetchRequest private var expenses: FetchedResults<Expense>

    init(household: Household, month: Date) {
        self.household = household
        let interval = BudgetStore.monthInterval(for: month)
        _expenses = FetchRequest(
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)],
            predicate: NSPredicate(format: "household == %@ AND excludeFromBudget == NO AND date >= %@ AND date < %@",
                                   household, interval.start as NSDate, interval.end as NSDate)
        )
    }

    private struct Slice: Identifiable {
        let spender: String
        let category: String
        let cents: Int64
        var id: String { spender + "|" + category }
    }

    private var slices: [Slice] {
        var totals: [String: Int64] = [:]
        for e in expenses {
            let key = (e.spenderName ?? "Someone") + "|" + (e.category.map { "\($0.displayEmoji) \($0.displayName)" } ?? "❔ Uncategorized")
            totals[key, default: 0] += e.amountCents
        }
        return totals.map { key, cents in
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            return Slice(spender: parts[0], category: parts.count > 1 ? parts[1] : "", cents: cents)
        }
        .sorted { $0.cents > $1.cents }
    }

    private var bySpender: [(String, Int64)] {
        Dictionary(grouping: expenses) { $0.spenderName ?? "Someone" }
            .map { ($0.key, $0.value.reduce(0) { $0 + $1.amountCents }) }
            .sorted { $0.1 > $1.1 }
    }

    var body: some View {
        let total = expenses.reduce(Int64(0)) { $0 + $1.amountCents }
        List {
            if expenses.isEmpty {
                ContentUnavailableView("No spending this month", systemImage: "person.2")
            } else {
                Section {
                    Chart(slices) { slice in
                        BarMark(x: .value("Amount", Double(slice.cents) / 100),
                                y: .value("Person", slice.spender))
                            .foregroundStyle(by: .value("Category", slice.category))
                    }
                    .chartLegend(position: .bottom, alignment: .leading)
                    .frame(height: max(140, CGFloat(bySpender.count) * 70))
                    .padding(.vertical, 8)
                }
                Section("Totals") {
                    ForEach(bySpender, id: \.0) { name, cents in
                        HStack {
                            Text(name).font(.body.weight(.medium))
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(Money.format(cents)).monospacedDigit()
                                Text(total > 0 ? (Double(cents) / Double(total)).formatted(.percent.precision(.fractionLength(0))) : "")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("By category") {
                    ForEach(slices) { slice in
                        LabeledContent("\(slice.spender) — \(slice.category)", value: Money.format(slice.cents))
                            .monospacedDigit()
                    }
                }
            }
        }
        .readableContentWidth()
    }
}
