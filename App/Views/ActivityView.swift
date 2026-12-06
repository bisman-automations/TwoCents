import SwiftUI
import CoreData

struct ActivityView: View {
    let household: Household
    @Binding var showingAdd: Bool
    @FetchRequest private var expenses: FetchedResults<Expense>
    @State private var editing: Expense?
    @State private var filter = ActivityFilter()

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

    private var filtered: [Expense] { expenses.filter(filter.matches) }

    private var days: [(day: Date, items: [Expense])] {
        let grouped = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.date ?? .distantPast) }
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
                if filter.isActive {
                    Section {
                        HStack {
                            Text("\(filtered.count) match\(filtered.count == 1 ? "" : "es")")
                            Spacer()
                            Text(Money.format(filtered.reduce(0) { $0 + $1.amountCents })).monospacedDigit()
                        }
                        .font(.subheadline.weight(.medium))
                    }
                }
                if filter.isActive && filtered.isEmpty && !expenses.isEmpty {
                    ContentUnavailableView.search(text: filter.text)
                }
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
                                .swipeActions(edge: .leading) {
                                    if PersistenceController.shared.canEdit(expense) {
                                        Button {
                                            expense.excludeFromBudget.toggle()
                                            try? BudgetStore.save()
                                        } label: {
                                            Label(expense.excludeFromBudget ? "Include" : "Leave Out",
                                                  systemImage: expense.excludeFromBudget ? "plus.circle" : "minus.circle")
                                        }
                                        .tint(.gray)
                                    }
                                }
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
                            Text(Money.format(day.items.filter { !$0.excludeFromBudget }.reduce(0) { $0 + $1.amountCents }))
                        }
                    }
                }
            }
            .readableContentWidth()
            .navigationTitle("Activity")
            .searchable(text: $filter.text, prompt: "Merchant, note, #tag, person")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ActivityFilterMenu(filter: $filter, household: household)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showingAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add expense")
                }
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
                    Text([expense.spenderName, expense.category?.displayName, expense.paymentCard].compactMap { $0 }.joined(separator: " · "))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let note = expense.note {
                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !expense.tagList.isEmpty || expense.receiptImage != nil || expense.splitGroupID != nil {
                    HStack(spacing: 6) {
                        if expense.receiptImage != nil {
                            Image(systemName: "doc.text.image").accessibilityLabel("Has receipt")
                        }
                        if expense.splitGroupID != nil {
                            Image(systemName: "square.split.2x1").accessibilityLabel("Split purchase")
                        }
                        Text(expense.tagList.map { "#\($0)" }.joined(separator: " ")).lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(.tint)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Money.format(expense.amountCents))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .strikethrough(expense.excludeFromBudget)
                    .foregroundStyle(expense.excludeFromBudget ? .secondary : .primary)
                if expense.excludeFromBudget {
                    Text("Not in budget").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

struct ActivityFilterMenu: View {
    @Binding var filter: ActivityFilter
    let household: Household
    @State private var people: [String] = []
    @State private var tags: [String] = []
    @State private var cards: [String] = []

    var body: some View {
        Menu {
            Picker("Category", selection: $filter.categoryID) {
                Text("All Categories").tag(UUID?.none)
                ForEach(household.activeCategories) { c in
                    Text("\(c.displayEmoji) \(c.displayName)").tag(c.id)
                }
            }
            if people.count > 1 {
                Picker("Person", selection: $filter.person) {
                    Text("Everyone").tag(String?.none)
                    ForEach(people, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
            if !tags.isEmpty {
                Picker("Tag", selection: $filter.tag) {
                    Text("Any Tag").tag(String?.none)
                    ForEach(tags, id: \.self) { Text("#\($0)").tag(String?.some($0)) }
                }
            }
            if !cards.isEmpty {
                Picker("Card", selection: $filter.card) {
                    Text("Any Card").tag(String?.none)
                    ForEach(cards, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
            Toggle("With Receipt", isOn: $filter.receiptsOnly)
            if filter.hasMenuFilters {
                Button("Clear Filters", role: .destructive) {
                    filter.categoryID = nil; filter.person = nil; filter.tag = nil; filter.card = nil; filter.receiptsOnly = false
                }
            }
        } label: {
            Image(systemName: filter.hasMenuFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("Filter")
        .onAppear {
            tags = BudgetStore.knownTags(in: household)
            cards = BudgetStore.knownCards(in: household)
            let names = ((household.expenses as? Set<Expense>) ?? []).compactMap(\.spenderName)
            people = Array(Set(names)).sorted()
        }
    }
}
