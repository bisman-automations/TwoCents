import XCTest
@testable import Two_Cents

/// Checks the CSV importer against a made-up Apple Card export
/// (Tests/Fixtures/apple-card-sample.csv) and a typical bank export.
final class TransactionImportTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "csv"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testParsesQuotedFieldsWithCommasAndQuotes() {
        let rows = CSV.parse("a,\"b, with comma\",\"say \"\"hi\"\"\"\r\n1,2,3\n")
        XCTAssertEqual(rows, [["a", "b, with comma", "say \"hi\""], ["1", "2", "3"]])
    }

    func testAppleCardExport() throws {
        let result = try TransactionImporter.parse(try fixture("apple-card-sample"))
        XCTAssertEqual(result.formatName, "Apple Card")
        let purchases = result.transactions.filter { $0.moneyIn == nil }
        XCTAssertEqual(purchases.count, 5)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(result.transactions.first { $0.type == "Payment" }?.moneyIn, .cardPayment,
                       "A card payment isn't income")
        let credit = try XCTUnwrap(result.transactions.first { $0.type == "Credit" })
        XCTAssertEqual(credit.moneyIn, .refund, "A return defaults to a refund")
        XCTAssertEqual(credit.amountCents, 1_200)
        XCTAssertTrue(credit.id.hasPrefix("csvin:"))
        XCTAssertEqual(purchases.first?.card, "Apple Card")

        let electronics = try XCTUnwrap(result.transactions.first { $0.merchant == "Electronics Store" })
        XCTAssertEqual(electronics.amountCents, 167_679, "Thousands separator handled")
        XCTAssertEqual(electronics.purchasedBy, "Alex Sample")
        XCTAssertEqual(electronics.sourceCategory, "Other")
        XCTAssertEqual(Calendar.current.dateComponents([.year, .month, .day], from: electronics.date),
                       DateComponents(year: 2026, month: 12, day: 2))

        let gear = try XCTUnwrap(result.transactions.first { $0.merchant == "Outdoor Gear Co" })
        XCTAssertTrue(gear.details.contains("\"WINTER\" SALE"), "Quoted description kept intact")
        XCTAssertTrue(purchases.allSatisfy { $0.id.hasPrefix("csv:") })
        XCTAssertEqual(Set(result.transactions.map(\.id)).count, 7, "IDs are unique")
    }

    func testImportIDsAreStable() throws {
        let text = try fixture("apple-card-sample")
        XCTAssertEqual(try TransactionImporter.parse(text).transactions.map(\.id),
                       try TransactionImporter.parse(text).transactions.map(\.id))
    }

    func testBankExportWhereNegativeMeansSpent() throws {
        let csv = """
        Date,Description,Amount
        2026-12-01,COFFEE SHOP #12 ANYTOWN,-4.50
        2026-12-02,PAYROLL DEPOSIT,2500.00
        2026-12-03,HARDWARE STORE 555 MAIN,-61.20
        """
        let result = try TransactionImporter.parse(csv)
        let spending = result.transactions.filter { $0.moneyIn == nil }
        XCTAssertEqual(spending.map(\.amountCents).sorted(), [450, 6120])
        XCTAssertEqual(result.transactions.first { $0.amountCents == 250_000 }?.moneyIn, .income,
                       "A payroll deposit defaults to income")
        XCTAssertEqual(spending.first { $0.amountCents == 450 }?.merchant, "Coffee Shop")
    }

    func testDebitColumn() throws {
        let csv = """
        Posted Date,Payee,Debit,Credit
        12/01/2026,Grocery Mart,25.10,
        12/02/2026,Refund,,10.00
        """
        let result = try TransactionImporter.parse(csv)
        XCTAssertEqual(result.transactions.filter { $0.moneyIn == nil }.map(\.amountCents), [2510])
        XCTAssertEqual(result.transactions.first { $0.moneyIn != nil }?.moneyIn, .refund)
    }

    func testBankPaymentToCardIsLeftOut() throws {
        let csv = """
        Date,Description,Amount
        2026-12-01,CHASE CREDIT CRD AUTOPAY,-850.00
        2026-12-02,GROCERY MART,-40.00
        """
        let result = try TransactionImporter.parse(csv)
        XCTAssertEqual(result.transactions.first { $0.amountCents == 85_000 }?.isCardPayment, true)
        XCTAssertEqual(result.transactions.first { $0.amountCents == 4_000 }?.isCardPayment, false)
    }

    func testMoneyInGuesses() {
        XCTAssertEqual(MoneyInKind.guess("Payment Thank You", isCardAccount: true), .cardPayment)
        XCTAssertFalse(MoneyInKind.cardPayment.isImported)
        XCTAssertEqual(MoneyInKind.guess("Daily Cash", isCardAccount: true), .skip)
        XCTAssertEqual(MoneyInKind.guess("Online Transfer to Savings", isCardAccount: false), .skip)
        XCTAssertEqual(MoneyInKind.guess("ACME CORP PAYROLL", isCardAccount: false), .income)
        XCTAssertEqual(MoneyInKind.guess("AMAZON MKTPLACE", isCardAccount: true), .refund)
        XCTAssertEqual(MoneyInKind.guess("VENMO CASHOUT", isCardAccount: false), .income)
    }

    func testMissingColumnsExplainWhatsNeeded() {
        XCTAssertThrowsError(try TransactionImporter.parse("Foo,Bar\n1,2")) { error in
            XCTAssertTrue(error.localizedDescription.contains("Date"))
        }
    }

    func testAmounts() {
        XCTAssertEqual(TransactionImporter.parseAmount("$1,234.56"), 123_456)
        XCTAssertEqual(TransactionImporter.parseAmount("(12.00)"), -1_200)
        XCTAssertEqual(TransactionImporter.parseAmount("-0.99"), -99)
        XCTAssertNil(TransactionImporter.parseAmount("n/a"))
    }
}
