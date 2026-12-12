import SwiftUI
import CoreData

struct BudgetView: View {
    @ObservedObject var household: Household
    @Binding var showingAdd: Bool
    @State private var month = Date.now

    var body: some View {
        NavigationStack {
            MonthBudgetList(household: household, month: month)
                .navigationTitle(household.displayName)
                .navigationSubtitle(MonthPicker.label(for: month))
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        MonthPicker(month: $month)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { showingAdd = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("Add expense")
                    }
                }
        }
    }
}

struct MonthPicker: View {
    @Binding var month: Date
    @State private var showingJump = false

    /// "December 2026"
    static func label(for month: Date) -> String {
        month.formatted(.dateTime.month(.wide).year())
    }

    var body: some View {
        HStack(spacing: 6) {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous month")
            Button { showingJump = true } label: {
                Text(month.formatted(.dateTime.month(.abbreviated).year()))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()   // keep the toolbar from squeezing the month out
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Self.label(for: month))
            .accessibilityHint("Choose a month")
            .popover(isPresented: $showingJump) {
                MonthJumpGrid(month: $month) { showingJump = false }
                    .presentationCompactAdaptation(.popover)
            }
            Button { shift(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Next month")
                .disabled(Calendar.current.isDate(month, equalTo: .now, toGranularity: .month))
        }
        .padding(.horizontal, 4)
    }

    private func shift(_ months: Int) {
        month = Calendar.current.date(byAdding: .month, value: months, to: month) ?? month
    }
}

private struct MonthBudgetList: View {
    @ObservedObject var household: Household
    let month: Date
    @FetchRequest private var expenses: FetchedResults<Expense>
    @FetchRequest private var categories: FetchedResults<BudgetCategory>
    /// Watched separately so changing the overall budget redraws this screen.
    @FetchRequest private var overallRecord: FetchedResults<BudgetCategory>
    @FetchRequest private var incomes: FetchedResults<Income>
    @FetchRequest private var goals: FetchedResults<Goal>
    /// Watched so goal progress redraws when money is added.
    @FetchRequest private var contributions: FetchedResults<GoalContribution>

    init(household: Household, month: Date) {
        _household = ObservedObject(wrappedValue: household)
        self.month = month
        let interval = BudgetStore.monthInterval(for: month)
        _expenses = FetchRequest(
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)],
            predicate: NSPredicate(format: "household == %@ AND date >= %@ AND date < %@",
                                   household, interval.start as NSDate, interval.end as NSDate)
        )
        _categories = FetchRequest(
            sortDescriptors: [NSSortDescriptor(key: "sortOrder", ascending: true),
                              NSSortDescriptor(key: "name", ascending: true)],
            predicate: NSPredicate(format: "household == %@ AND isArchived == NO AND name != %@",
                                   household, Household.overallBudgetMarker)
        )
        _overallRecord = FetchRequest(
            sortDescriptors: [],
            predicate: NSPredicate(format: "household == %@ AND name == %@", household, Household.overallBudgetMarker)
        )
        _incomes = FetchRequest(
            sortDescriptors: [],
            predicate: NSPredicate(format: "household == %@ AND date >= %@ AND date < %@",
                                   household, interval.start as NSDate, interval.end as NSDate)
        )
        _goals = FetchRequest(
            sortDescriptors: [NSSortDescriptor(key: "createdAt", ascending: true)],
            predicate: NSPredicate(format: "household == %@ AND isArchived == NO", household)
        )
        _contributions = FetchRequest(sortDescriptors: [], predicate: NSPredicate(format: "household == %@", household))
    }

    var body: some View {
        let summary = makeSummary()
        let isThisMonth = Calendar.current.isDate(month, equalTo: .now, toGranularity: .month)
        List {
            Section {
                TotalCard(summary: summary)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if isThisMonth && household.isEnabled(.leftoverSweep) {
                LeftoverSweepBanner(household: household)
            }
            if household.isEnabled(.plan) {
                Section {
                    NavigationLink { PlanView(household: household, month: month) } label: {
                        Label("Monthly Plan", systemImage: BudgetFeature.plan.systemImage)
                    }
                }
            }
            IncomeSection(household: household, month: month, summary: summary)
            Section("Categories") {
                ForEach(summary.categories) { row in
                    NavigationLink {
                        CategoryExpensesView(title: "\(row.emoji) \(row.name)",
                                             expenses: expenses.filter { matches($0, row) })
                    } label: {
                        CategoryRow(row: row)
                    }
                }
            }
            GoalsSection(household: household, goals: Array(goals))
            if isThisMonth {
                UpcomingBillsSection(household: household)
            }
        }
        .readableContentWidth()
        .onAppear {
            if household.isEnabled(.emergencyFund) { BudgetStore.refreshEmergencyTargets(in: household) }
        }
    }

    private func makeSummary() -> MonthSummary {
        _ = contributions.count
        var summary = BudgetStore.summary(month: month, household: household,
                                          categories: Array(categories), expenses: Array(expenses),
                                          incomeCents: incomes.reduce(0) { $0 + $1.amountCents })
        let overall = overallRecord.first?.monthlyLimitCents ?? 0
        summary.overallLimitCents = overall > 0 ? overall : nil
        return summary
    }

    private func matches(_ expense: Expense, _ row: CategorySummary) -> Bool {
        if let category = expense.category, !category.isArchived { return category.id == row.id }
        return row.name == "Uncategorized"
    }
}

struct TotalCard: View {
    let summary: MonthSummary

    /// "Left in December" / "Over budget in November 2025".
    private var headline: String {
        let calendar = Calendar.current
        let sameYear = calendar.isDate(summary.month, equalTo: .now, toGranularity: .year)
        let name = summary.month.formatted(sameYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
        return summary.totalRemainingCents >= 0 ? "Left in \(name)" : "Over budget in \(name)"
    }

    var body: some View {
        VStack(spacing: 12) {
            Text(headline)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(Money.format(abs(summary.totalRemainingCents), showCents: false))
                .font(.system(size: 48, weight: .bold, design: .rounded))
                .foregroundStyle(summary.totalRemainingCents >= 0 ? Color.primary : Color.red)
                .contentTransition(.numericText())
            ProgressView(value: summary.progress)
                .tint(summary.totalRemainingCents >= 0 ? .accentColor : .red)
            HStack {
                Text("\(Money.format(summary.totalSpentCents, showCents: false)) spent")
                Spacer()
                Text("\(Money.format(summary.totalLimitCents, showCents: false)) budget")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            if let unassigned = summary.unassignedCents, unassigned != 0 {
                Text(unassigned > 0
                     ? "\(Money.format(unassigned, showCents: false)) not assigned to a category"
                     : "Categories add up to \(Money.format(-unassigned, showCents: false)) more than your overall budget")
                    .font(.caption)
                    .foregroundStyle(unassigned > 0 ? Color.secondary : Color.orange)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct CategoryRow: View {
    let row: CategorySummary

    var body: some View {
        HStack(spacing: 12) {
            Text(row.emoji).font(.title2)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(row.name).font(.body.weight(.medium))
                    Spacer()
                    if row.limitCents > 0 || row.carryCents != 0 {
                        Text(row.isOver
                             ? "\(Money.format(-row.remainingCents, showCents: false)) over"
                             : "\(Money.format(row.remainingCents, showCents: false)) left")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(row.isOver ? .red : .primary)
                    } else {
                        Text(Money.format(row.spentCents, showCents: false))
                            .font(.subheadline.weight(.semibold))
                    }
                }
                if row.limitCents > 0 || row.carryCents != 0 {
                    ProgressView(value: row.progress)
                        .tint(row.isOver ? .red : (row.progress > 0.85 ? .orange : .accentColor))
                    Text(row.carryCents == 0
                         ? "\(Money.format(row.spentCents, showCents: false)) of \(Money.format(row.limitCents, showCents: false))"
                         : "\(Money.format(row.spentCents, showCents: false)) of \(Money.format(row.availableCents, showCents: false)) · \(row.carryCents > 0 ? "+" : "−")\(Money.format(abs(row.carryCents), showCents: false)) rolled over")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct CategoryExpensesView: View {
    let title: String
    let expenses: [Expense]

    var body: some View {
        List {
            if expenses.isEmpty {
                ContentUnavailableView("Nothing yet", systemImage: "tray",
                                       description: Text("No expenses in this category this month."))
            }
            ForEach(expenses) { expense in
                ExpenseRow(expense: expense)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
