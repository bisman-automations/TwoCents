import Foundation

/// Amounts are stored as whole cents (Int64) so totals never drift from floating-point rounding.
enum Money {
    static var currencyCode: String { Locale.current.currency?.identifier ?? "USD" }

    static func format(_ cents: Int64, showCents: Bool = true) -> String {
        let value = Decimal(cents) / 100
        return value.formatted(
            .currency(code: currencyCode).precision(.fractionLength(showCents ? 2 : 0))
        )
    }

    /// Parses user input such as "$42.10", "42" or "1,204.5" into cents.
    static func cents(from text: String) -> Int64? {
        let locale = Locale.current
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let grouping = locale.groupingSeparator, !grouping.isEmpty {
            s = s.replacingOccurrences(of: grouping, with: "")
        }
        if let decimal = locale.decimalSeparator, decimal != "." {
            s = s.replacingOccurrences(of: decimal, with: ".")
        }
        s = s.filter { $0.isASCII && ($0.isNumber || $0 == ".") }
        guard let value = Decimal(string: s), value > 0 else { return nil }
        return cents(from: value)
    }

    static func cents(from value: Decimal) -> Int64 {
        var input = value * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &input, 0, .plain)
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    static func cents(from value: Double) -> Int64 {
        Int64((value * 100).rounded())
    }

    /// Plain editable text for a text field, e.g. 4210 -> "42.10".
    static func plain(_ cents: Int64) -> String {
        let value = Decimal(cents) / 100
        return value.formatted(.number.precision(.fractionLength(2)).grouping(.never))
    }
}
