import CoreData
import CryptoKit
import Foundation

// MARK: - CSV parsing

/// RFC 4180 CSV: quoted fields, doubled quotes, commas and newlines inside quotes.
enum CSV {
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = nil

        func endField() { row.append(field); field = "" }
        func endRow() {
            endField()
            if !(row.count == 1 && row[0].trimmingCharacters(in: .whitespaces).isEmpty) { rows.append(row) }
            row = []
        }

        while let c = pending ?? iterator.next() {
            pending = nil
            if inQuotes {
                if c == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { field.unicodeScalars.append("\"") } else { inQuotes = false; pending = next }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.unicodeScalars.append(c)
                }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": endField()
                case "\r":
                    if let next = iterator.next(), next != "\n" { pending = next }
                    endRow()
                case "\n": endRow()
                default: field.unicodeScalars.append(c)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }
}

// MARK: - Imported rows

/// What to do with money coming in: a paycheck counts as income, a return reduces a
/// category's spending, and a card payment or transfer is skipped (the purchases it pays
/// for are already in the budget).
enum MoneyInKind: String, CaseIterable, Sendable {
    case income, refund, cardPayment, skip

    var label: String {
        switch self {
        case .income: "Income"
        case .refund: "Refund"
        case .cardPayment: "Card Payment"
        case .skip: "Skip"
        }
    }

    /// Card payments and skipped rows aren't added: a card payment just pays for
    /// purchases that are already in the budget.
    var isImported: Bool { self == .income || self == .refund }

    /// Money leaving a bank account to pay off a credit card.
    static func looksLikeCardPayment(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["card payment", "credit card", "crd pmt", "card pmt", "autopay", "applecard", "apple card",
                "epayment", "e-payment", "payment to", "online pmt", "cc payment", "citi card", "target card",
                "cardmember", "comenity", "syf paymnt", "syf pymt", "pymt elan", "epay chase", "credit crd",
                "discover pymt", "capital one pymt", "amex epayment", "card services"].contains { t.contains($0) }
    }

    /// A best guess from the transaction's type and description.
    static func guess(_ text: String, isCardAccount: Bool) -> MoneyInKind {
        let t = text.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        if has(["payment thank you", "autopay", "payment received", "online payment", "mobile payment"])
            || (isCardAccount && t.contains("payment")) { return .cardPayment }
        if BankDescription.isTransfer(text) { return .skip }
        if has(["transfer", "daily cash", "cash back", "cashback", "reward", "zelle to", "venmo to"]) { return .skip }
        // Money from people and side income, before "credit" below catches "ZELLE CREDIT".
        if has(["zelle", "venmo", "cash app", "paypal transfer", "sponsors", "github spo"]) { return .income }
        // Insurance claims and FSA/HSA reimbursements give money back for something you paid.
        if has(["claim", "ins paymnt", "ins pymt", "insurance pay", "reimb", "fsa", "hsa"]) { return .refund }
        if has(["refund", "return", "credit", "adjustment", "reversal", "dispute"])
            && !has(["tax", "taxrfd"]) { return .refund }
        if has(["payroll", "direct dep", "dir dep", "salary", "paycheck", "deposit", "interest",
                "dividend", "taxrfd", "tax refund", "tax ref"]) { return .income }
        // Money onto a card is usually a return; into a bank account, usually income.
        return isCardAccount ? .refund : .income
    }
}

/// One transaction read from a bank or card export, before it becomes an expense.
struct ImportedTransaction: Identifiable, Hashable, Sendable {
    let id: String            // stable "csv:…" ID, stored in Expense.externalID
    let date: Date
    let merchant: String
    let details: String
    let amountCents: Int64
    let sourceCategory: String?
    let type: String?
    let purchasedBy: String?
    /// The card or account it was charged to, if the file says ("Apple Card", "••1234").
    var card: String? = nil
    /// Set for money coming in (with the suggested handling); nil for spending.
    var moneyIn: MoneyInKind? = nil
    /// Money out of a bank account that pays a credit card. Left unchecked by default:
    /// the purchases it pays for are already in the budget (or come in from the card's own export).
    var isCardPayment = false
    /// Money moved between your own accounts or to investments. Left unchecked by default.
    var isTransfer = false
    /// Not posted yet; it may change or appear again when it posts. Left unchecked by default.
    var isPending = false

    /// Spending that shouldn't count by default.
    var isNotSpending: Bool { isCardPayment || isTransfer || isPending }
}

struct ImportParseResult: Sendable {
    var transactions: [ImportedTransaction]
    var skipped: Int            // payments, credits, refunds and rows that couldn't be read
    var formatName: String
}

enum ImportError: LocalizedError {
    case empty
    case missingColumns([String])
    case noTransactionsInPDF
    case scannedPDF

    var errorDescription: String? {
        switch self {
        case .empty:
            "The file doesn't contain any transactions."
        case .missingColumns(let names):
            "Couldn't find a \(names.joined(separator: " or ")) column. Two Cents reads Apple Card exports and most bank CSV files with a date, a description or merchant, and an amount."
        case .noTransactionsInPDF:
            "Couldn't find any transactions in this PDF. Two Cents reads statements and transaction histories that list a date, a description and an amount for each transaction."
        case .scannedPDF:
            "This PDF is a scanned image, so its text can't be read. Download the statement from your bank's website as a PDF or CSV instead."
        }
    }
}

enum TransactionImporter {
    /// Header names (lowercased) that each field can appear under.
    private static let dateColumns = ["transaction date", "date", "posted date", "posting date", "trans. date",
                                      "processed date", "post date", "effective date"]
    private static let merchantColumns = ["merchant", "payee", "name", "merchant name"]
    private static let detailColumns = ["description", "memo", "details", "transaction description"]
    private static let amountColumns = ["amount (usd)", "amount", "transaction amount"]
    private static let debitColumns = ["debit", "withdrawal", "withdrawals"]
    private static let creditColumns = ["credit", "deposit", "deposits"]
    private static let categoryColumns = ["category"]
    /// Apple Card's Type ("Purchase", "Payment"), or a bank's direction column ("Credit"/"Debit").
    private static let typeColumns = ["type", "transaction type", "credit or debit", "debit or credit",
                                      "credit/debit", "debit/credit", "dr/cr", "cr/dr"]
    private static let purchasedByColumns = ["purchased by", "card member", "cardholder", "card holder"]
    private static let cardColumns = ["card no.", "card number", "card", "card last 4", "last 4", "account",
                                      "account number", "account name", "account #"]

    /// Transaction types that are money coming in rather than spending.
    private static let moneyInTypes = ["payment", "credit", "refund", "return", "daily cash", "adjustment", "transfer",
                                       "deposit", "interest"]

    static func parse(_ text: String) throws -> ImportParseResult {
        let rows = CSV.parse(text.replacingOccurrences(of: "\u{FEFF}", with: ""))
        guard let header = rows.first, rows.count > 1 else { throw ImportError.empty }
        let names = header.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func column(_ options: [String]) -> Int? { options.lazy.compactMap { names.firstIndex(of: $0) }.first }

        guard let dateIndex = column(dateColumns) else { throw ImportError.missingColumns(["Date"]) }
        let merchantIndex = column(merchantColumns)
        let detailIndex = column(detailColumns)
        guard merchantIndex != nil || detailIndex != nil else { throw ImportError.missingColumns(["Merchant", "Description"]) }
        let amountIndex = column(amountColumns)
        let debitIndex = column(debitColumns)
        let creditIndex = column(creditColumns)
        guard amountIndex != nil || debitIndex != nil else { throw ImportError.missingColumns(["Amount"]) }
        let categoryIndex = column(categoryColumns)
        let typeIndex = column(typeColumns)
        let purchasedByIndex = column(purchasedByColumns)
        let cardIndex = column(cardColumns)

        let isAppleCard = names.contains("purchased by") && names.contains("clearing date")
        // Card-number columns mean a credit card export; "Account Name" alone could be a bank account.
        let isCardAccount = isAppleCard || purchasedByIndex != nil
            || column(["card no.", "card number", "card", "card last 4", "last 4"]) != nil

        func value(_ row: [String], _ index: Int?) -> String? {
            guard let index, index < row.count else { return nil }
            let v = row[index].trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? nil : v
        }

        // Banks disagree on signs. With a Type column (Apple Card), purchases are positive.
        // Without one, if most amounts are negative, negative means money spent.
        let signedAmounts = rows.dropFirst().compactMap { value($0, amountIndex).flatMap(parseAmount) }
        let negativeMeansSpent = typeIndex == nil && debitIndex == nil
            && signedAmounts.filter { $0 < 0 }.count > signedAmounts.count / 2

        var transactions: [ImportedTransaction] = []
        var skipped = 0
        for row in rows.dropFirst() {
            guard let dateText = value(row, dateIndex), let date = parseDate(dateText) else { skipped += 1; continue }
            let type = value(row, typeIndex)
            let typeIsMoneyIn = type.map { t in moneyInTypes.contains { t.lowercased().contains($0) } } ?? false

            // Positive = spent, negative = money in.
            var signed: Int64?
            if let debit = value(row, debitIndex).flatMap(parseAmount), debit != 0 {
                signed = abs(debit)
            } else if let credit = value(row, creditIndex).flatMap(parseAmount), credit != 0 {
                signed = -abs(credit)
            } else if let amount = value(row, amountIndex).flatMap(parseAmount) {
                signed = negativeMeansSpent ? -amount : amount
            }
            guard var signedCents = signed, signedCents != 0 else { skipped += 1; continue }
            if typeIsMoneyIn { signedCents = -abs(signedCents) }
            let cents = abs(signedCents)

            let details = value(row, detailIndex) ?? ""
            let merchant = value(row, merchantIndex) ?? BankDescription.merchant(details)
            // A bank's "Credit"/"Debit" direction says which way the money went, not what it
            // is, so it's left out of the guess (otherwise every paycheck reads as a credit).
            let typeHint = type.flatMap { ["credit", "debit", "cr", "dr"].contains($0.lowercased()) ? nil : $0 }
            let moneyIn: MoneyInKind? = signedCents < 0
                ? MoneyInKind.guess("\(typeHint ?? "") \(merchant) \(details)", isCardAccount: isCardAccount)
                : nil
            let id = (moneyIn == nil ? "csv:" : "csvin:") + digest("\(dateText)|\(merchant)|\(details)|\(cents)")
            transactions.append(ImportedTransaction(
                id: id, date: date, merchant: merchant, details: details, amountCents: cents,
                sourceCategory: value(row, categoryIndex), type: type,
                purchasedBy: value(row, purchasedByIndex),
                card: isAppleCard ? "Apple Card" : value(row, cardIndex).flatMap(cardLabel),
                moneyIn: moneyIn,
                isCardPayment: moneyIn == nil && !isCardAccount
                    && MoneyInKind.looksLikeCardPayment("\(typeHint ?? "") \(merchant) \(details)"),
                isTransfer: moneyIn == nil && !isCardAccount
                    && BankDescription.isTransfer("\(typeHint ?? "") \(merchant) \(details)"),
                isPending: BankDescription.isPending(details)))
        }
        if transactions.isEmpty && skipped == 0 { throw ImportError.empty }
        return ImportParseResult(transactions: transactions.sorted { $0.date > $1.date },
                                 skipped: skipped,
                                 formatName: isAppleCard ? "Apple Card" : "CSV")
    }

    // MARK: Helpers

    /// A safe label for a card column: the last four digits of a number ("••1234"), or
    /// a short name ("Freedom Unlimited"). Full card numbers are never kept.
    static func cardLabel(_ text: String) -> String? {
        let digits = text.filter(\.isNumber)
        if digits.count >= 4 { return "••" + digits.suffix(4) }
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(40))
    }

    static func parseAmount(_ text: String) -> Int64? {
        var s = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "")
            .trimmingCharacters(in: .whitespaces)
        var negative = false
        if s.hasPrefix("(") && s.hasSuffix(")") { negative = true; s = String(s.dropFirst().dropLast()) }
        if s.hasPrefix("-") { negative.toggle(); s.removeFirst() }
        guard let value = Decimal(string: s) else { return nil }
        let cents = Money.cents(from: value)
        return negative ? -cents : cents
    }

    private static let dateFormats = ["MM/dd/yyyy", "M/d/yyyy", "yyyy-MM-dd", "M/d/yy", "MM/dd/yy", "dd MMM yyyy", "MMM d, yyyy"]

    static func parseDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        for format in dateFormats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) {
                // Noon avoids a time-zone shift moving the date to the previous day.
                return Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: date)
            }
        }
        return nil
    }

    /// "WAL-MART #3648 1400 SKYLINE…" → "Wal-Mart" when a file has no merchant column.
    static func cleanMerchant(_ description: String) -> String {
        let words = description.split(separator: " ").prefix { word in
            !word.contains("#") && !word.allSatisfy(\.isNumber) && word.count < 20
        }
        let name = words.prefix(3).joined(separator: " ")
        return (name.isEmpty ? description : name).capitalized
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Matching against the budget

/// What the preview shows for each imported row.
struct ImportCandidate: Identifiable {
    enum Status { case new, possibleDuplicate, alreadyImported }

    let transaction: ImportedTransaction
    var status: Status
    var include: Bool
    var categoryID: UUID?
    var spender: String
    /// For money coming in: income, refund or skip. nil for spending.
    var kind: MoneyInKind? = nil
    /// The merchant as Two Cents will show it (its merchant name, or tidied).
    var merchantName: String = ""
    /// A known merchant this raw name probably is, offered in the preview.
    var suggestedMerchant: String? = nil
    /// Set when you accept the suggestion: the raw name is linked on import.
    var linkToMerchant: String? = nil

    var id: String { transaction.id }
    var isMoneyIn: Bool { transaction.moneyIn != nil }
}

@MainActor
enum ImportMatcher {
    /// Apple Card category → words that commonly name the matching budget category.
    private static let categoryHints: [String: [String]] = [
        "grocery": ["grocer", "food"],
        "restaurants": ["dining", "restaurant", "eating out", "food"],
        "gas": ["gas", "fuel", "car"],
        "transportation": ["gas", "car", "transport"],
        "utilities": ["utilit", "bills", "household", "home"],
        "shopping": ["shopping", "household", "home"],
        "entertainment": ["fun", "entertainment"],
        "health": ["health", "medical"],
        "medical": ["health", "medical"],
        "travel": ["travel", "vacation"],
        "airlines": ["travel", "vacation"],
        "hotels": ["travel", "vacation"],
    ]

    /// Cardholder full name ("Jennifer Becker") → spender name used in the app, remembered
    /// per device. Defaults to the first name.
    static func spender(for purchasedBy: String?) -> String {
        guard let purchasedBy, !purchasedBy.isEmpty else { return AppConfig.spenderName.nilIfEmpty ?? "Someone" }
        if let saved = (AppConfig.sharedDefaults.dictionary(forKey: "cardholderNames") as? [String: String])?[purchasedBy] {
            return saved
        }
        return purchasedBy.split(separator: " ").first.map(String.init) ?? purchasedBy
    }

    static func rememberSpender(_ spender: String, for purchasedBy: String) {
        var map = (AppConfig.sharedDefaults.dictionary(forKey: "cardholderNames") as? [String: String]) ?? [:]
        map[purchasedBy] = spender
        AppConfig.sharedDefaults.set(map, forKey: "cardholderNames")
    }

    static func candidates(for transactions: [ImportedTransaction], in household: Household) -> [ImportCandidate] {
        let context = BudgetStore.context
        let categories = household.activeCategories

        // Existing expenses around the imported date range, for duplicate checks.
        let dates = transactions.map(\.date)
        var existing: [Expense] = []
        if let earliest = dates.min(), let latest = dates.max() {
            let request = Expense.request()
            request.predicate = NSPredicate(format: "household == %@ AND date >= %@ AND date <= %@", household,
                                            earliest.addingTimeInterval(-2 * 86_400) as NSDate,
                                            latest.addingTimeInterval(2 * 86_400) as NSDate)
            existing = (try? context.fetch(request)) ?? []
        }
        var importedIDs = Set(existing.compactMap(\.externalID))
        let incomeRequest = Income.request()
        incomeRequest.predicate = NSPredicate(format: "household == %@ AND externalID != nil", household)
        importedIDs.formUnion(((try? context.fetch(incomeRequest)) ?? []).compactMap(\.externalID))

        let knownMerchants = MerchantNames.merchants(in: household).map(\.name)
        return transactions.map { transaction in
            let status: ImportCandidate.Status
            if importedIDs.contains(transaction.id) {
                status = .alreadyImported
            } else if transaction.moneyIn == nil, existing.contains(where: { isLikelySame($0, transaction) }) {
                status = .possibleDuplicate
            } else {
                status = .new
            }
            let category = BudgetStore.suggestedCategory(forMerchant: transaction.merchant, in: household)
                ?? cardCategoryMatch(transaction.sourceCategory, in: household, categories: categories)
            let kind = transaction.moneyIn
            let suggestion = kind == nil && status == .new
                ? MerchantNames.suggestion(for: transaction.merchant, among: knownMerchants, in: household) : nil
            return ImportCandidate(transaction: transaction, status: status,
                                   include: status == .new && (kind?.isImported ?? true) && !transaction.isNotSpending,
                                   categoryID: category?.id, spender: spender(for: transaction.purchasedBy),
                                   kind: kind,
                                   merchantName: MerchantNames.displayName(for: transaction.merchant, in: household),
                                   suggestedMerchant: suggestion)
        }
    }

    private static func isLikelySame(_ expense: Expense, _ transaction: ImportedTransaction) -> Bool {
        guard expense.amountCents == transaction.amountCents,
              let date = expense.date, abs(date.timeIntervalSince(transaction.date)) <= 1.5 * 86_400 else { return false }
        let a = BudgetStore.merchantKey(expense.merchant ?? "")
        let b = BudgetStore.merchantKey(transaction.merchant)
        return a.isEmpty || b.isEmpty || a.contains(b) || b.contains(a) || a.prefix(4) == b.prefix(4)
    }

    /// Category for an Apple Card category: a remembered choice first, then a name match.
    private static func cardCategoryMatch(_ sourceCategory: String?, in household: Household,
                                          categories: [BudgetCategory]) -> BudgetCategory? {
        guard let source = sourceCategory?.lowercased(), source != "other" else { return nil }
        if let remembered = BudgetStore.suggestedCategory(forMerchant: "cardcategory " + source, in: household) {
            return remembered
        }
        let hints = categoryHints[source] ?? [source]
        for hint in hints {
            if let match = categories.first(where: { $0.displayName.lowercased().contains(hint) }) { return match }
        }
        return nil
    }

    /// Saves the chosen rows as expenses. Returns how many were added.
    /// Card name for a detected card label ("••1234" → "Chase Freedom"), remembered per device.
    static func cardName(for detected: String?) -> String {
        guard let detected, !detected.isEmpty else {
            return AppConfig.sharedDefaults.string(forKey: "lastImportCard") ?? ""
        }
        return (AppConfig.sharedDefaults.dictionary(forKey: "cardNames") as? [String: String])?[detected] ?? detected
    }

    static func rememberCardName(_ name: String, for detected: String?) {
        guard let detected, !detected.isEmpty else {
            AppConfig.sharedDefaults.set(name, forKey: "lastImportCard")
            return
        }
        var map = (AppConfig.sharedDefaults.dictionary(forKey: "cardNames") as? [String: String]) ?? [:]
        map[detected] = name
        AppConfig.sharedDefaults.set(map, forKey: "cardNames")
    }

    static func commit(_ candidates: [ImportCandidate], to household: Household,
                       cardNames: [String: String] = [:]) throws -> Int {
        let chosen = candidates.filter(\.include)
        let categoriesByID = Dictionary(uniqueKeysWithValues: household.activeCategories.compactMap { c in c.id.map { ($0, c) } })
        let fallback = BudgetStore.fallbackCategory(in: household)
        for candidate in chosen {
            let t = candidate.transaction
            if let kind = candidate.kind, !kind.isImported { continue }
            if candidate.kind == .income {
                try BudgetStore.addIncome(amountCents: t.amountCents, source: t.merchant, date: t.date,
                                          household: household, spender: candidate.spender,
                                          externalID: t.id, save: false)
                continue
            }
            if let name = candidate.linkToMerchant {
                try MerchantNames.rename([t.merchant], to: name, in: household, save: false)
            }
            let category = candidate.categoryID.flatMap { categoriesByID[$0] } ?? fallback
            // A refund is saved as a negative expense, so it gives back to its category.
            let amount = candidate.kind == .refund ? -t.amountCents : t.amountCents
            try BudgetStore.addExpense(amountCents: amount, category: category, merchant: t.merchant,
                                       note: nil, date: t.date, source: t.id.hasPrefix("fk:") ? .financeKit : .imported,
                                       household: household,
                                       spender: candidate.spender, externalID: t.id,
                                       card: (cardNames[t.card ?? ""] ?? t.card)?.nilIfEmpty, save: false)
            if let source = t.sourceCategory?.lowercased(), source != "other" {
                BudgetStore.learn(merchant: "cardcategory " + source, category: category, household: household)
            }
            if let purchasedBy = t.purchasedBy { rememberSpender(candidate.spender, for: purchasedBy) }
        }
        try BudgetStore.save()
        ImportHistory.record(chosen.filter { $0.kind?.isImported ?? true }.map(\.transaction.id))
        return chosen.filter { $0.kind?.isImported ?? true }.count
    }
}
