import SwiftUI
import CoreData

struct ActivityView: View {
    let household: Household
    @Binding var showingAdd: Bool
    @FetchRequest private var expenses: FetchedResults<Expense>
    @State private var editing: Expense?

    init(household: Household, showingAdd: Binding<Bool>) {
        self.household = household
        _showingAdd = showingAdd
        _expenses = FetchRequest(
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false),
                              NSSortDescriptor(key: "createdAt", ascending: false)],
            predicate: NSPredicate(format: "household == %@", household),
            animation: .default
        )
    }

    private var days: [(day: Date, items: [Expense])] {
        let grouped = Dictionary(grouping: expenses) { Calendar.current.startOfDay(for: $0.date ?? .distantPast) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0] ?? []) }
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    var body: some View {
        NavigationStack {
            List {
                if expenses.isEmpty {
                    ContentUnavailableView {
                        Label("No expenses yet", systemImage: "tray")
                    } description: {
                        Text("Add one here, in Messages, or say \"Log an expense in Two Cents\" to Siri.")
                    } actions: {
                        Button("Add Expense") { showingAdd = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
                ForEach(days, id: \.day) { day in
                    Section {
                        ForEach(day.items) { expense in
                            Button { editing = expense } label: { ExpenseRow(expense: expense) }
                                .buttonStyle(.plain)
                                .swipeActions {
                                    if PersistenceController.shared.canEdit(expense) {
                                        Button(role: .destructive) {
                                            try? BudgetStore.delete(expense)
                                        } label: { Label("Delete", systemImage: "trash") }
                                    }
                                }
                        }
                    } header: {
                        HStack {
                            Text(dayTitle(day.day))
                            Spacer()
                            Text(Money.format(day.items.reduce(0) { $0 + $1.amountCents }))
                        }
                    }
                }
            }
            .navigationTitle("Activity")
            .toolbar {
                Button { showingAdd = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add expense")
            }
            .sheet(item: $editing) { expense in
                ExpenseEditorView(household: household, expense: expense)
            }
        }
    }
}

struct ExpenseRow: View {
    @ObservedObject var expense: Expense

    var body: some View {
        HStack(spacing: 12) {
            Text(expense.category?.displayEmoji ?? "❔")
                .font(.title2)
                .frame(width: 40, height: 40)
                .background(.fill.tertiary, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(expense.title).font(.body.weight(.medium)).lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: expense.expenseSource.systemImage)
                    Text([expense.spenderName, expense.category?.displayName].compactMap { $0 }.joined(separator: " · "))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let note = expense.note {
                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Text(Money.format(expense.amountCents))
                .font(.body.weight(.semibold))
                .monospacedDigit()
        }
        .contentShape(Rectangle())
    }
}
