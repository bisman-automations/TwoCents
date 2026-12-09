import SwiftUI
import CoreData

struct RecurringBillsView: View {
    let household: Household
    @FetchRequest private var bills: FetchedResults<RecurringBill>
    @State private var editing: RecurringBill?
    @State private var adding = false

    init(household: Household) {
        self.household = household
        _bills = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "dayOfMonth", ascending: true),
                                                NSSortDescriptor(key: "name", ascending: true)],
                              predicate: NSPredicate(format: "household == %@", household))
    }

    /// Bills that aren't monthly count as what's set aside for them each month.
    private var monthlyTotal: Int64 { bills.filter(\.isActive).reduce(0) { $0 + $1.monthlySetAsideCents } }
    private var hasNonMonthly: Bool { bills.contains { $0.isActive && $0.interval > 1 } }

    var body: some View {
        List {
            if bills.isEmpty {
                ContentUnavailableView {
                    Label("No recurring bills", systemImage: "repeat")
                } description: {
                    Text("Add bills that are the same every month, like the mortgage, internet or subscriptions. They're added to the budget on their due day.")
                } actions: {
                    Button("Add Bill") { adding = true }.buttonStyle(.borderedProminent)
                }
            } else {
                Section {
                    ForEach(bills) { bill in
                        Button { editing = bill } label: { BillRow(bill: bill) }
                            .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        offsets.map { bills[$0] }.forEach { BudgetStore.context.delete($0) }
                        try? BudgetStore.save()
                    }
                } footer: {
                    Text("\(Money.format(monthlyTotal)) a month\(hasNonMonthly ? ", with yearly and quarterly bills spread across the months" : ""). Bills are added on their due day by the budget owner's iPhone, so they're never added twice.")
                }
            }
        }
        .navigationTitle("Recurring Bills")
        .toolbar {
            Button { adding = true } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add bill")
        }
        .sheet(item: $editing) { RecurringBillEditor(household: household, bill: $0) }
        .sheet(isPresented: $adding) { RecurringBillEditor(household: household, bill: nil) }
    }
}

private struct BillRow: View {
    @ObservedObject var bill: RecurringBill

    var body: some View {
        HStack(spacing: 12) {
            Text(bill.category?.displayEmoji ?? "🧾").font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(bill.displayName).font(.body.weight(.medium))
                Text(schedule + (bill.isActive ? "" : " · Paused"))
                    .font(.caption).foregroundStyle(.secondary)
                if bill.interval > 1 {
                    Text("Set aside \(Money.format(bill.monthlySetAsideCents)) a month"
                         + (bill.renewalDate.map { " · renews \($0.formatted(.dateTime.month(.abbreviated).day().year()))" } ?? ""))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(Money.format(bill.amountCents)).monospacedDigit()
        }
        .opacity(bill.isActive ? 1 : 0.5)
        .contentShape(Rectangle())
    }

    private var schedule: String {
        let prefix = bill.isInsurance ? "Insurance · " : ""
        guard bill.interval > 1 else { return prefix + "Day \(bill.dayOfMonth) of each month" }
        let months = (0..<(12 / bill.interval)).map { i -> String in
            let m = ((Int(bill.anchorMonth == 0 ? 1 : bill.anchorMonth) - 1 + i * bill.interval) % 12)
            return Calendar.current.shortMonthSymbols[m]
        }
        return prefix + "Day \(bill.dayOfMonth) of " + months.joined(separator: ", ")
    }
}

struct RecurringBillEditor: View {
    let household: Household
    let bill: RecurringBill?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var merchant = ""
    @State private var amount = ""
    @State private var day = 1
    @State private var categoryID: UUID?
    @State private var spender = ""
    @State private var isActive = true
    @State private var interval = 1
    @State private var anchorMonth = Calendar.current.component(.month, from: .now)
    @State private var isInsurance = false
    @State private var hasRenewal = false
    @State private var renewal = Date.now
    @State private var notes = ""

    private var cents: Int64? { Money.cents(from: amount) }
    private var showsSchedule: Bool { household.isEnabled(.nonMonthlyBills) || interval > 1 || isInsurance }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (e.g. Internet)", text: $name)
                    TextField("Amount", text: $amount).keyboardType(.decimalPad)
                    Picker("Due on day", selection: $day) {
                        ForEach(1...31, id: \.self) { Text("\($0)").tag($0) }
                    }
                }
                if showsSchedule {
                    Section {
                        Picker("Every", selection: $interval) {
                            Text("Month").tag(1)
                            Text("3 months").tag(3)
                            Text("6 months").tag(6)
                            Text("Year").tag(12)
                        }
                        if interval > 1 {
                            Picker(interval == 12 ? "Due in" : "Next due in", selection: $anchorMonth) {
                                ForEach(1...12, id: \.self) { Text(Calendar.current.monthSymbols[$0 - 1]).tag($0) }
                            }
                        }
                        Toggle("Insurance policy", isOn: $isInsurance)
                        if isInsurance {
                            Toggle("Renewal date", isOn: $hasRenewal)
                            if hasRenewal { DatePicker("Renews", selection: $renewal, displayedComponents: .date) }
                            TextField("Notes (policy number, agent…)", text: $notes, axis: .vertical)
                        }
                    } header: {
                        Text("Schedule")
                    } footer: {
                        if interval > 1, let cents {
                            Text("Set aside \(Money.format(cents / Int64(interval))) a month so it's covered when it's due. It's added to the budget only in the months it's due.")
                        }
                    }
                }
                Section("Category") {
                    CategoryGrid(categories: household.activeCategories, selection: $categoryID)
                }
                Section {
                    TextField("Store or company (optional)", text: $merchant)
                    TextField("Who pays (optional)", text: $spender)
                    Toggle("Active", isOn: $isActive)
                } footer: {
                    Text("On the due day it's added as an expense. If a month is shorter, a bill due on the 31st is added on the last day.")
                }
            }
            .navigationTitle(bill == nil ? "New Bill" : "Edit Bill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || cents == nil)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard let bill else { spender = AppConfig.spenderName; return }
        name = bill.name ?? ""
        merchant = bill.merchant ?? ""
        amount = Money.plain(bill.amountCents)
        day = Int(bill.dayOfMonth)
        categoryID = bill.category?.id
        spender = bill.spenderName ?? ""
        isActive = bill.isActive
        interval = bill.interval
        if bill.anchorMonth > 0 { anchorMonth = Int(bill.anchorMonth) }
        isInsurance = bill.isInsurance
        hasRenewal = bill.renewalDate != nil
        renewal = bill.renewalDate ?? renewal
        notes = bill.notes ?? ""
    }

    private func applySchedule(to bill: RecurringBill) {
        bill.intervalMonths = Int16(interval)
        bill.anchorMonth = interval > 1 ? Int16(anchorMonth) : 0
        bill.kind = isInsurance ? "insurance" : nil
        bill.renewalDate = isInsurance && hasRenewal ? renewal : nil
        bill.notes = isInsurance ? notes.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty : nil
    }

    private func save() {
        guard let cents else { return }
        let category = household.activeCategories.first { $0.id == categoryID }
        if let bill {
            RecurringBills.update(bill, name: name, merchant: merchant, amountCents: cents, dayOfMonth: day,
                                  category: category, spender: spender, isActive: isActive)
            applySchedule(to: bill)
            try? BudgetStore.save()
        } else if let added = try? RecurringBills.add(name: name, merchant: merchant, amountCents: cents, dayOfMonth: day,
                                                     category: category, spender: spender, to: household) {
            applySchedule(to: added)
            try? BudgetStore.save()
        }
        RecurringBills.postDue()
        dismiss()
    }
}

/// "Coming Up" on the Budget tab: bills not yet added this month.
struct UpcomingBillsSection: View {
    let household: Household
    @FetchRequest private var bills: FetchedResults<RecurringBill>
    @FetchRequest private var expenses: FetchedResults<Expense>   // refreshes when bills post

    init(household: Household) {
        self.household = household
        _bills = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "dayOfMonth", ascending: true)],
                              predicate: NSPredicate(format: "household == %@ AND isActive == YES", household))
        let interval = BudgetStore.monthInterval(for: .now)
        _expenses = FetchRequest(sortDescriptors: [],
                                 predicate: NSPredicate(format: "household == %@ AND source == %@ AND date >= %@",
                                                        household, ExpenseSource.recurring.rawValue, interval.start as NSDate))
    }

    var body: some View {
        let posted = Set(expenses.compactMap(\.externalID))
        let upcoming = bills.filter { $0.isDue(in: .now) && !posted.contains(RecurringBills.externalID(for: $0, month: .now)) }
        if !upcoming.isEmpty {
            Section {
                ForEach(upcoming) { bill in
                    HStack {
                        Text(bill.category?.displayEmoji ?? "🧾")
                        Text(bill.displayName)
                        Spacer()
                        Text(RecurringBills.dueDate(for: bill).formatted(.dateTime.month(.abbreviated).day()))
                            .foregroundStyle(.secondary)
                        Text(Money.format(bill.amountCents)).monospacedDigit()
                    }
                    .font(.subheadline)
                }
            } header: {
                Text("Coming Up")
            } footer: {
                Text("\(Money.format(upcoming.reduce(0) { $0 + $1.amountCents })) in bills still to come this month.")
            }
        }
    }
}
