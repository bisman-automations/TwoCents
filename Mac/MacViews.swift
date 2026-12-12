import SwiftUI
import CoreData
import Charts
import UniformTypeIdentifiers
import AppKit

// MARK: - Root

struct MacRootView: View {
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "createdAt", ascending: true)])
    private var households: FetchedResults<Household>
    @AppStorage(AppConfig.spenderNameKey, store: AppConfig.sharedDefaults) private var spenderName = ""
    @AppStorage(AppConfig.selectedHouseholdKey, store: AppConfig.sharedDefaults) private var selectedHousehold = ""
    @ObservedObject private var importer = ImportCoordinator.shared
    @ObservedObject private var joining = ShareAcceptance.shared
    @ObservedObject private var router = MacRouter.shared

    var body: some View {
        let household = BudgetStore.preferredHousehold(from: Array(households))
        Group {
            if spenderName.isEmpty {
                MacNameSetup()
            } else if let household {
                MacMainView(household: household)
            } else {
                MacWelcome()
            }
        }
        .fileImporter(isPresented: $router.showFileImporter,
                      allowedContentTypes: [.commaSeparatedText, .pdf, .plainText, .text]) { result in
            if case .success(let url) = result { importer.open(url) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.isFileURL }) else { return false }
            importer.open(url)
            return true
        }
        .sheet(item: $importer.pending) { pending in
            if let household {
                ImportPreviewView(pending: pending, household: household)
                    .frame(minWidth: 560, minHeight: 600)
            }
        }
        .alert("Couldn't read that file", isPresented: Binding(
            get: { importer.errorMessage != nil }, set: { if !$0 { importer.errorMessage = nil } }
        )) {
            Button("OK") { importer.errorMessage = nil }
        } message: { Text(importer.errorMessage ?? "") }
        .overlay(alignment: .top) {
            if case .joining(let title) = joining.phase {
                Label("Joining “\(title)”…", systemImage: "icloud.and.arrow.down")
                    .padding(10).background(.regularMaterial, in: Capsule()).padding(.top, 8)
            }
        }
    }
}

private struct MacNameSetup: View {
    @State private var name = ""

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.2.circle.fill").font(.system(size: 56)).foregroundStyle(.tint)
            Text("What's your name?").font(.title.bold())
            Text("It shows next to the expenses you log. Use the same name as on your iPhone.")
                .foregroundStyle(.secondary)
            TextField("Your first name", text: $name)
                .textFieldStyle(.roundedBorder).frame(width: 260)
                .onSubmit(save)
            Button("Continue", action: save).buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(40)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { AppConfig.spenderName = trimmed }
    }
}

private struct MacWelcome: View {
    var body: some View {
        ContentUnavailableView {
            Label("Waiting for your budget", systemImage: "icloud.and.arrow.down")
        } description: {
            Text("Set up Two Cents on your iPhone first. Your budget appears here through iCloud a moment later. If your spouse invited you, open their invite link on this Mac.")
        } actions: {
            SettingsLink { Text("Check iCloud Sync…") }
            Button("Create a Budget Here") { _ = try? BudgetStore.createHousehold(name: "Our Budget") }
        }
    }
}

// MARK: - Main window

private enum MacSection: String, CaseIterable, Identifiable {
    case budget = "Budget", activity = "Activity", people = "People", income = "Income", goals = "Goals",
         reports = "Reports", bills = "Recurring Bills", categories = "Categories",
         plan = "Monthly Plan", paychecks = "Paychecks", averages = "Averages", giving = "Giving",
         reimbursements = "Reimbursements", debts = "Debts"
    var id: String { rawValue }
    /// Optional sections show only when their feature is on (Settings → Features).
    var feature: BudgetFeature? {
        switch self {
        case .plan: .plan
        case .paychecks: .paySchedule
        case .averages: .averages
        case .giving: .givingRecipients
        case .reimbursements: .reimbursements
        case .debts: .debts
        default: nil
        }
    }
    var icon: String {
        switch self {
        case .budget: "chart.pie.fill"
        case .activity: "list.bullet.rectangle"
        case .people: "person.2.fill"
        case .income: "banknote"
        case .goals: "target"
        case .reports: "chart.bar.xaxis"
        case .bills: "repeat"
        case .categories: "square.grid.2x2"
        default: feature?.systemImage ?? "circle"
        }
    }
}

private struct MacMainView: View {
    @ObservedObject var household: Household
    @ObservedObject private var router = MacRouter.shared
    @State private var section: MacSection? = .budget
    @State private var month = Date.now

    var body: some View {
        NavigationSplitView {
            List(MacSection.allCases.filter { $0.feature.map(household.isEnabled) ?? true }, selection: $section) { item in
                Label(item.rawValue, systemImage: item.icon).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(household.displayName).font(.headline)
                    Text("Drop a bank or Apple Card CSV, or a PDF statement, anywhere to import it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding()
            }
        } detail: {
            switch section ?? .budget {
            case .budget: MacBudgetView(household: household, month: $month)
            case .activity: MacActivityView(household: household)
            case .people: MacPeopleView(household: household, month: $month)
            case .income: NavigationStack { IncomeListView(household: household, month: month) }
            case .goals: NavigationStack { MacGoalsView(household: household) }
            case .reports: NavigationStack { ReportsView(household: household) }
            case .bills: MacBillsView(household: household)
            case .categories: MacCategoriesView(household: household)
            case .plan: NavigationStack { PlanView(household: household, month: month) }
            case .paychecks: NavigationStack { PaySchedulesView(household: household) }
            case .averages: NavigationStack { AveragesView(household: household) }
            case .giving: NavigationStack { GivingView(household: household) }
            case .reimbursements: NavigationStack { ReimbursementsView(household: household) }
            case .debts: NavigationStack { DebtsView(household: household) }
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { router.showFileImporter = true } label: { Label("Import", systemImage: "square.and.arrow.down") }
                Button { router.showAddExpense = true } label: { Label("New Expense", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $router.showAddExpense) { MacExpenseEditor(household: household, expense: nil) }
    }
}

private struct MacGoalsView: View {
    let household: Household
    @FetchRequest private var goals: FetchedResults<Goal>
    @FetchRequest private var contributions: FetchedResults<GoalContribution>

    init(household: Household) {
        self.household = household
        _goals = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "createdAt", ascending: true)],
                              predicate: NSPredicate(format: "household == %@ AND isArchived == NO", household))
        _contributions = FetchRequest(sortDescriptors: [], predicate: NSPredicate(format: "household == %@", household))
    }

    var body: some View {
        let _ = contributions.count
        List { GoalsSection(household: household, goals: Array(goals)) }
            .navigationTitle("Goals")
    }
}

private struct MonthStepper: View {
    @Binding var month: Date
    @State private var showingJump = false

    var body: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
            Button { showingJump = true } label: {
                Text(month.formatted(.dateTime.month(.wide).year())).font(.headline).frame(minWidth: 140)
            }
            .help("Choose a month")
            .popover(isPresented: $showingJump, arrowEdge: .bottom) {
                MonthJumpGrid(month: $month) { showingJump = false }
            }
            Button { shift(1) } label: { Image(systemName: "chevron.right") }
                .disabled(Calendar.current.isDate(month, equalTo: .now, toGranularity: .month))
        }
        .buttonStyle(.borderless)
    }

    private func shift(_ months: Int) {
        month = Calendar.current.date(byAdding: .month, value: months, to: month) ?? month
    }
}

// MARK: - Budget

private struct MacBudgetView: View {
    let household: Household
    @Binding var month: Date
    @FetchRequest private var expenses: FetchedResults<Expense>
    @FetchRequest private var categories: FetchedResults<BudgetCategory>

    init(household: Household, month: Binding<Date>) {
        self.household = household
        _month = month
        let interval = BudgetStore.monthInterval(for: month.wrappedValue)
        _expenses = FetchRequest(sortDescriptors: [],
                                 predicate: NSPredicate(format: "household == %@ AND date >= %@ AND date < %@",
                                                        household, interval.start as NSDate, interval.end as NSDate))
        _categories = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "sortOrder", ascending: true)],
                                   predicate: NSPredicate(format: "household == %@ AND isArchived == NO AND name != %@",
                                                          household, Household.overallBudgetMarker))
    }

    var body: some View {
        let summary = BudgetStore.summary(month: month, household: household,
                                          categories: Array(categories), expenses: Array(expenses))
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    MonthStepper(month: $month)
                    Spacer()
                }
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(summary.totalRemainingCents >= 0 ? "Left in \(month.formatted(.dateTime.month(.wide)))" : "Over budget")
                            .foregroundStyle(.secondary)
                        Text(Money.format(abs(summary.totalRemainingCents), showCents: false))
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .foregroundStyle(summary.totalRemainingCents < 0 ? .red : .primary)
                        ProgressView(value: summary.progress).tint(summary.totalRemainingCents < 0 ? .red : .accentColor)
                        Text("\(Money.format(summary.totalSpentCents)) spent of \(Money.format(summary.totalLimitCents))")
                            .font(.callout).foregroundStyle(.secondary)
                        if let unassigned = summary.unassignedCents, unassigned > 0 {
                            Text("\(Money.format(unassigned, showCents: false)) not assigned to a category")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 360, alignment: .leading)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))

                    if Calendar.current.isDate(month, equalTo: .now, toGranularity: .month) {
                        let upcoming = RecurringBills.upcoming(in: household)
                        if !upcoming.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Coming Up").font(.headline)
                                ForEach(upcoming) { bill in
                                    HStack {
                                        Text(bill.displayName)
                                        Spacer()
                                        Text(RecurringBills.dueDate(for: bill).formatted(.dateTime.month(.abbreviated).day()))
                                            .foregroundStyle(.secondary)
                                        Text(Money.format(bill.amountCents)).monospacedDigit()
                                    }
                                    .font(.callout)
                                }
                            }
                            .padding(20)
                            .frame(maxWidth: 360, alignment: .leading)
                            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }

                Text("Categories").font(.title3.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 16) {
                    ForEach(summary.categories) { row in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("\(row.emoji) \(row.name)").font(.headline)
                                Spacer()
                                Text(row.isOver ? "\(Money.format(-row.remainingCents, showCents: false)) over"
                                                : "\(Money.format(row.remainingCents, showCents: false)) left")
                                    .foregroundStyle(row.isOver ? .red : .primary)
                            }
                            ProgressView(value: row.progress)
                                .tint(row.isOver ? .red : (row.progress > 0.85 ? .orange : .accentColor))
                            Text(row.carryCents == 0
                                 ? "\(Money.format(row.spentCents, showCents: false)) of \(Money.format(row.limitCents, showCents: false))"
                                 : "\(Money.format(row.spentCents, showCents: false)) of \(Money.format(row.availableCents, showCents: false)) · includes \(Money.format(row.carryCents, showCents: false)) rolled over")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(16)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle(household.displayName)
    }
}

// MARK: - Activity

private struct MacActivityView: View {
    let household: Household
    @FetchRequest private var expenses: FetchedResults<Expense>
    @State private var selection = Set<Expense.ID>()
    @State private var editing: Expense?
    @State private var filter = ActivityFilter()

    init(household: Household) {
        self.household = household
        _expenses = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)],
                                 predicate: NSPredicate(format: "household == %@", household))
    }

    private var filtered: [Expense] { expenses.filter(filter.matches) }

    var body: some View {
        Table(filtered, selection: $selection) {
            TableColumn("Date") { Text(($0.date ?? .now).formatted(date: .abbreviated, time: .omitted)) }
                .width(min: 90, ideal: 110)
            TableColumn("Merchant") { Text($0.title) }
            TableColumn("Category") { e in Text(e.category.map { "\($0.displayEmoji) \($0.displayName)" } ?? "—") }
            TableColumn("Who") { Text($0.spenderName ?? "") }.width(min: 70, ideal: 90)
            TableColumn("Card") { Text($0.paymentCard ?? "") }.width(min: 70, ideal: 110)
            TableColumn("Tags") { e in
                HStack(spacing: 4) {
                    if e.receiptImage != nil { Image(systemName: "doc.text.image").help("Has receipt") }
                    if e.splitGroupID != nil { Image(systemName: "square.split.2x1").help("Split purchase") }
                    Text(e.tagList.map { "#\($0)" }.joined(separator: " ")).foregroundStyle(.tint)
                }
            }
            .width(min: 70, ideal: 120)
            TableColumn("Source") { Label($0.expenseSource.label, systemImage: $0.expenseSource.systemImage) }
                .width(min: 80, ideal: 100)
            TableColumn("Amount") { e in
                Text(Money.format(e.amountCents)).monospacedDigit()
                    .strikethrough(e.excludeFromBudget)
                    .foregroundStyle(e.excludeFromBudget ? .secondary : .primary)
                    .help(e.excludeFromBudget ? "Left out of the budget" : "")
            }
                .width(min: 80, ideal: 100)
        }
        .contextMenu(forSelectionType: Expense.ID.self) { ids in
            let chosen = filtered.filter { ids.contains($0.id) }
            if chosen.count == 1, let expense = chosen.first {
                Button("Edit…") { editing = expense }
            }
            let allLeftOut = chosen.allSatisfy(\.excludeFromBudget)
            Button(allLeftOut ? "Include in Budget" : "Leave Out of Budget") {
                chosen.forEach { $0.excludeFromBudget = !allLeftOut }
                try? BudgetStore.save()
            }
            Button("Delete", role: .destructive) {
                chosen.forEach { BudgetStore.context.delete($0) }
                try? BudgetStore.save()
            }
        } primaryAction: { ids in
            editing = filtered.first { ids.contains($0.id) }
        }
        .searchable(text: $filter.text, prompt: "Merchant, note, #tag, person")
        .toolbar {
            Toggle(isOn: $filter.receiptsOnly) { Label("With Receipt", systemImage: "doc.text.image") }
                .help("Show only expenses with a receipt")
        }
        .safeAreaInset(edge: .bottom) {
            if filter.isActive {
                HStack {
                    Text("\(filtered.count) match\(filtered.count == 1 ? "" : "es")")
                    Spacer()
                    Text(Money.format(filtered.reduce(0) { $0 + $1.amountCents })).monospacedDigit()
                }
                .font(.callout.weight(.medium))
                .padding(10)
                .background(.bar)
            }
        }
        .navigationTitle("Activity")
        .sheet(item: $editing) { MacExpenseEditor(household: household, expense: $0) }
    }
}

// MARK: - People

private struct MacPeopleView: View {
    let household: Household
    @Binding var month: Date

    var body: some View {
        let expenses = BudgetStore.expenses(in: household, month: month).filter { !$0.excludeFromBudget }
        let bySpender = Dictionary(grouping: expenses) { $0.spenderName ?? "Someone" }
            .mapValues { $0.reduce(0) { $0 + $1.amountCents } }
            .sorted { $0.value > $1.value }
        let total = max(bySpender.reduce(0) { $0 + $1.value }, 1)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                MonthStepper(month: $month)
                Chart(expenses, id: \.objectID) { expense in
                    BarMark(x: .value("Amount", Double(expense.amountCents) / 100),
                            y: .value("Who", expense.spenderName ?? "Someone"))
                        .foregroundStyle(by: .value("Category", expense.category?.displayName ?? "Other"))
                }
                .frame(height: max(CGFloat(bySpender.count) * 60, 120))
                ForEach(bySpender, id: \.key) { name, cents in
                    HStack {
                        Text(name).font(.headline)
                        Spacer()
                        Text(Money.format(cents)).monospacedDigit()
                        Text("\(Int(Double(cents) / Double(total) * 100))%").foregroundStyle(.secondary).frame(width: 44)
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("Who Spent")
    }
}

// MARK: - Bills

private struct MacBillsView: View {
    let household: Household
    @FetchRequest private var bills: FetchedResults<RecurringBill>
    @State private var editing: RecurringBill?
    @State private var adding = false

    init(household: Household) {
        self.household = household
        _bills = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "dayOfMonth", ascending: true)],
                              predicate: NSPredicate(format: "household == %@", household))
    }

    var body: some View {
        List(bills) { bill in
            Button { editing = bill } label: {
                HStack {
                    Text(bill.category?.displayEmoji ?? "🧾")
                    VStack(alignment: .leading) {
                        Text(bill.displayName)
                        Text("Day \(bill.dayOfMonth)\(bill.isActive ? "" : " · Paused")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(Money.format(bill.amountCents)).monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .overlay {
            if bills.isEmpty {
                ContentUnavailableView("No recurring bills", systemImage: "repeat",
                                       description: Text("Add bills that are the same every month."))
            }
        }
        .navigationTitle("Recurring Bills")
        .toolbar { Button { adding = true } label: { Label("Add Bill", systemImage: "plus") } }
        .sheet(item: $editing) { MacBillEditor(household: household, bill: $0) }
        .sheet(isPresented: $adding) { MacBillEditor(household: household, bill: nil) }
    }
}

private struct MacBillEditor: View {
    let household: Household
    let bill: RecurringBill?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var amount = ""
    @State private var day = 1
    @State private var categoryID: UUID?
    @State private var isActive = true

    var body: some View {
        Form {
            TextField("Name", text: $name)
            TextField("Amount", text: $amount)
            Picker("Due on day", selection: $day) { ForEach(1...31, id: \.self) { Text("\($0)").tag($0) } }
            Picker("Category", selection: $categoryID) {
                Text("None").tag(UUID?.none)
                ForEach(household.activeCategories) { Text("\($0.displayEmoji) \($0.displayName)").tag($0.id) }
            }
            Toggle("Active", isOn: $isActive)
            HStack {
                if let bill {
                    Button("Delete", role: .destructive) {
                        BudgetStore.context.delete(bill); try? BudgetStore.save(); dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
                    .disabled(name.isEmpty || Money.cents(from: amount) == nil)
            }
        }
        .padding(20).frame(width: 380)
        .onAppear {
            guard let bill else { return }
            name = bill.name ?? ""; amount = Money.plain(bill.amountCents); day = Int(bill.dayOfMonth)
            categoryID = bill.category?.id; isActive = bill.isActive
        }
    }

    private func save() {
        guard let cents = Money.cents(from: amount) else { return }
        let category = household.activeCategories.first { $0.id == categoryID }
        if let bill {
            RecurringBills.update(bill, name: name, merchant: bill.merchant, amountCents: cents, dayOfMonth: day,
                                  category: category, spender: bill.spenderName, isActive: isActive)
            try? BudgetStore.save()
        } else {
            _ = try? RecurringBills.add(name: name, merchant: nil, amountCents: cents, dayOfMonth: day,
                                        category: category, spender: AppConfig.spenderName, to: household)
        }
        RecurringBills.postDue()
        dismiss()
    }
}

// MARK: - Categories

private struct MacCategoriesView: View {
    let household: Household
    @FetchRequest private var categories: FetchedResults<BudgetCategory>
    @State private var overall = ""
    @State private var newName = ""

    init(household: Household) {
        self.household = household
        _categories = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "sortOrder", ascending: true)],
                                   predicate: NSPredicate(format: "household == %@ AND isArchived == NO AND name != %@",
                                                          household, Household.overallBudgetMarker))
    }

    var body: some View {
        Form {
            Section("Monthly Budget") {
                TextField("Overall monthly budget (optional)", text: $overall)
                    .onSubmit { try? BudgetStore.setOverallBudget(Money.cents(from: overall), for: household) }
                Text("Categories total \(Money.format(categories.reduce(0) { $0 + $1.monthlyLimitCents }, showCents: false)). Leave the overall budget empty to use the category total.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Categories") {
                ForEach(categories) { category in
                    MacCategoryRow(category: category)
                }
                HStack {
                    TextField("New category", text: $newName)
                    Button("Add") {
                        _ = try? BudgetStore.addCategory(name: newName, emoji: "💵", limitCents: 0, to: household)
                        newName = ""
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Categories")
        .onAppear { overall = household.overallBudgetCents.map { Money.plain($0) } ?? "" }
    }
}

private struct MacCategoryRow: View {
    @ObservedObject var category: BudgetCategory
    @State private var limit = ""

    var body: some View {
        HStack {
            Text("\(category.displayEmoji) \(category.displayName)")
            Spacer()
            Toggle("Roll over", isOn: Binding(get: { category.rolloverEnabled },
                                              set: { category.rolloverEnabled = $0; try? BudgetStore.save() }))
                .toggleStyle(.checkbox)
            TextField("Limit", text: $limit)
                .frame(width: 90).multilineTextAlignment(.trailing)
                .onSubmit {
                    category.monthlyLimitCents = Money.cents(from: limit) ?? 0
                    try? BudgetStore.save()
                }
        }
        .onAppear { limit = Money.plain(category.monthlyLimitCents) }
    }
}

// MARK: - Expense editor

struct MacExpenseEditor: View {
    let household: Household
    let expense: Expense?
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var merchant = ""
    @State private var note = ""
    @State private var date = Date.now
    @State private var categoryID: UUID?
    @State private var tags = ""
    @State private var card = ""
    @State private var isRefund = false
    @State private var leaveOut = false
    @State private var receipt: Data?
    @State private var pickingReceipt = false

    var body: some View {
        Form {
            TextField("Amount", text: $amount)
            Picker("Category", selection: $categoryID) {
                Text("Choose…").tag(UUID?.none)
                ForEach(household.activeCategories) { Text("\($0.displayEmoji) \($0.displayName)").tag($0.id) }
            }
            TextField("Merchant", text: $merchant)
                .onChange(of: merchant) { _, value in
                    if expense == nil, categoryID == nil,
                       let suggestion = BudgetStore.suggestedCategory(forMerchant: value, in: household) {
                        categoryID = suggestion.id
                    }
                }
            DatePicker("Date", selection: $date, displayedComponents: .date)
            TextField("Note", text: $note)
            Toggle("Refund or return", isOn: $isRefund)
            Toggle("Leave out of budget", isOn: $leaveOut)
                .help("Keep it in Activity without counting it toward any totals, like a reimbursed work expense")
            TextField("Paid with", text: $card, prompt: Text("Card (optional)"))
            TextField("Tags", text: $tags, prompt: Text("vacation, christmas"))
            LabeledContent("Receipt") {
                HStack {
                    if let receipt, let image = NSImage(data: receipt) {
                        Image(nsImage: image).resizable().scaledToFit().frame(height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        Button("Remove", role: .destructive) { self.receipt = nil }
                    } else {
                        Button("Attach…") { pickingReceipt = true }
                    }
                }
            }
            .fileImporter(isPresented: $pickingReceipt, allowedContentTypes: [.image]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let image = NSImage(contentsOf: url) { receipt = MacReceipt.compress(image) }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(expense == nil ? "Add" : "Save", action: save).keyboardShortcut(.defaultAction)
                    .disabled(Money.cents(from: amount) == nil || categoryID == nil)
            }
        }
        .padding(20).frame(width: 400)
        .onAppear {
            guard let expense else { return }
            amount = Money.plain(abs(expense.amountCents)); isRefund = expense.amountCents < 0; merchant = expense.merchant ?? ""
            note = expense.note ?? ""; date = expense.date ?? .now; categoryID = expense.category?.id
            tags = expense.tagList.joined(separator: ", "); receipt = expense.receiptImage
            card = expense.paymentCard ?? ""; leaveOut = expense.excludeFromBudget
        }
    }

    private func save() {
        guard let positive = Money.cents(from: amount) else { return }
        let cents = isRefund ? -positive : positive
        let category = household.activeCategories.first { $0.id == categoryID }
        if let expense {
            expense.receiptImage = receipt
            expense.paymentCard = card.trimmingCharacters(in: .whitespaces).nilIfEmpty
            expense.excludeFromBudget = leaveOut
            try? BudgetStore.update(expense, amountCents: cents, category: category, merchant: merchant,
                                    note: note, date: date, tags: tags)
        } else {
            let added = try? BudgetStore.addExpense(amountCents: cents, category: category, merchant: merchant,
                                                    note: note, date: date, source: .app, household: household,
                                                    tags: tags, receipt: receipt, card: card, save: !leaveOut)
            if leaveOut, let added { added.excludeFromBudget = true; try? BudgetStore.save() }
        }
        dismiss()
    }
}

enum MacReceipt {
    /// At most 1600 pixels on the longest side, JPEG, so receipts stay small in iCloud.
    static func compress(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let longest = CGFloat(max(cg.width, cg.height))
        let scale = min(1, 1600 / max(longest, 1))
        let width = Int(CGFloat(cg.width) * scale), height = Int(CGFloat(cg.height) * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let resized = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: resized).representation(using: .jpeg, properties: [.compressionFactor: 0.6])
    }
}
