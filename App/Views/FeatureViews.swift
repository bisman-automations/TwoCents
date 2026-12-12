import SwiftUI
import CoreData
import UniformTypeIdentifiers

// Screens for the optional features (Settings → Features) and the reset tools.
// Shared by the iPhone, iPad and Mac apps.

extension View {
    /// The number pad on iPhone and iPad; nothing on the Mac.
    func decimalKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.decimalPad)
        #else
        self
        #endif
    }
}

// MARK: - Settings → Features

struct FeaturesSettingsView: View {
    @ObservedObject var household: Household
    private var canEdit: Bool { PersistenceController.shared.canEdit(household) }

    var body: some View {
        Form {
            Section {
                ForEach(BudgetFeature.allCases) { feature in
                    Toggle(isOn: Binding(
                        get: { household.isEnabled(feature) },
                        set: { household.setEnabled(feature, $0); try? BudgetStore.save() })) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title)
                                Text(feature.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: feature.systemImage)
                        }
                    }
                    .disabled(!canEdit)
                }
            } footer: {
                Text("Features are turned on for the whole budget, so your spouse sees them too. Turning one off hides it; nothing is deleted.")
            }
        }
        .navigationTitle("Features")
    }
}

/// Settings → Planning: links to the features that are on.
struct FeatureLinksSection: View {
    @ObservedObject var household: Household

    var body: some View {
        let on = household.features
        if !on.isEmpty {
            Section("Planning") {
                if on.contains(.plan) {
                    NavigationLink { PlanView(household: household, month: .now) } label: {
                        Label("Monthly Plan", systemImage: BudgetFeature.plan.systemImage)
                    }
                }
                if on.contains(.paySchedule) {
                    NavigationLink { PaySchedulesView(household: household) } label: {
                        Label("Paychecks", systemImage: BudgetFeature.paySchedule.systemImage)
                    }
                }
                if on.contains(.averages) {
                    NavigationLink { AveragesView(household: household) } label: {
                        Label("Averages", systemImage: BudgetFeature.averages.systemImage)
                    }
                }
                if on.contains(.givingRecipients) {
                    NavigationLink { GivingView(household: household) } label: {
                        Label("Giving", systemImage: BudgetFeature.givingRecipients.systemImage)
                    }
                }
                if on.contains(.reimbursements) {
                    NavigationLink { ReimbursementsView(household: household) } label: {
                        Label("Reimbursements", systemImage: BudgetFeature.reimbursements.systemImage)
                    }
                }
                if on.contains(.debts) {
                    NavigationLink { DebtsView(household: household) } label: {
                        Label("Debts", systemImage: BudgetFeature.debts.systemImage)
                    }
                }
            }
        }
    }
}

// MARK: - Settings → Reset

struct ResetView: View {
    @ObservedObject var household: Household
    @State private var confirming: Action?
    @State private var message: String?

    enum Action: String, Identifiable {
        case rollover, merchantRules, merchantNames, importNames, undoImport
        var id: String { rawValue }
        var title: String {
            switch self {
            case .rollover: "Start Rollover Over?"
            case .merchantRules: "Forget Learned Categories?"
            case .merchantNames: "Forget Merchant Names?"
            case .importNames: "Forget Card and Cardholder Names?"
            case .undoImport: "Undo the Last Import?"
            }
        }
        var detail: String {
            switch self {
            case .rollover: "Every category starts this month with no money carried over from earlier months. Past expenses stay as they are."
            case .merchantRules: "Two Cents forgets which category each store goes in. It learns again from the categories you pick. Merchant names stay."
            case .merchantNames: "Every merchant goes back to the name it came in with, and combined merchants are split again. Expenses and learned categories stay."
            case .importNames: "Imports on this device forget the card names and cardholder names you chose."
            case .undoImport: "Deletes the expenses and income the last import added. This can't be undone."
            }
        }
    }

    private var canEdit: Bool { PersistenceController.shared.canEdit(household) }

    var body: some View {
        Form {
            Section {
                Button("Start Rollover Over") { confirming = .rollover }
                    .disabled(!canEdit)
                if let date = household.rolloverStartDate {
                    LabeledContent("Rollover counts from", value: date.formatted(.dateTime.month(.wide).year()))
                }
            } header: {
                Text("Rollover")
            } footer: {
                Text("To start over for one category, open it in Categories & Limits.")
            }
            Section("Imports") {
                Button("Undo Last Import", role: .destructive) { confirming = .undoImport }
                    .disabled(ImportHistory.lastImportIDs.isEmpty || !canEdit)
                if let date = ImportHistory.lastImportDate {
                    LabeledContent("Last import",
                                   value: "\(ImportHistory.lastImportIDs.count) items · \(date.formatted(date: .abbreviated, time: .shortened))")
                }
                Button("Forget Card and Cardholder Names") { confirming = .importNames }
            }
            Section {
                Button("Forget Learned Categories") { confirming = .merchantRules }
                    .disabled(!canEdit)
                Button("Forget Merchant Names") { confirming = .merchantNames }
                    .disabled(!canEdit)
            } header: {
                Text("Merchants")
            } footer: {
                Text("Two Cents remembers the category you pick for each store, and the names you give merchants in Settings → Merchants.")
            }
            if let message {
                Section { Text(message).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Reset")
        .confirmationDialog(confirming?.title ?? "", isPresented: Binding(
            get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible) {
            if let action = confirming {
                Button(action == .undoImport ? "Delete" : "Reset", role: .destructive) { run(action) }
            }
        } message: {
            Text(confirming?.detail ?? "")
        }
    }

    private func run(_ action: Action) {
        do {
            switch action {
            case .rollover:
                try ResetTools.restartRollover(in: household)
                message = "Rollover now starts in \(Date.now.formatted(.dateTime.month(.wide)))."
            case .merchantRules:
                try ResetTools.clearMerchantRules(in: household)
                message = "Learned categories cleared."
            case .merchantNames:
                try MerchantNames.forgetAll(in: household)
                MerchantUI.didChange()
                message = "Merchant names cleared."
            case .importNames:
                ResetTools.forgetImportNames()
                message = "Card and cardholder names cleared on this device."
            case .undoImport:
                let n = try ResetTools.undoLastImport(in: household)
                message = "Removed \(n) imported item\(n == 1 ? "" : "s")."
            }
        } catch {
            message = PersistenceController.describe(error)
        }
    }
}

// MARK: - Monthly plan

struct PlanView: View {
    let household: Household
    @State var month: Date
    @FetchRequest private var expenses: FetchedResults<Expense>
    @FetchRequest private var incomes: FetchedResults<Income>
    @State private var addingIncome = false

    init(household: Household, month: Date) {
        self.household = household
        _month = State(initialValue: month)
        _expenses = FetchRequest(sortDescriptors: [], predicate: NSPredicate(format: "household == %@", household))
        _incomes = FetchRequest(sortDescriptors: [], predicate: NSPredicate(format: "household == %@", household))
    }

    var body: some View {
        let _ = (expenses.count, incomes.count)
        let plan = BudgetStore.plan(for: household, month: month)
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading) {
                            Text("Planned leftover").font(.subheadline).foregroundStyle(.secondary)
                            Text(Money.format(plan.plannedLeftoverCents, showCents: false))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundStyle(plan.plannedLeftoverCents < 0 ? .red : .primary)
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text("So far").font(.caption).foregroundStyle(.secondary)
                            Text(Money.format(plan.actualLeftoverCents, showCents: false))
                                .font(.headline).monospacedDigit()
                        }
                    }
                    if plan.hasThirdPaycheck {
                        Label("A third-paycheck month", systemImage: "sparkles")
                            .font(.caption.weight(.semibold)).foregroundStyle(.green)
                    }
                }
                .padding(.vertical, 4)
            } footer: {
                Text("Planned leftover is income minus bills, spending limits, goals and set-asides. So far is money in minus everything spent.")
            }

            Section {
                ForEach(plan.paychecks) { check in
                    PlanRow(title: check.name, subtitle: check.date.formatted(.dateTime.month(.abbreviated).day()),
                            planned: check.expectedCents, actual: check.receivedCents, actualLabel: "received")
                }
                if plan.otherIncomeCents > 0 || plan.paychecks.isEmpty {
                    PlanRow(title: plan.paychecks.isEmpty ? "Income" : "Other income", subtitle: nil,
                            planned: nil, actual: plan.otherIncomeCents, actualLabel: "logged")
                }
                Button { addingIncome = true } label: { Label("Log Income", systemImage: "plus.circle") }
            } header: {
                HStack {
                    Text("Income")
                    Spacer()
                    Text("\(Money.format(plan.receivedIncomeCents, showCents: false)) of \(Money.format(max(plan.expectedIncomeCents, plan.receivedIncomeCents), showCents: false))")
                }
            } footer: {
                if !household.isEnabled(.paySchedule) {
                    Text("Turn on Paycheck Schedule in Settings → Features to plan each paycheck.")
                }
            }

            if !plan.bills.isEmpty {
                Section {
                    ForEach(plan.bills) { line in
                        HStack {
                            Image(systemName: line.paidCents != nil ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(line.paidCents != nil ? .green : .secondary)
                                .accessibilityLabel(line.paidCents != nil ? "Paid" : "Not paid yet")
                            PlanRow(title: line.bill.displayName,
                                    subtitle: "Due \(line.dueDate.formatted(.dateTime.month(.abbreviated).day()))"
                                        + (line.bill.interval > 1 ? " · every \(line.bill.interval) months" : ""),
                                    planned: line.bill.amountCents, actual: line.paidCents, actualLabel: "paid")
                        }
                    }
                } header: {
                    HStack {
                        Text("Bills")
                        Spacer()
                        Text("\(Money.format(plan.billsPaidCents, showCents: false)) of \(Money.format(plan.billsCents, showCents: false)) paid")
                    }
                }
            }

            Section("Spending and Saving") {
                LabeledContent("Spending limits", value: Money.format(plan.spendingBudgetCents, showCents: false))
                if plan.goalSetAsideCents > 0 {
                    LabeledContent("Goals", value: Money.format(plan.goalSetAsideCents, showCents: false))
                }
                if plan.nonMonthlySetAsideCents > 0 {
                    LabeledContent("Set aside for yearly bills", value: Money.format(plan.nonMonthlySetAsideCents, showCents: false))
                }
                LabeledContent("Spent so far (bills included)", value: Money.format(plan.spentCents, showCents: false))
            }
        }
        .readableContentWidth()
        .navigationTitle("Plan · \(month.formatted(.dateTime.month(.wide)))")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { MonthStepper(month: $month) }
        }
        .sheet(isPresented: $addingIncome) { IncomeEditorView(household: household, income: nil, month: month) }
    }
}

/// Previous / next month buttons (MonthPicker isn't in the Mac app).
private struct MonthStepper: View {
    @Binding var month: Date

    var body: some View {
        HStack(spacing: 4) {
            Button { step(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous month")
            Button { step(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Next month")
        }
    }

    private func step(_ value: Int) {
        month = Calendar.current.date(byAdding: .month, value: value, to: month) ?? month
    }
}

private struct PlanRow: View {
    let title: String
    let subtitle: String?
    let planned: Int64?
    let actual: Int64?
    let actualLabel: String

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let planned { Text(Money.format(planned, showCents: false)).monospacedDigit() }
                if let actual {
                    let diff = planned.map { actual - $0 }
                    Text("\(Money.format(actual, showCents: false)) \(actualLabel)")
                        .font(.caption).monospacedDigit()
                        .foregroundStyle(diff.map { $0 == 0 ? Color.secondary : Color.orange } ?? .secondary)
                } else if planned != nil {
                    Text("Expected").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Paychecks

struct PaySchedulesView: View {
    let household: Household
    @FetchRequest private var schedules: FetchedResults<PaySchedule>
    @State private var editing: PaySchedule?
    @State private var adding = false

    init(household: Household) {
        self.household = household
        _schedules = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "personName", ascending: true)],
                                  predicate: NSPredicate(format: "household == %@", household))
    }

    var body: some View {
        List {
            ForEach(schedules) { schedule in
                Button { editing = schedule } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(schedule.displayName).foregroundStyle(.primary)
                            Spacer()
                            Text(Money.format(schedule.amountCents, showCents: false)).monospacedDigit().foregroundStyle(.primary)
                        }
                        Text(schedule.schedule.label + (schedule.isActive ? "" : " · paused"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                offsets.map { schedules[$0] }.forEach { BudgetStore.context.delete($0) }
                try? BudgetStore.save()
            }
            Section {
                Button { adding = true } label: { Label("Add Paycheck", systemImage: "plus.circle") }
            } footer: {
                Text("Add one for each of you. On weekly and every-2-weeks schedules, Two Cents counts from a payday you pick, so it knows which months have a third paycheck.")
            }
        }
        .readableContentWidth()
        .navigationTitle("Paychecks")
        .sheet(isPresented: $adding) { PayScheduleEditor(household: household, schedule: nil) }
        .sheet(item: $editing) { PayScheduleEditor(household: household, schedule: $0) }
    }
}

struct PayScheduleEditor: View {
    let household: Household
    let schedule: PaySchedule?
    @Environment(\.dismiss) private var dismiss
    @State private var person = AppConfig.spenderName
    @State private var label = ""
    @State private var frequency: PaySchedule.Frequency = .biweekly
    @State private var anchor = Date.now
    @State private var amount = ""
    @State private var active = true

    var body: some View {
        NavigationStack {
            Form {
                TextField("Whose paycheck (Donavan, Jen…)", text: $person)
                TextField("Name (optional)", text: $label)
                TextField("Take-home amount", text: $amount).decimalKeyboard()
                Picker("Paid", selection: $frequency) {
                    ForEach(PaySchedule.Frequency.allCases) { Text($0.label).tag($0) }
                }
                if frequency != .semimonthly {
                    DatePicker(frequency == .monthly ? "Payday (day of month)" : "A recent payday",
                               selection: $anchor, displayedComponents: .date)
                }
                if schedule != nil { Toggle("Active", isOn: $active) }
            }
            .navigationTitle(schedule == nil ? "New Paycheck" : "Edit Paycheck")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(Money.cents(from: amount) == nil)
                }
            }
            .onAppear {
                guard let schedule else { return }
                person = schedule.personName ?? ""
                label = schedule.label ?? ""
                frequency = schedule.schedule
                anchor = schedule.anchorDate ?? .now
                amount = Money.plain(schedule.amountCents)
                active = schedule.isActive
            }
        }
    }

    private func save() {
        guard let cents = Money.cents(from: amount) else { return }
        let target = schedule ?? {
            let s = BudgetStore.insert(PaySchedule.self, near: household, in: BudgetStore.context)
            s.id = UUID(); s.createdAt = .now; s.household = household
            return s
        }()
        target.personName = person.trimmingCharacters(in: .whitespaces).nilIfEmpty
        target.label = label.trimmingCharacters(in: .whitespaces).nilIfEmpty
        target.frequency = frequency.rawValue
        target.anchorDate = anchor
        target.amountCents = cents
        target.isActive = active
        try? BudgetStore.save()
        dismiss()
    }
}

// MARK: - Leftover to savings

/// Budget tab banner: last month's leftover, with a one-tap move into a goal.
struct LeftoverSweepBanner: View {
    let household: Household
    @State private var leftover: (month: Date, cents: Int64)?
    @State private var choosing = false

    var body: some View {
        Group {
            if let leftover {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("\(Money.format(leftover.cents, showCents: false)) left over in \(leftover.month.formatted(.dateTime.month(.wide)))",
                              systemImage: "arrow.down.to.line.circle.fill")
                            .font(.headline)
                        Text("Move it into a goal so it's set aside.").font(.subheadline).foregroundStyle(.secondary)
                        HStack {
                            Button("Move to a Goal") { choosing = true }.buttonStyle(.borderedProminent)
                            Button("Not Now") {
                                BudgetStore.dismissSweep(for: leftover.month)
                                self.leftover = nil
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .confirmationDialog("Move \(Money.format(leftover.cents, showCents: false)) to…", isPresented: $choosing) {
                    ForEach(household.activeGoals) { goal in
                        Button("\(goal.displayEmoji) \(goal.displayName)") {
                            try? BudgetStore.sweep(leftover.cents, from: leftover.month, into: goal)
                            self.leftover = nil
                        }
                    }
                } message: {
                    Text(household.activeGoals.isEmpty ? "Add a goal first, on the Budget tab." : "")
                }
            }
        }
        .onAppear { leftover = BudgetStore.unsweptLeftover(in: household) }
    }
}

// MARK: - Averages

struct AveragesView: View {
    let household: Household
    @State private var rows: [BudgetStore.CategoryAverage] = []

    var body: some View {
        List {
            Section {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(row.category.displayEmoji) \(row.category.displayName)")
                            Spacer()
                            Text("limit \(Money.format(row.limitCents, showCents: false))")
                                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                        HStack(spacing: 14) {
                            Text("3 mo avg \(Money.format(row.average3, showCents: false))")
                            Text("6 mo avg \(Money.format(row.average6, showCents: false))")
                        }
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        if let suggested = row.suggestedLimit, PersistenceController.shared.canEdit(row.category) {
                            Button("Set limit to \(Money.format(suggested, showCents: false))") {
                                row.category.monthlyLimitCents = suggested
                                try? BudgetStore.save()
                                rows = BudgetStore.averages(for: household)
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } footer: {
                Text("Averages use full months, not this one. A suggestion appears when a limit is more than 10% off your 3-month average.")
            }
        }
        .readableContentWidth()
        .navigationTitle("Averages")
        .onAppear { rows = BudgetStore.averages(for: household) }
    }
}

// MARK: - Giving

struct GivingView: View {
    let household: Household
    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var statementURL: URL?
    @State private var renaming: MerchantRenameRequest?
    @State private var refresh = 0

    var body: some View {
        let _ = refresh
        let recipients = BudgetStore.givingByRecipient(in: household, year: year)
        let total = recipients.reduce(0) { $0 + $1.totalCents }
        List {
            Section {
                LabeledContent("Given in \(String(year))", value: Money.format(total))
                    .font(.headline)
            }
            Section {
                if recipients.isEmpty {
                    Text("No giving recorded in \(String(year)). Mark a category as Giving in Categories & Limits.")
                        .foregroundStyle(.secondary)
                }
                ForEach(recipients) { r in
                    DisclosureGroup {
                        ForEach(r.gifts) { gift in
                            LabeledContent(gift.date?.formatted(date: .abbreviated, time: .omitted) ?? "",
                                           value: Money.format(gift.amountCents))
                                .font(.caption)
                        }
                    } label: {
                        LabeledContent(r.name, value: Money.format(r.totalCents))
                            .contextMenu {
                                MerchantMenu(household: household, name: r.name, rawNames: r.rawNames,
                                             neighbors: recipients.map { MerchantRenameRequest(name: $0.name, rawNames: $0.rawNames) },
                                             renaming: $renaming)
                            }
                    }
                }
            } header: {
                Text("By Recipient")
            } footer: {
                if recipients.count > 1 {
                    #if os(macOS)
                    Text("Same charity listed twice? Control-click one to combine them, or rename it. Manage all names in Settings → Merchants.")
                    #else
                    Text("Same charity listed twice? Touch and hold one to combine them, or rename it. Manage all names in Settings → Merchants.")
                    #endif
                }
            }
            if let statementURL {
                Section {
                    ShareLink(item: statementURL) { Label("Year-End Giving Statement (CSV)", systemImage: "doc.text") }
                } footer: {
                    Text("Every gift with its date, recipient and amount, for your tax records.")
                }
            }
        }
        .readableContentWidth()
        .navigationTitle("Giving")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Stepper("Year", value: $year, in: 2000...Calendar.current.component(.year, from: .now))
                    .labelsHidden()
            }
        }
        .task(id: "\(year)-\(refresh)") {
            statementURL = writeStatement(recipients: BudgetStore.givingByRecipient(in: household, year: year))
        }
        .merchantRenameAlert($renaming, household: household)
        .onReceive(NotificationCenter.default.publisher(for: .budgetDataChanged)) { _ in refresh += 1 }
    }

    private func writeStatement(recipients: [BudgetStore.GivingRecipient]) -> URL? {
        guard !recipients.isEmpty else { return nil }
        var lines = ["Date,Recipient,Amount,Note"]
        for gift in recipients.flatMap(\.gifts).sorted(by: { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }) {
            let recipient = (gift.merchantName ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            let note = (gift.note ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            lines.append("\(gift.date?.formatted(.iso8601.year().month().day()) ?? ""),\"\(recipient)\",\(Money.plain(gift.amountCents)),\"\(note)\"")
        }
        lines.append(",Total,\(Money.plain(recipients.reduce(0) { $0 + $1.totalCents })),")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Giving \(year).csv")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

// MARK: - Reimbursements

struct ReimbursementsView: View {
    let household: Household
    @FetchRequest private var all: FetchedResults<Expense>
    @State private var matching: Expense?

    init(household: Household) {
        self.household = household
        _all = FetchRequest(sortDescriptors: [], predicate: NSPredicate(format: "household == %@", household))
    }

    var body: some View {
        let _ = all.count
        let pending = BudgetStore.pendingReimbursements(in: household)
        List {
            Section {
                LabeledContent("Waiting to be paid back",
                               value: Money.format(pending.reduce(0) { $0 + $1.amountCents }))
                    .font(.headline)
            } footer: {
                Text("Mark an expense as reimbursable in the expense. When the money comes back (an insurance or FSA payment, say), match it here.")
            }
            Section("Waiting") {
                if pending.isEmpty { Text("Nothing waiting.").foregroundStyle(.secondary) }
                ForEach(pending) { expense in
                    Button { matching = expense } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(expense.title).foregroundStyle(.primary)
                                Text(expense.date?.formatted(date: .abbreviated, time: .omitted) ?? "")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(Money.format(expense.amountCents)).monospacedDigit().foregroundStyle(.primary)
                        }
                    }
                }
            }
        }
        .readableContentWidth()
        .navigationTitle("Reimbursements")
        .sheet(item: $matching) { expense in
            MatchReimbursementView(household: household, expense: expense)
        }
    }
}

private struct MatchReimbursementView: View {
    let household: Household
    let expense: Expense
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(BudgetStore.unmatchedRefunds(in: household)) { refund in
                        Button {
                            try? BudgetStore.match(refund: refund, to: expense)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(refund.title).foregroundStyle(.primary)
                                    Text(refund.date?.formatted(date: .abbreviated, time: .omitted) ?? "")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(Money.format(-refund.amountCents)).monospacedDigit().foregroundStyle(.green)
                            }
                        }
                    }
                } header: {
                    Text("Money that came back")
                } footer: {
                    Text("Refunds from the last 6 months. Imported insurance and FSA payments come in as refunds.")
                }
                Section {
                    Button("Paid Back, Don't Track It") {
                        expense.isReimbursable = false
                        try? BudgetStore.save()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Match \(Money.format(expense.amountCents))")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

// MARK: - Debts

struct DebtsView: View {
    let household: Household
    @FetchRequest private var debts: FetchedResults<Debt>
    @State private var editing: Debt?
    @State private var adding = false

    init(household: Household) {
        self.household = household
        _debts = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "balanceCents", ascending: false)],
                              predicate: NSPredicate(format: "household == %@ AND isActive == YES", household))
    }

    var body: some View {
        List {
            if !debts.isEmpty {
                Section {
                    LabeledContent("Total owed", value: Money.format(debts.reduce(0) { $0 + $1.balanceCents }, showCents: false))
                        .font(.headline)
                }
            }
            ForEach(debts) { debt in
                Button { editing = debt } label: { DebtRow(debt: debt) }
            }
            .onDelete { offsets in
                offsets.map { debts[$0] }.forEach { $0.isActive = false }
                try? BudgetStore.save()
            }
            Section {
                Button { adding = true } label: { Label("Add a Loan or Balance", systemImage: "plus.circle") }
            } footer: {
                Text("Update the balance now and then from your statement. Payoff dates assume the same payment every month.")
            }
        }
        .readableContentWidth()
        .navigationTitle("Debts")
        .sheet(isPresented: $adding) { DebtEditor(household: household, debt: nil) }
        .sheet(item: $editing) { DebtEditor(household: household, debt: $0) }
    }
}

private struct DebtRow: View {
    @ObservedObject var debt: Debt

    var body: some View {
        let base = DebtPayoff.project(balanceCents: debt.balanceCents, aprPercent: debt.aprPercent, paymentCents: debt.paymentCents)
        let extra = debt.extraCents > 0
            ? DebtPayoff.project(balanceCents: debt.balanceCents, aprPercent: debt.aprPercent,
                                 paymentCents: debt.paymentCents + debt.extraCents)
            : nil
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(debt.displayName).foregroundStyle(.primary)
                Spacer()
                Text(Money.format(debt.balanceCents, showCents: false)).monospacedDigit().foregroundStyle(.primary)
            }
            Group {
                if let base {
                    Text("Paid off \(base.payoffDate.formatted(.dateTime.month(.abbreviated).year())) · \(Money.format(base.interestCents, showCents: false)) interest")
                } else {
                    Text("The payment doesn't cover the interest").foregroundStyle(.orange)
                }
                if let extra, let base {
                    Text("With \(Money.format(debt.extraCents, showCents: false)) extra: \(extra.payoffDate.formatted(.dateTime.month(.abbreviated).year())), \(base.months - extra.months) months sooner, saves \(Money.format(base.interestCents - extra.interestCents, showCents: false))")
                        .foregroundStyle(.green)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct DebtEditor: View {
    let household: Household
    let debt: Debt?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var balance = ""
    @State private var apr = ""
    @State private var payment = ""
    @State private var extra = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (Student Loan, Car…)", text: $name)
                TextField("Balance", text: $balance).decimalKeyboard()
                TextField("Interest rate (APR %)", text: $apr).decimalKeyboard()
                TextField("Monthly payment", text: $payment).decimalKeyboard()
                Section {
                    TextField("Extra each month (optional)", text: $extra).decimalKeyboard()
                } footer: {
                    Text("See how much sooner an extra payment pays it off.")
                }
            }
            .navigationTitle(debt == nil ? "New Debt" : "Edit Debt")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || Money.cents(from: balance) == nil)
                }
            }
            .onAppear {
                guard let debt else { return }
                name = debt.displayName
                balance = Money.plain(debt.balanceCents)
                apr = debt.aprPercent > 0 ? debt.aprPercent.formatted() : ""
                payment = debt.paymentCents > 0 ? Money.plain(debt.paymentCents) : ""
                extra = debt.extraCents > 0 ? Money.plain(debt.extraCents) : ""
            }
        }
    }

    private func save() {
        let target = debt ?? {
            let d = BudgetStore.insert(Debt.self, near: household, in: BudgetStore.context)
            d.id = UUID(); d.createdAt = .now; d.isActive = true; d.household = household
            return d
        }()
        target.name = name.trimmingCharacters(in: .whitespaces)
        target.balanceCents = Money.cents(from: balance) ?? 0
        target.aprPercent = Double(apr.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "%", with: "")) ?? 0
        target.paymentCents = Money.cents(from: payment) ?? 0
        target.extraCents = Money.cents(from: extra) ?? 0
        target.balanceAsOf = .now
        try? BudgetStore.save()
        dismiss()
    }
}

// MARK: - Set up from a spreadsheet

/// Creates categories, bills and paychecks from a budget exported as CSV (from Numbers,
/// Excel or Google Sheets): one row per line item with a name and an amount.
struct SpreadsheetSetupView: View {
    let household: Household
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var rows: [SetupRow] = []
    @State private var errorMessage: String?
    @State private var created: Int?

    struct SetupRow: Identifiable {
        enum Kind: String, CaseIterable { case category = "Category", bill = "Bill", paycheck = "Paycheck", skip = "Skip" }
        let id = UUID()
        var name: String
        var cents: Int64
        var kind: Kind
    }

    var body: some View {
        List {
            if rows.isEmpty {
                Section {
                    Button { picking = true } label: { Label("Choose a CSV File", systemImage: "doc.badge.plus") }
                } footer: {
                    Text("In Numbers, choose File → Export To → CSV. Each line with a name and an amount becomes a category, a bill or a paycheck. You review them before anything is created.")
                }
            } else {
                Section {
                    ForEach($rows) { $row in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                TextField("Name", text: $row.name)
                                Text(Money.format(row.cents, showCents: false)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            Picker("Make it a", selection: $row.kind) {
                                ForEach(SetupRow.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                } footer: {
                    Text("Bills are due on the 1st; change the day in Recurring Bills. Paychecks are set to every 2 weeks; change them in Paychecks.")
                }
                Section {
                    Button("Create \(rows.filter { $0.kind != .skip }.count) Items", action: create)
                        .disabled(!rows.contains { $0.kind != .skip })
                }
            }
            if let created {
                Section { Label("Created \(created) items.", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }
        }
        .navigationTitle("Set Up from a Spreadsheet")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            rows = Self.parse(text)
            if rows.isEmpty { errorMessage = "Couldn't find any lines with a name and an amount." }
        }
        .alert("Nothing to set up", isPresented: .constant(errorMessage != nil)) {
            Button("OK") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    /// One row per line with a text cell and an amount; totals and headings are skipped.
    static func parse(_ text: String) -> [SetupRow] {
        CSV.parse(text).compactMap { cells in
            let trimmed = cells.map { $0.trimmingCharacters(in: .whitespaces) }
            guard let name = trimmed.first(where: { !$0.isEmpty && Money.cents(from: $0) == nil }),
                  let amount = trimmed.lazy.compactMap({ Money.cents(from: $0.replacingOccurrences(of: "$", with: "")) }).first,
                  amount > 0 else { return nil }
            let lower = name.lowercased()
            if ["total", "remaining", "difference", "goal", "cash flow"].contains(where: { lower.contains($0) }) { return nil }
            let kind: SetupRow.Kind
            if ["paycheck", "payroll", "salary", "income"].contains(where: { lower.contains($0) }) { kind = .paycheck }
            else if ["mortgage", "rent", "electric", "gas", "water", "internet", "phone", "insurance", "loan",
                     "tidings", "tithe", "daycare", "day care", "subscription", "utility", "sewage", "garbage"]
                        .contains(where: { lower.contains($0) }) { kind = .bill }
            else { kind = .category }
            return SetupRow(name: name, cents: amount, kind: kind)
        }
    }

    private func create() {
        var count = 0
        for row in rows where row.kind != .skip {
            switch row.kind {
            case .category:
                _ = try? BudgetStore.addCategory(name: row.name, emoji: "💵", limitCents: row.cents, to: household)
            case .bill:
                _ = try? RecurringBills.add(name: row.name, merchant: row.name, amountCents: row.cents, dayOfMonth: 1,
                                            category: nil, spender: nil, to: household)
            case .paycheck:
                let s = BudgetStore.insert(PaySchedule.self, near: household, in: BudgetStore.context)
                s.id = UUID(); s.createdAt = .now; s.household = household
                s.label = row.name; s.frequency = PaySchedule.Frequency.biweekly.rawValue
                s.anchorDate = .now; s.amountCents = row.cents; s.isActive = true
                household.setEnabled(.paySchedule, true)
                household.setEnabled(.plan, true)
            case .skip: continue
            }
            count += 1
        }
        try? BudgetStore.save()
        created = count
        rows = []
    }
}
