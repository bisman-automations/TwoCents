import SwiftUI
import CoreData

// MARK: - Income

/// Budget tab: this month's income and how much of it hasn't been given a job yet.
struct IncomeSection: View {
    let household: Household
    let month: Date
    let summary: MonthSummary

    var body: some View {
        Section {
            NavigationLink {
                IncomeListView(household: household, month: month)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label("Income", systemImage: "banknote")
                        Spacer()
                        Text(Money.format(summary.incomeCents ?? 0, showCents: false))
                            .font(.body.weight(.semibold)).monospacedDigit()
                    }
                    if let left = summary.leftToAssignCents {
                        Text(left >= 0
                             ? "\(Money.format(left, showCents: false)) left to assign"
                             : "Budgeted \(Money.format(-left, showCents: false)) more than you earned")
                            .font(.caption)
                            .foregroundStyle(left >= 0 ? Color.secondary : Color.orange)
                    } else {
                        Text("Log a paycheck to see how much is left to assign.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } footer: {
            if summary.leftToAssignCents != nil {
                Text("Left to assign is income minus your category limits and what your goals set aside this month.")
            }
        }
    }
}

struct IncomeListView: View {
    let household: Household
    let month: Date
    @FetchRequest private var incomes: FetchedResults<Income>
    @State private var adding = false
    @State private var editing: Income?

    init(household: Household, month: Date) {
        self.household = household
        self.month = month
        let interval = BudgetStore.monthInterval(for: month)
        _incomes = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)],
                                predicate: NSPredicate(format: "household == %@ AND date >= %@ AND date < %@",
                                                       household, interval.start as NSDate, interval.end as NSDate))
    }

    var body: some View {
        List {
            if incomes.isEmpty {
                ContentUnavailableView {
                    Label("No income yet", systemImage: "banknote")
                } description: {
                    Text("Log each paycheck so Two Cents can show what's left to assign.")
                } actions: {
                    Button("Add Income") { adding = true }.buttonStyle(.borderedProminent)
                }
            } else {
                Section {
                    ForEach(incomes) { income in
                        Button { editing = income } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(income.displayName).foregroundStyle(.primary)
                                    Text([income.spenderName, income.date?.formatted(date: .abbreviated, time: .omitted)]
                                        .compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(Money.format(income.amountCents)).monospacedDigit().foregroundStyle(.primary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { incomes[$0] }.forEach { BudgetStore.context.delete($0) }
                        try? BudgetStore.save()
                    }
                } footer: {
                    Text("Total: \(Money.format(incomes.reduce(0) { $0 + $1.amountCents }))")
                }
            }
        }
        .readableContentWidth()
        .navigationTitle("Income · \(month.formatted(.dateTime.month(.wide)))")
        .toolbar {
            Button { adding = true } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add income")
        }
        .sheet(isPresented: $adding) { IncomeEditorView(household: household, income: nil, month: month) }
        .sheet(item: $editing) { IncomeEditorView(household: household, income: $0, month: month) }
    }
}

struct IncomeEditorView: View {
    let household: Household
    let income: Income?
    let month: Date
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var source = ""
    @State private var date = Date.now
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField(Money.format(0), text: $amount)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .font(.title.weight(.bold))
                    .focused($focused)
                TextField("From (paycheck, side job…)", text: $source)
                DatePicker("Date", selection: $date, displayedComponents: .date)
            }
            .navigationTitle(income == nil ? "Add Income" : "Edit Income")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(Money.cents(from: amount) == nil)
                }
            }
            .onAppear {
                if let income {
                    amount = Money.plain(income.amountCents)
                    source = income.source ?? ""
                    date = income.date ?? .now
                } else {
                    // Default to the month being viewed (today if it's the current month).
                    date = Calendar.current.isDate(month, equalTo: .now, toGranularity: .month)
                        ? .now : BudgetStore.monthInterval(for: month).start
                    focused = true
                }
            }
        }
    }

    private func save() {
        guard let cents = Money.cents(from: amount) else { return }
        if let income {
            income.amountCents = cents
            income.source = source.trimmingCharacters(in: .whitespaces).nilIfEmpty
            income.date = date
            try? BudgetStore.save()
        } else {
            try? BudgetStore.addIncome(amountCents: cents, source: source, date: date, household: household)
        }
        dismiss()
    }
}

// MARK: - Goals

/// Budget tab: savings goals with their progress.
struct GoalsSection: View {
    let household: Household
    let goals: [Goal]
    @State private var adding = false

    var body: some View {
        Section {
            ForEach(goals) { goal in
                NavigationLink { GoalDetailView(goal: goal) } label: { GoalRow(goal: goal) }
            }
            Button { adding = true } label: { Label("Add a Goal", systemImage: "plus.circle") }
        } header: {
            Text("Goals")
        } footer: {
            if goals.isEmpty {
                Text("Save up for Christmas, a vacation or car repairs, a little each month.")
            }
        }
        .sheet(isPresented: $adding) { GoalEditorView(household: household, goal: nil) }
    }
}

struct GoalRow: View {
    @ObservedObject var goal: Goal

    var body: some View {
        HStack(spacing: 12) {
            Text(goal.displayEmoji).font(.title2)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(goal.displayName).font(.body.weight(.medium))
                    Spacer()
                    Text("\(Money.format(goal.savedCents, showCents: false)) of \(Money.format(goal.targetCents, showCents: false))")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                ProgressView(value: goal.progress).tint(goal.progress >= 1 ? .green : .accentColor)
                Text(goalCaption(goal)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

func goalCaption(_ goal: Goal) -> String {
    if goal.progress >= 1 { return "Reached 🎉" }
    var parts: [String] = []
    if goal.monthlyCents > 0 { parts.append("\(Money.format(goal.monthlyCents, showCents: false)) a month") }
    if let date = goal.targetDate { parts.append("by \(date.formatted(.dateTime.month(.abbreviated).year()))") }
    if let pace = GoalPlanner.monthlyNeeded(for: goal), pace > goal.monthlyCents {
        parts.append("needs \(Money.format(pace, showCents: false))/mo to finish on time")
    }
    return parts.isEmpty ? "No monthly amount set" : parts.joined(separator: " · ")
}

enum GoalPlanner {
    /// What you'd need to put in each month from now to hit the target by its date.
    static func monthlyNeeded(for goal: Goal, now: Date = .now) -> Int64? {
        guard let date = goal.targetDate, goal.targetCents > goal.savedCents else { return nil }
        let months = max(Calendar.current.dateComponents([.month], from: now, to: date).month ?? 0, 0) + 1
        return Int64((Double(goal.targetCents - goal.savedCents) / Double(months)).rounded(.up))
    }
}

struct GoalDetailView: View {
    @ObservedObject var goal: Goal
    @Environment(\.dismiss) private var dismiss
    @State private var moving: Bool? // true = add money, false = take out
    @State private var editing = false
    @State private var confirmingDelete = false

    private var canEdit: Bool { PersistenceController.shared.canEdit(goal) }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Text(goal.displayEmoji).font(.system(size: 48))
                    Text(Money.format(goal.savedCents, showCents: false))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                    Text("saved of \(Money.format(goal.targetCents, showCents: false))")
                        .foregroundStyle(.secondary)
                    ProgressView(value: goal.progress)
                    Text(goalCaption(goal)).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            if canEdit {
                Section {
                    Button { moving = true } label: { Label("Add Money", systemImage: "plus.circle.fill") }
                    Button { moving = false } label: { Label("Take Money Out", systemImage: "minus.circle") }
                        .disabled(goal.savedCents <= 0)
                }
            }
            Section("History") {
                if goal.contributionList.isEmpty {
                    Text("Nothing saved yet.").foregroundStyle(.secondary)
                }
                ForEach(goal.contributionList) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.note ?? (entry.amountCents >= 0 ? "Added" : "Taken out"))
                            Text([entry.spenderName, entry.date?.formatted(date: .abbreviated, time: .omitted)]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text((entry.amountCents >= 0 ? "+" : "−") + Money.format(abs(entry.amountCents)))
                            .monospacedDigit()
                            .foregroundStyle(entry.amountCents >= 0 ? Color.green : Color.primary)
                    }
                }
                .onDelete { offsets in
                    guard canEdit else { return }
                    offsets.map { goal.contributionList[$0] }.forEach { BudgetStore.context.delete($0) }
                    try? BudgetStore.save()
                }
            }
            if canEdit {
                Section {
                    Button(goal.isArchived ? "Restore Goal" : "Archive Goal") {
                        goal.isArchived.toggle()
                        try? BudgetStore.save()
                        dismiss()
                    }
                    Button("Delete Goal", role: .destructive) { confirmingDelete = true }
                }
            }
        }
        .readableContentWidth()
        .navigationTitle(goal.displayName)
        .toolbar {
            if canEdit, goal.household != nil {
                Button("Edit") { editing = true }
            }
        }
        .sheet(isPresented: $editing) {
            if let household = goal.household { GoalEditorView(household: household, goal: goal) }
        }
        .sheet(item: Binding(get: { moving.map { MoveDirection(adding: $0) } }, set: { moving = $0?.adding })) { direction in
            GoalMoneyView(goal: goal, adding: direction.adding)
        }
        .confirmationDialog("Delete “\(goal.displayName)”?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Goal", role: .destructive) {
                try? BudgetStore.delete(goal)
                dismiss()
            }
        } message: {
            Text("Its history is deleted too. Archive it instead to keep the history.")
        }
    }

    private struct MoveDirection: Identifiable {
        let adding: Bool
        var id: Bool { adding }
    }
}

struct GoalMoneyView: View {
    let goal: Goal
    let adding: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var note = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField(Money.format(0), text: $amount)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .font(.title.weight(.bold))
                    .focused($focused)
                TextField("Note (optional)", text: $note)
                if adding, goal.monthlyCents > 0 {
                    Button("Use this month's amount (\(Money.format(goal.monthlyCents, showCents: false)))") {
                        amount = Money.plain(goal.monthlyCents)
                    }
                }
            }
            .navigationTitle(adding ? "Add Money" : "Take Money Out")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let cents = Money.cents(from: amount) else { return }
                        try? BudgetStore.contribute(adding ? cents : -cents, to: goal, note: note)
                        dismiss()
                    }
                    .disabled(Money.cents(from: amount) == nil)
                }
            }
            .onAppear { focused = true }
        }
    }
}

struct GoalEditorView: View {
    let household: Household
    let goal: Goal?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = ""
    @State private var target = ""
    @State private var monthly = ""
    @State private var hasDate = false
    @State private var date = Calendar.current.date(byAdding: .month, value: 12, to: .now) ?? .now
    @State private var emergencyMonths = 0

    private var monthlyExpenses: Int64 { BudgetStore.monthlyExpenses(for: household) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Emoji", text: $emoji)
                        .onChange(of: emoji) { _, value in if value.count > 1 { emoji = String(value.suffix(1)) } }
                    TextField("Name (Christmas, Vacation…)", text: $name)
                }
                if household.isEnabled(.emergencyFund) {
                    Section {
                        Picker("Size", selection: $emergencyMonths) {
                            Text("Set an amount").tag(0)
                            ForEach([3, 4, 6, 9, 12], id: \.self) { Text("\($0) months of expenses").tag($0) }
                        }
                        .onChange(of: emergencyMonths) { _, months in
                            if months > 0 {
                                target = Money.plain(monthlyExpenses * Int64(months))
                                if name.isEmpty { name = "Emergency Fund"; emoji = "🛟" }
                            }
                        }
                    } header: {
                        Text("Emergency Fund")
                    } footer: {
                        if emergencyMonths > 0 {
                            Text("Your expenses are about \(Money.format(monthlyExpenses, showCents: false)) a month (limits, bills and set-asides). The goal follows them as your budget changes.")
                        }
                    }
                }
                Section {
                    TextField("Goal amount", text: $target)
                        .disabled(emergencyMonths > 0)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    TextField("Set aside each month", text: $monthly)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    Toggle("Target date", isOn: $hasDate)
                    if hasDate {
                        DatePicker("By", selection: $date, in: Date.now..., displayedComponents: .date)
                    }
                } footer: {
                    if hasDate, let cents = Money.cents(from: target) {
                        let months = max(Calendar.current.dateComponents([.month], from: .now, to: date).month ?? 0, 0) + 1
                        Text("About \(Money.format(Int64((Double(cents) / Double(months)).rounded(.up)), showCents: false)) a month gets you there.")
                    } else {
                        Text("The monthly amount counts as budgeted money in Left to Assign.")
                    }
                }
            }
            .navigationTitle(goal == nil ? "New Goal" : "Edit Goal")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || Money.cents(from: target) == nil)
                }
            }
            .onAppear {
                guard let goal else { return }
                name = goal.displayName
                emoji = goal.emoji ?? ""
                target = Money.plain(goal.targetCents)
                monthly = goal.monthlyCents > 0 ? Money.plain(goal.monthlyCents) : ""
                hasDate = goal.targetDate != nil
                date = goal.targetDate ?? date
                emergencyMonths = goal.kind == "emergency" ? Int(goal.monthsOfExpenses) : 0
            }
        }
    }

    private func save() {
        guard let targetCents = Money.cents(from: target) else { return }
        let monthlyCents = Money.cents(from: monthly) ?? 0
        if let goal {
            goal.name = name.trimmingCharacters(in: .whitespaces)
            if !emoji.isEmpty { goal.emoji = emoji }
            goal.targetCents = targetCents
            goal.monthlyCents = monthlyCents
            goal.targetDate = hasDate ? date : nil
            goal.kind = emergencyMonths > 0 ? "emergency" : nil
            goal.monthsOfExpenses = Int16(emergencyMonths)
            try? BudgetStore.save()
        } else if let created = try? BudgetStore.addGoal(name: name, emoji: emoji.isEmpty ? "🎯" : emoji, targetCents: targetCents,
                                                        monthlyCents: monthlyCents, targetDate: hasDate ? date : nil,
                                                        household: household), emergencyMonths > 0 {
            created.kind = "emergency"
            created.monthsOfExpenses = Int16(emergencyMonths)
            try? BudgetStore.save()
        }
        dismiss()
    }
}
