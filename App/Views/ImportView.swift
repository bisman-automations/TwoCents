import SwiftUI
import UniformTypeIdentifiers

/// Holds a file that's waiting to be imported, whether it came from Settings → Import
/// Transactions or from "Open in Two Cents" in another app's share sheet (Wallet's
/// Export Transactions, Files, Mail…).
@MainActor
final class ImportCoordinator: ObservableObject {
    static let shared = ImportCoordinator()

    struct Pending: Identifiable {
        let id = UUID()
        let result: ImportParseResult
        let fileName: String
    }

    @Published var pending: Pending?
    @Published var errorMessage: String?

    func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let result: ImportParseResult
            if url.pathExtension.lowercased() == "pdf" || data.starts(with: Array("%PDF".utf8)) {
                result = try StatementPDF.parse(data)
            } else {
                let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                result = try TransactionImporter.parse(text)
            }
            pending = Pending(result: result, fileName: url.lastPathComponent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ImportPreviewView: View {
    let pending: ImportCoordinator.Pending
    let household: Household
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [ImportCandidate] = []
    @State private var cardholders: [String: String] = [:]
    /// Detected card label ("" when the file doesn't say) → the name to save.
    @State private var cards: [String: String] = [:]
    @State private var knownCards: [String] = []
    @State private var errorMessage: String?
    @State private var importedCount: Int?

    private var categories: [BudgetCategory] { household.activeCategories }
    private var chosen: [ImportCandidate] { candidates.filter { $0.include && ($0.kind?.isImported ?? true) } }
    private var spending: [ImportCandidate] { chosen.filter { !$0.isMoneyIn } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("File", value: pending.result.formatName)
                    LabeledContent("Spending", value: "\(spending.count) · \(Money.format(spending.reduce(0) { $0 + $1.transaction.amountCents }))")
                    let moneyIn = chosen.filter(\.isMoneyIn)
                    if !moneyIn.isEmpty {
                        LabeledContent("Money in", value: "\(moneyIn.count) · \(Money.format(moneyIn.reduce(0) { $0 + $1.transaction.amountCents }))")
                    }
                    let duplicates = candidates.filter { $0.status != .new }.count
                    if duplicates > 0 {
                        Text("\(duplicates) look like expenses already in your budget and are unchecked.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if pending.result.skipped > 0 {
                        Text("\(pending.result.skipped) rows couldn't be read and were skipped.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section {
                    ForEach(cards.keys.sorted(), id: \.self) { detected in
                        LabeledContent(detected.isEmpty ? "Card" : detected) {
                            TextField("Optional", text: Binding(
                                get: { cards[detected] ?? "" },
                                set: { cards[detected] = $0 }))
                            .multilineTextAlignment(.trailing)
                        }
                    }
                    let unused = knownCards.filter { !cards.values.contains($0) }
                    if cards.count == 1, let only = cards.keys.first, !unused.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(unused.prefix(6), id: \.self) { card in
                                    Button(card) { cards[only] = card }
                                        .buttonStyle(.bordered)
                                        .font(.caption)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Paid With")
                } footer: {
                    Text("Name the card these were charged to, like \"Chase Freedom\". Two Cents remembers it for next time.")
                }

                if !cardholders.isEmpty {
                    Section {
                        ForEach(cardholders.keys.sorted(), id: \.self) { holder in
                            LabeledContent(holder) {
                                TextField("Name in Two Cents", text: Binding(
                                    get: { cardholders[holder] ?? "" },
                                    set: { newValue in
                                        cardholders[holder] = newValue
                                        for index in candidates.indices where candidates[index].transaction.purchasedBy == holder {
                                            candidates[index].spender = newValue
                                        }
                                    }))
                                .multilineTextAlignment(.trailing)
                            }
                        }
                    } header: {
                        Text("Who Spent It")
                    } footer: {
                        Text("Use the same names you each set in Settings, so the People tab lines up.")
                    }
                }

                Section("Spending") {
                    ForEach($candidates) { $candidate in
                        if !candidate.isMoneyIn {
                            ImportRow(candidate: $candidate, categories: categories, household: household)
                        }
                    }
                }
                if candidates.contains(where: \.isMoneyIn) {
                    Section {
                        ForEach($candidates) { $candidate in
                            if candidate.isMoneyIn {
                                MoneyInRow(candidate: $candidate, categories: categories)
                            }
                        }
                    } header: {
                        Text("Money In")
                    } footer: {
                        Text("Income is money you earned, like a paycheck, and counts toward Left to Assign. A refund gives money back to its category. Card payments aren't added: they pay for purchases already in your budget. Skip transfers between your own accounts.")
                    }
                }
            }
            .navigationTitle("Import")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import \(chosen.count)") { commit() }
                        .disabled(chosen.isEmpty)
                }
            }
            .onAppear(perform: load)
            .alert("Import failed", isPresented: .constant(errorMessage != nil)) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
            .alert("Imported \(importedCount ?? 0) expenses", isPresented: .constant(importedCount != nil)) {
                Button("Done") { importedCount = nil; dismiss() }
            }
        }
    }

    private func load() {
        guard candidates.isEmpty else { return }
        candidates = ImportMatcher.candidates(for: pending.result.transactions, in: household)
        for candidate in candidates {
            if let holder = candidate.transaction.purchasedBy { cardholders[holder] = candidate.spender }
            let detected = candidate.transaction.card ?? ""
            if cards[detected] == nil { cards[detected] = ImportMatcher.cardName(for: candidate.transaction.card) }
        }
        knownCards = BudgetStore.knownCards(in: household)
    }

    private func commit() {
        do {
            let names = cards.mapValues { $0.trimmingCharacters(in: .whitespaces) }
            for (detected, name) in names { ImportMatcher.rememberCardName(name, for: detected.nilIfEmpty) }
            importedCount = try ImportMatcher.commit(candidates, to: household, cardNames: names)
            #if os(iOS)
            if pending.result.formatName == "Apple Card" { AppleCardImporter.markImported() }
            #endif
        } catch {
            errorMessage = PersistenceController.describe(error)
        }
    }
}

/// A credit in an import: choose Income, Refund or Skip.
private struct MoneyInRow: View {
    @Binding var candidate: ImportCandidate
    let categories: [BudgetCategory]

    private var category: BudgetCategory? { categories.first { $0.id == candidate.categoryID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(candidate.transaction.merchant).font(.body.weight(.medium)).lineLimit(1)
                Spacer()
                Text("+" + Money.format(candidate.transaction.amountCents))
                    .monospacedDigit()
                    .foregroundStyle(candidate.kind?.isImported == true ? Color.green : Color.secondary)
            }
            HStack(spacing: 6) {
                Text(candidate.transaction.date.formatted(.dateTime.month(.abbreviated).day()))
                if candidate.status == .alreadyImported {
                    Text("· Already imported").foregroundStyle(.orange)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            Picker("Handle as", selection: Binding(
                get: { candidate.kind ?? .skip },
                set: { candidate.kind = $0; candidate.include = $0.isImported })) {
                ForEach(MoneyInKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if candidate.kind == .refund {
                Menu {
                    ForEach(categories) { option in
                        Button("\(option.displayEmoji) \(option.displayName)") { candidate.categoryID = option.id }
                    }
                } label: {
                    Text(category.map { "Back to \($0.displayEmoji) \($0.displayName)" } ?? "Choose category")
                        .font(.caption.weight(.medium))
                }
            }
        }
        .padding(.vertical, 2)
        .opacity(candidate.kind?.isImported == true ? 1 : 0.6)
    }
}

private struct ImportRow: View {
    @Binding var candidate: ImportCandidate
    let categories: [BudgetCategory]
    let household: Household

    private var category: BudgetCategory? { categories.first { $0.id == candidate.categoryID } }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                candidate.include.toggle()
            } label: {
                Image(systemName: candidate.include ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(candidate.include ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(candidate.include ? "Included" : "Not included")

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(candidate.linkToMerchant ?? candidate.merchantName.nilIfEmpty ?? candidate.transaction.merchant)
                        .font(.body.weight(.medium)).lineLimit(1)
                    Spacer()
                    Text(Money.format(candidate.transaction.amountCents)).monospacedDigit()
                }
                if let suggested = candidate.suggestedMerchant {
                    merchantSuggestion(suggested)
                }
                HStack(spacing: 6) {
                    Text(candidate.transaction.date.formatted(.dateTime.month(.abbreviated).day()))
                    Text("·")
                    Text(candidate.spender)
                    if candidate.transaction.isCardPayment {
                        Text("· Card payment, not counted").foregroundStyle(.orange)
                    } else if candidate.transaction.isTransfer {
                        Text("· Transfer between accounts, not counted").foregroundStyle(.orange)
                    } else if candidate.transaction.isPending {
                        Text("· Pending, may change when it posts").foregroundStyle(.orange)
                    } else if candidate.status == .possibleDuplicate {
                        Text("· Possible duplicate").foregroundStyle(.orange)
                    } else if candidate.status == .alreadyImported {
                        Text("· Already imported").foregroundStyle(.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Menu {
                    ForEach(categories) { option in
                        Button("\(option.displayEmoji) \(option.displayName)") { candidate.categoryID = option.id }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(category.map { "\($0.displayEmoji) \($0.displayName)" } ?? "Choose category")
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(category == nil ? Color.orange.opacity(0.15) : Color.secondary.opacity(0.12),
                                in: Capsule())
                }
                if let source = candidate.transaction.sourceCategory, category == nil {
                    Text("Card category: \(source)").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
        .opacity(candidate.include ? 1 : 0.6)
    }

    /// "Same as Saint Gianna's Maternity Home?" with a button to link it.
    @ViewBuilder
    private func merchantSuggestion(_ suggested: String) -> some View {
        if candidate.linkToMerchant == suggested {
            HStack(spacing: 4) {
                Image(systemName: "link")
                Text("Shown as \(suggested) · was \(candidate.transaction.merchant)").lineLimit(1)
                Button("Undo") { candidate.linkToMerchant = nil }
                    .buttonStyle(.borderless)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 6) {
                Text("Same as \(suggested)?").lineLimit(1)
                Button("Combine") {
                    candidate.linkToMerchant = suggested
                    // A merchant shares one category: use the one it already has.
                    if let raw = MerchantNames.merchants(in: household).first(where: { $0.name == suggested })?.rawNames.first,
                       let category = BudgetStore.suggestedCategory(forMerchant: raw, in: household) {
                        candidate.categoryID = category.id
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.semibold))
            }
            .font(.caption)
            .foregroundStyle(.blue)
        }
    }
}

/// Settings row that picks a CSV file or PDF statement from Files.
struct ImportTransactionsButton: View {
    @State private var picking = false
    @ObservedObject private var coordinator = ImportCoordinator.shared

    var body: some View {
        Button {
            picking = true
        } label: {
            Label("Import Transactions", systemImage: "square.and.arrow.down")
        }
        .fileImporter(isPresented: $picking,
                      allowedContentTypes: [.commaSeparatedText, .pdf, .plainText, .text]) { result in
            if case .success(let url) = result { coordinator.open(url) }
        }
    }
}
