import SwiftUI

// Apple Card, Apple Cash and Savings transactions read on-device with FinanceKit.
//
// FinanceKit needs a managed entitlement that Apple grants per app (organization
// developer accounts only). Calling it without the entitlement crashes the app, so this
// code only compiles when the FINANCEKIT flag is set. See docs/RELEASING.md →
// "Apple Card import (FinanceKit)" for turning it on once Apple approves the request.

#if FINANCEKIT && canImport(FinanceKit)
import FinanceKit

@MainActor
enum AppleCardImporter {
    static let lastImportKey = "financeKitLastImport"
    static let autoCheckKey = "financeKitAutoCheck"

    static var isAvailable: Bool { FinanceStore.isDataAvailable(.financialData) }

    static var autoCheck: Bool {
        get { AppConfig.sharedDefaults.bool(forKey: autoCheckKey) }
        set { AppConfig.sharedDefaults.set(newValue, forKey: autoCheckKey) }
    }

    /// Asks for permission (the first time), reads purchases since the last import (or the
    /// last 60 days), and returns them in the same form as a CSV import, so the usual
    /// preview handles duplicates, categories and who paid.
    static func fetchNew() async throws -> ImportParseResult {
        let store = FinanceStore.shared
        let status = try await store.requestAuthorization()
        guard status == .authorized else { throw AppleCardError.notAuthorized }

        let since = (AppConfig.sharedDefaults.object(forKey: lastImportKey) as? Date)
            .map { Calendar.current.date(byAdding: .day, value: -3, to: $0) ?? $0 } // catch late-posting purchases
            ?? Calendar.current.date(byAdding: .day, value: -60, to: .now)!
        let predicate = #Predicate<FinanceKit.Transaction> { $0.transactionDate >= since }
        let query = TransactionQuery(sortDescriptors: [SortDescriptor(\.transactionDate, order: .reverse)],
                                     predicate: predicate, limit: 500, offset: nil)
        let transactions = try await store.transactions(query: query)
        // "Apple Card", "Apple Cash", "Savings": which account each purchase came from.
        let accounts = (try? await store.accounts(query: AccountQuery(sortDescriptors: [], predicate: nil, limit: nil, offset: nil))) ?? []
        let accountNames = Dictionary(accounts.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })

        var imported: [ImportedTransaction] = []
        var skipped = 0
        for t in transactions {
            guard t.status != .rejected else { skipped += 1; continue }
            let cents = Money.cents(from: abs(t.transactionAmount.amount))
            guard cents > 0 else { skipped += 1; continue }
            let description = t.transactionDescription
            // Credits are money coming in: returns, card payments, Daily Cash, deposits.
            var moneyIn: MoneyInKind?
            if t.creditDebitIndicator == .credit {
                switch t.transactionType {
                case .refund: moneyIn = .refund
                case .deposit, .interest, .dividend: moneyIn = .income
                case .billPayment, .loan: moneyIn = .cardPayment
                case .transfer: moneyIn = .skip
                default: moneyIn = MoneyInKind.guess(description, isCardAccount: true)
                }
            }
            imported.append(ImportedTransaction(
                id: "fk:\(t.id.uuidString)",
                date: t.transactionDate,
                merchant: t.merchantName ?? TransactionImporter.cleanMerchant(description),
                details: description,
                amountCents: cents,
                sourceCategory: nil,
                type: nil,
                purchasedBy: nil,
                card: accountNames[t.accountID] ?? "Apple Card",
                moneyIn: moneyIn))
        }
        return ImportParseResult(transactions: imported, skipped: skipped, formatName: "Apple Card")
    }

    static func markImported() {
        AppConfig.sharedDefaults.set(Date.now, forKey: lastImportKey)
    }

    /// Opens the import preview if there's anything new. Quietly does nothing otherwise.
    static func checkInBackground() async {
        guard autoCheck, isAvailable,
              (try? await FinanceStore.shared.authorizationStatus()) == .authorized,
              let result = try? await fetchNew() else { return }
        let fresh = result.transactions.filter { BudgetStore.expense(externalID: $0.id) == nil }
        guard !fresh.isEmpty else { return }
        ImportCoordinator.shared.pending = .init(result: result, fileName: "Apple Card")
    }
}

enum AppleCardError: LocalizedError {
    case notAuthorized
    var errorDescription: String? {
        "Two Cents doesn't have access to your Apple Card transactions. You can allow it in Settings → Privacy & Security → Wallet."
    }
}

/// Settings rows: import now, and check automatically when the app opens.
struct AppleCardImportSection: View {
    @State private var working = false
    @State private var errorMessage: String?
    @State private var autoCheck = AppleCardImporter.autoCheck

    var body: some View {
        if AppleCardImporter.isAvailable {
            Section {
                Button {
                    Task { await run() }
                } label: {
                    HStack {
                        Label("Import from Apple Card", systemImage: "creditcard.fill")
                        if working { Spacer(); ProgressView() }
                    }
                }
                .disabled(working)
                Toggle("Check when Two Cents opens", isOn: $autoCheck)
                    .onChange(of: autoCheck) { _, on in AppleCardImporter.autoCheck = on }
            } header: {
                Text("Apple Card")
            } footer: {
                Text("Reads Apple Card, Apple Cash and Savings purchases on this iPhone. You review them before anything is added, and they never leave your iCloud.")
            }
            .alert("Couldn't import", isPresented: .constant(errorMessage != nil)) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func run() async {
        working = true
        defer { working = false }
        do {
            let result = try await AppleCardImporter.fetchNew()
            ImportCoordinator.shared.pending = .init(result: result, fileName: "Apple Card")
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
#else
/// Placeholder while FinanceKit isn't enabled for this build.
@MainActor
enum AppleCardImporter {
    static var isAvailable: Bool { false }
    static func markImported() {}
    static func checkInBackground() async {}
}

struct AppleCardImportSection: View {
    var body: some View { EmptyView() }
}
#endif
