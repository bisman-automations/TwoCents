import SwiftUI
import CoreData

struct WatchHomeView: View {
    let household: Household
    @FetchRequest private var expenses: FetchedResults<Expense>
    @FetchRequest private var categories: FetchedResults<BudgetCategory>
    @State private var logging = false

    init(household: Household) {
        self.household = household
        let interval = BudgetStore.monthInterval(for: .now)
        _expenses = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)],
                                 predicate: NSPredicate(format: "household == %@ AND date >= %@ AND date < %@",
                                                        household, interval.start as NSDate, interval.end as NSDate))
        _categories = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "sortOrder", ascending: true)],
                                   predicate: NSPredicate(format: "household == %@ AND isArchived == NO AND name != %@",
                                                          household, Household.overallBudgetMarker))
    }

    var body: some View {
        var summary = BudgetStore.summary(month: .now, household: household,
                                          categories: Array(categories), expenses: Array(expenses))
        summary.overallLimitCents = household.overallBudgetCents
        let tightest = summary.categories.filter { $0.availableCents > 0 }.sorted { $0.progress > $1.progress }
        return List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary.totalRemainingCents >= 0 ? "Left in \(Date.now.formatted(.dateTime.month(.wide)))" : "Over budget")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(Money.format(abs(summary.totalRemainingCents), showCents: false))
                        .font(.system(.title, design: .rounded).bold())
                        .foregroundStyle(summary.totalRemainingCents < 0 ? .red : .primary)
                    ProgressView(value: summary.progress)
                        .tint(summary.totalRemainingCents < 0 ? .red : .green)
                }
                .listRowBackground(Color.clear)

                Button { logging = true } label: {
                    Label("Log Expense", systemImage: "plus.circle.fill")
                }
                .tint(.green)
            }

            Section("Categories") {
                ForEach(tightest) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("\(row.emoji) \(row.name)").lineLimit(1)
                            Spacer()
                        }
                        Text(row.isOver ? "\(Money.format(-row.remainingCents, showCents: false)) over"
                                        : "\(Money.format(row.remainingCents, showCents: false)) left")
                            .font(.footnote)
                            .foregroundStyle(row.isOver ? .red : .secondary)
                        ProgressView(value: row.progress)
                            .tint(row.isOver ? .red : (row.progress > 0.85 ? .orange : .green))
                    }
                }
            }
        }
        .navigationTitle("Two Cents")
        .sheet(isPresented: $logging) {
            NavigationStack { WatchAmountEntry(household: household) { logging = false } }
        }
    }
}

/// A big number pad: faster than the keyboard on a watch.
private struct WatchAmountEntry: View {
    let household: Household
    let onDone: () -> Void
    @State private var digits = ""

    private var cents: Int64 { Int64(digits) ?? 0 }
    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "00", "0", "⌫"]

    var body: some View {
        VStack(spacing: 4) {
            Text(Money.format(cents))
                .font(.system(.title2, design: .rounded).bold())
                .monospacedDigit()
                .minimumScaleFactor(0.6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    Button {
                        if key == "⌫" { digits = String(digits.dropLast()) }
                        else if digits.count < 7 { digits += key }
                    } label: {
                        Text(key).font(.title3).frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(key == "⌫" ? "Delete" : key)
                }
            }
            NavigationLink {
                WatchCategoryPicker(household: household, cents: cents, onDone: onDone)
            } label: {
                Text("Next").frame(maxWidth: .infinity)
            }
            .tint(.green)
            .disabled(cents == 0)
        }
        .navigationTitle("Amount")
    }
}

private struct WatchCategoryPicker: View {
    let household: Household
    let cents: Int64
    let onDone: () -> Void
    @State private var saved: String?

    var body: some View {
        List(household.activeCategories) { category in
            Button {
                _ = try? BudgetStore.addExpense(amountCents: cents, category: category, merchant: nil,
                                                note: nil, source: .app, household: household)
                let left = BudgetStore.remaining(in: category)
                saved = "\(Money.format(cents)) to \(category.displayName). \(Money.format(left, showCents: false)) left."
            } label: {
                Text("\(category.displayEmoji) \(category.displayName)")
            }
        }
        .navigationTitle(Money.format(cents))
        .alert("Logged", isPresented: .constant(saved != nil)) {
            Button("Done") { saved = nil; onDone() }
        } message: { Text(saved ?? "") }
    }
}
