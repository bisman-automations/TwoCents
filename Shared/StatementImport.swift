import Foundation
import CryptoKit
#if canImport(PDFKit)
import PDFKit
#endif

// Bank statements and transaction histories saved as PDF, for banks that don't offer a
// CSV export. The PDF's text is read on-device and parsed into the same transactions a
// CSV import produces, so the usual preview (Money In, card payments, duplicates) applies.

enum StatementText {
    /// Parses statement text: each transaction starts with a date, followed by its
    /// description and amount, either on one line or on the lines that follow.
    ///
    /// Amounts with a minus sign, in parentheses or marked "DR" are money out; "CR" or,
    /// when the statement marks money out with a sign, an unsigned amount is money in.
    static func parse(_ text: String, formatName: String = "PDF statement") throws -> ImportParseResult {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        struct Raw { var date: Date; var description: String; var amount: Amount }
        var raws: [Raw] = []
        var skipped = 0
        var index = 0
        while index < lines.count {
            guard let (date, rest) = leadingDate(lines[index]) else { index += 1; continue }
            // A printed timestamp in the page header ("12/8/26, 10:46 PM"), not a transaction.
            if rest.hasPrefix(",") || rest.range(of: #"^\d{1,2}:\d{2}"#, options: .regularExpression) != nil {
                index += 1
                continue
            }
            var description = rest
            // One line: "12/3/2026 GROCERY MART -$40.00 [balance]"
            if let (amount, before) = trailingAmount(description) {
                raws.append(Raw(date: date, description: before, amount: amount))
                index += 1
                continue
            }
            // Several lines: date, description line(s), amount.
            var next = index + 1
            var found: Amount?
            while next < lines.count, leadingDate(lines[next]) == nil {
                if let amount = Amount(lines[next]) { found = amount; next += 1; break }
                if let (amount, before) = trailingAmount(lines[next]) {
                    description += " " + before
                    found = amount
                    next += 1
                    break
                }
                description += " " + lines[next]
                next += 1
                if description.count > 300 { break }
            }
            if let found {
                raws.append(Raw(date: date, description: description, amount: found))
            } else {
                skipped += 1 // a date with no amount, such as a $0 service charge
            }
            index = next
        }
        guard !raws.isEmpty else { throw ImportError.noTransactionsInPDF }

        // Does this statement mark money out with a sign? Then unsigned amounts are money in.
        let usesSigns = raws.contains { $0.amount.marked == .debit }

        var seen: [String: Int] = [:]
        var transactions: [ImportedTransaction] = []
        for raw in raws {
            let isMoneyIn: Bool = switch raw.amount.marked {
            case .debit: false
            case .credit: true
            case .none: usesSigns
            }
            let description = raw.description.trimmingCharacters(in: .whitespaces)
            let cents = raw.amount.cents
            guard cents > 0 else { skipped += 1; continue }

            // Identical rows on the same day (two $250 transfers) stay separate.
            let key = "\(Int(raw.date.timeIntervalSince1970))|\(description)|\(cents)|\(isMoneyIn)"
            let occurrence = seen[key, default: 0]
            seen[key] = occurrence + 1
            let id = (isMoneyIn ? "pdfin:" : "pdf:") + digest("\(key)|\(occurrence)")

            let merchant = BankDescription.merchant(description)
            let isPending = BankDescription.isPending(description)
            let moneyIn: MoneyInKind? = isMoneyIn
                ? MoneyInKind.guess(description, isCardAccount: false)
                : nil
            transactions.append(ImportedTransaction(
                id: id, date: raw.date, merchant: merchant, details: description,
                amountCents: cents, sourceCategory: nil, type: nil, purchasedBy: nil,
                card: nil, moneyIn: moneyIn,
                isCardPayment: !isMoneyIn && MoneyInKind.looksLikeCardPayment(description),
                isTransfer: !isMoneyIn && BankDescription.isTransfer(description),
                isPending: isPending))
        }
        return ImportParseResult(transactions: transactions, skipped: skipped, formatName: formatName)
    }

    // MARK: Pieces

    struct Amount {
        enum Mark { case debit, credit }
        let cents: Int64
        let marked: Mark?

        /// "-$1,234.56", "- $12.00", "($5.00)", "45.10 CR", "$650.79", "1,000.00"
        init?(_ text: String) {
            var t = text.trimmingCharacters(in: .whitespaces).uppercased()
            var mark: Mark?
            if t.hasSuffix("CR") { mark = .credit; t = String(t.dropLast(2)) }
            else if t.hasSuffix("DR") { mark = .debit; t = String(t.dropLast(2)) }
            t = t.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("(") && t.hasSuffix(")") { mark = .debit; t = String(t.dropFirst().dropLast()) }
            if t.hasPrefix("-") || t.hasPrefix("−") { mark = .debit; t = String(t.dropFirst()) }
            t = t.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("+") { mark = .credit; t = String(t.dropFirst()) }
            if t.hasPrefix("$") { t = String(t.dropFirst()) }
            t = t.trimmingCharacters(in: .whitespaces)
            // Digits with optional thousands separators and exactly two decimals.
            guard t.range(of: #"^\d{1,3}(,\d{3})*\.\d{2}$|^\d+\.\d{2}$"#, options: .regularExpression) != nil,
                  let value = Decimal(string: t.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX"))
            else { return nil }
            cents = Money.cents(from: value)
            marked = mark
        }
    }

    private static let amountPattern = #"(?:\(\s*)?[-−+]?\s*\$?\s*(?:\d{1,3}(?:,\d{3})+|\d+)\.\d{2}\)?(?:\s*(?:CR|DR))?"#

    /// "GROCERY MART -$40.00 1,234.56" → (-$40.00, "GROCERY MART"). With two amounts at the
    /// end, the first is the transaction and the second the running balance.
    static func trailingAmount(_ line: String) -> (Amount, String)? {
        guard let regex = try? NSRegularExpression(pattern: "(\(amountPattern))(?:\\s+(\(amountPattern)))?\\s*$",
                                                   options: [.caseInsensitive]),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let first = Range(match.range(at: 1), in: line),
              let amount = Amount(String(line[first]))
        else { return nil }
        let before = line[..<first.lowerBound].trimmingCharacters(in: .whitespaces)
        guard !before.isEmpty else { return nil }
        return (amount, before)
    }

    /// "12/3/2026 …", "12/03/26 …", "2026-12-03 …" → (date, rest of the line)
    static func leadingDate(_ line: String) -> (Date, String)? {
        let patterns = [
            #"^(\d{1,2})/(\d{1,2})/(\d{4}|\d{2})\b"#,
            #"^(\d{4})-(\d{2})-(\d{2})\b"#,
        ]
        for (n, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let m = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
            func part(_ i: Int) -> Int { Int(line[Range(m.range(at: i), in: line)!]) ?? 0 }
            var components = DateComponents()
            if n == 0 {
                components.month = part(1); components.day = part(2)
                let y = part(3); components.year = y < 100 ? 2000 + y : y
            } else {
                components.year = part(1); components.month = part(2); components.day = part(3)
            }
            components.hour = 12
            guard (1...12).contains(components.month ?? 0), (1...31).contains(components.day ?? 0),
                  let date = Calendar.current.date(from: components) else { return nil }
            let rest = line[Range(m.range, in: line)!.upperBound...].trimmingCharacters(in: .whitespaces)
            return (date, rest)
        }
        return nil
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

/// Reading bank descriptions like "DBT CRD 2246 71809204 VENMO JANE DOE NEW YORK NY C#8890".
enum BankDescription {
    /// Money moved between your own accounts or to investments: not spending.
    static func isTransfer(_ text: String) -> Bool {
        let t = text.lowercased()
        if t.range(of: #"transfer (from|to) x?\d{3,}"#, options: .regularExpression) != nil { return true }
        return ["internal transfer", "online transfer", "xfer", "moneyline", "phone/in-person transfer",
                "transfer to sav", "transfer to chk", "transfer to checking", "transfer to savings"]
            .contains { t.contains($0) }
    }

    /// Not posted yet: the amount or description can change when it posts.
    static func isPending(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.hasPrefix("pre ") || t.hasPrefix("pending") || t.contains(" pending ")
    }

    /// A readable merchant from a bank description.
    static func merchant(_ text: String) -> String {
        var t = text
        // Leading card/ACH codes: "DBT CRD 2246 71809204 ", "POS ", "PRE ", "WEB PYMT "
        let prefixes = #"^(?:(?:PRE|DBT CRD|DEBIT CARD|DBT|POS|SALE|PURCHASE|CHECKCARD|ACH|WEB PYMT|EPAY|BILL PAID-?)\s+)+(?:\d+\s+)*"#
        t = t.replacingOccurrences(of: prefixes, with: "", options: [.regularExpression, .caseInsensitive])
        // Trailing card number and state: " NY C#8890", " C#8890"
        t = t.replacingOccurrences(of: #"\s+C#\d+$"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+\\WEB$"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+PPD\b.*$"#, with: "", options: .regularExpression)
        let cleaned = TransactionImporter.cleanMerchant(t.trimmingCharacters(in: .whitespaces))
        return cleaned.isEmpty ? text.capitalized : cleaned
    }
}

#if canImport(PDFKit)
enum StatementPDF {
    /// Reads a PDF statement's text and parses its transactions.
    static func parse(_ data: Data) throws -> ImportParseResult {
        guard let document = PDFDocument(data: data), document.pageCount > 0 else {
            throw ImportError.noTransactionsInPDF
        }
        var text = ""
        var columns: (debit: CGFloat, credit: CGFloat)?
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            text += markColumns(on: page, columns: &columns) + "\n"
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ImportError.scannedPDF
        }
        return try StatementText.parse(text)
    }

    /// For statements that print money in and out in separate Debit and Credit columns
    /// without signs: marks each unsigned amount "CR" or "DR" by which column it sits in.
    private static func markColumns(on page: PDFPage, columns: inout (debit: CGFloat, credit: CGFloat)?) -> String {
        guard let pageText = page.string else { return "" }
        let ns = pageText as NSString
        // The column headings sit side by side on one line. Pages without headings reuse
        // the previous page's columns.
        func headings(_ names: [String]) -> [CGRect] {
            names.flatMap { name -> [CGRect] in
                var found: [CGRect] = []
                var search = NSRange(location: 0, length: ns.length)
                while true {
                    let range = ns.range(of: name, options: [], range: search)
                    guard range.location != NSNotFound else { break }
                    if let selection = page.selection(for: range) { found.append(selection.bounds(for: page)) }
                    let next = range.location + range.length
                    search = NSRange(location: next, length: ns.length - next)
                }
                return found
            }
        }
        let debits = headings(["DEBITS", "DEBIT", "WITHDRAWALS", "WITHDRAWAL", "MONEY OUT"])
        let credits = headings(["CREDITS", "CREDIT", "DEPOSITS", "DEPOSIT", "MONEY IN"])
        outer: for d in debits {
            for c in credits where abs(d.midY - c.midY) < 3 && abs(d.midX - c.midX) > 20 {
                columns = (d.midX, c.midX)
                break outer
            }
        }
        guard let (debitX, creditX) = columns,
              let regex = try? NSRegularExpression(pattern: #"(?<![\w.,-])\$?(?:\d{1,3}(?:,\d{3})+|\d+)\.\d{2}(?![\w.])"#)
        else { return pageText }

        var marked = pageText
        // Replace from the end so earlier ranges stay valid.
        for match in regex.matches(in: pageText, range: NSRange(location: 0, length: ns.length)).reversed() {
            // Skip amounts that already carry a sign or a CR/DR mark.
            if match.range.location > 0 {
                let before = ns.substring(with: NSRange(location: max(0, match.range.location - 2), length: min(2, match.range.location)))
                if before.contains("-") || before.contains("(") || before.contains("−") { continue }
            }
            guard let selection = page.selection(for: match.range),
                  let range = Range(match.range, in: marked) else { continue }
            let x = selection.bounds(for: page).midX
            let mark = abs(x - creditX) < abs(x - debitX) ? " CR" : " DR"
            marked.replaceSubrange(range, with: String(marked[range]) + mark)
        }
        return marked
    }
}
#endif
