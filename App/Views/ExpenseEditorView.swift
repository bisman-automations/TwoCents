import SwiftUI
import CoreData

struct ExpenseEditorView: View {
    let household: Household
    var expense: Expense? = nil
    var initialCategoryID: UUID? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var merchant = ""
    @State private var note = ""
    @State private var date = Date.now
    @State private var categoryID: UUID?
    @State private var userPickedCategory = false
    @State private var errorMessage: String?
    @State private var tags: [String] = []
    @State private var receipt: Data?
    @State private var splitting = false
    @State private var knownTags: [String] = []
    @State private var card = ""
    @State private var isRefund = false
    @State private var leaveOut = false
    @State private var reimbursable = false
    @State private var knownCards: [String] = []
    @FocusState private var amountFocused: Bool

    private var categories: [BudgetCategory] { BudgetStore.categories(in: household) }
    private var canEdit: Bool { expense.map { PersistenceController.shared.canEdit($0) } ?? true }
    private var cents: Int64? { Money.cents(from: amountText).map { isRefund ? -$0 : $0 } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(Money.format(0), text: $amountText)
                        .keyboardType(.decimalPad)
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .multilineTextAlignment(.center)
                        .focused($amountFocused)
                    Toggle("Refund or return", isOn: $isRefund)
                } footer: {
                    if isRefund { Text("A refund gives the money back to its category.") }
                }
                Section("Category") {
                    CategoryGrid(categories: categories, selection: $categoryID) {
                        userPickedCategory = true
                    }
                }
                Section {
                    TextField("Merchant (optional)", text: $merchant)
                        .onChange(of: merchant) { _, newValue in
                            guard !userPickedCategory,
                                  let suggestion = BudgetStore.suggestedCategory(forMerchant: newValue, in: household)
                            else { return }
                            categoryID = suggestion.id
                        }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    TextField("Note", text: $note, axis: .vertical)
                }
                Section("Paid With") {
                    TextField("Card (optional)", text: $card)
                    let suggestions = knownCards.filter { $0 != card }
                    if !suggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(suggestions.prefix(6), id: \.self) { name in
                                    Button(name) { card = name }.buttonStyle(.bordered).font(.caption)
                                }
                            }
                        }
                    }
                }
                Section {
                    Toggle("Leave out of budget", isOn: $leaveOut)
                } footer: {
                    Text("It stays in Activity but doesn't count toward any totals. Good for a work expense you'll be reimbursed for.")
                }
                if household.isEnabled(.reimbursements) && !isRefund {
                    Section {
                        Toggle("I'll be paid back", isOn: $reimbursable)
                    } footer: {
                        Text("For FSA, HSA, insurance or work expenses. It counts in the budget until the money comes back; match it in Settings → Reimbursements.")
                    }
                }
                Section("Tags") {
                    TagEditor(tags: $tags, suggestions: knownTags)
                }
                ReceiptSection(data: $receipt)
                if let expense {
                    Section {
                        LabeledContent("Added by", value: expense.spenderName ?? "Someone")
                        LabeledContent("Logged from", value: expense.expenseSource.label)
                    }
                    let parts = BudgetStore.splitParts(of: expense)
                    if parts.count > 1 {
                        Section("Split Purchase") {
                            ForEach(parts) { part in
                                LabeledContent("\(part.category?.displayEmoji ?? "❔") \(part.category?.displayName ?? "Uncategorized")",
                                               value: Money.format(part.amountCents))
                            }
                        }
                    } else if canEdit {
                        Section {
                            Button { splitting = true } label: {
                                Label("Split Across Categories", systemImage: "square.split.2x1")
                            }
                        } footer: {
                            Text("For one purchase that covers several categories, like groceries and household items at Target.")
                        }
                    }
                    if canEdit {
                        Section {
                            Button("Delete Expense", role: .destructive) {
                                try? BudgetStore.delete(expense)
                                dismiss()
                            }
                        }
                    }
                }
            }
            .disabled(!canEdit)
            .navigationTitle(expense == nil ? "New Expense" : "Edit Expense")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if expense == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(cents == nil || !canEdit)
                }
            }
            .alert("Couldn't save", isPresented: .constant(errorMessage != nil)) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
            .onAppear(perform: load)
            .sheet(isPresented: $splitting) {
                if let expense {
                    SplitExpenseView(expense: expense, household: household) { dismiss() }
                }
            }
        }
    }

    private func load() {
        knownTags = BudgetStore.knownTags(in: household)
        knownCards = BudgetStore.knownCards(in: household)
        guard let expense else {
            if let initialCategoryID {
                categoryID = initialCategoryID
                userPickedCategory = true
            }
            amountFocused = true
            return
        }
        amountText = Money.plain(abs(expense.amountCents))
        isRefund = expense.amountCents < 0
        merchant = expense.merchant ?? ""
        note = expense.note ?? ""
        date = expense.date ?? .now
        categoryID = expense.category?.id
        tags = expense.tagList
        receipt = expense.receiptImage
        card = expense.paymentCard ?? ""
        leaveOut = expense.excludeFromBudget
        reimbursable = expense.isReimbursable
        userPickedCategory = true
    }

    private func save() {
        guard let cents else { return }
        let category = categoryID.flatMap { BudgetStore.category(id: $0) }
        do {
            if let expense {
                expense.receiptImage = receipt
                expense.paymentCard = card.trimmingCharacters(in: .whitespaces).nilIfEmpty
                expense.excludeFromBudget = leaveOut
                expense.isReimbursable = reimbursable && !isRefund
                try BudgetStore.update(expense, amountCents: cents, category: category,
                                       merchant: merchant, note: note, date: date,
                                       tags: tags.joined(separator: ","))
            } else {
                let added = try BudgetStore.addExpense(amountCents: cents, category: category, merchant: merchant,
                                                       note: note, date: date, source: .app, household: household,
                                                       tags: tags.joined(separator: ","), receipt: receipt, card: card,
                                                       save: !leaveOut && !reimbursable)
                if leaveOut || reimbursable {
                    added.excludeFromBudget = leaveOut
                    added.isReimbursable = reimbursable && !isRefund
                    try BudgetStore.save()
                }
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct CategoryGrid: View {
    let categories: [BudgetCategory]
    @Binding var selection: UUID?
    var onPick: () -> Void = {}

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
            ForEach(categories) { category in
                let selected = category.id == selection
                Button {
                    selection = category.id
                    onPick()
                } label: {
                    VStack(spacing: 4) {
                        Text(category.displayEmoji).font(.title2)
                        Text(category.displayName).font(.caption).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category.displayName)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}
