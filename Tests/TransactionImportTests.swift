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

/// PDF statements, tested on their extracted text. The sample is made up, laid out like a
/// real bank's transaction history (date, description and signed amount on separate lines).
final class StatementImportTests: XCTestCase {
    private let sample = """
    12/8/26, 10:46 PM
    Transaction history - All activity · Sample Bank
    Page 1 of 2
    DATE
    DESCRIPTION
    DEBITS
    CREDITS
    12/8/2026
    PRE APPLE CASH BALANCE ADD LOC
    -$17.15
    12/4/2026
    BANK XFER APPLE CASH \\WEB
    $650.79
    12/3/2026
    TRANSFER FROM X1111 TO X2222 DECEMBER
    -$250.00
    12/3/2026
    TRANSFER FROM X1111 TO X2222 DECEMBER
    -$250.00
    12/3/2026
    TRANSFER FROM X1111 TO X2222 DECEMBER
    $250.00
    12/2/2026
    INS PAYMNT SAMPLE HEALTH PPD DOE JANE
    $312.50
    12/1/2026
    PAYROLL SAMPLECO PAYROLL PPD JOHN DOE
    $2,100.00
    11/30/2026
    PAYMENT APPLECARD GSBANK \\WEB
    -$1,450.00
    11/27/2026
    DBT CRD 1234 5678 GROCERY MART BISMARCK ND C#0000
    -$85.40
    11/27/2026
    LOAN SAMPLE MORTGAGE
    -$1,240.00
    11/16/2026
    SERVICE CHARGE
    11/16/2026
    INTEREST DEPOSIT
    $0.42
    Totals
    Transactions: 11
    - $3,292.55
    $3,313.71
    """

    func testReadsEveryTransaction() throws {
        let result = try StatementText.parse(sample)
        XCTAssertEqual(result.transactions.count, 11)
        XCTAssertEqual(result.skipped, 1, "The $0 service charge has no amount")
        XCTAssertEqual(Set(result.transactions.map(\.id)).count, 11, "Identical transfers stay separate")
    }

    func testSortsMoneyInAndOut() throws {
        let t = try StatementText.parse(sample).transactions
        func row(_ text: String) -> ImportedTransaction? { t.first { $0.details.contains(text) } }

        let grocery = try XCTUnwrap(row("GROCERY MART"))
        XCTAssertNil(grocery.moneyIn)
        XCTAssertEqual(grocery.amountCents, 8_540)
        XCTAssertEqual(grocery.merchant, "Grocery Mart Bismarck")
        XCTAssertFalse(grocery.isNotSpending)

        XCTAssertTrue(try XCTUnwrap(row("PAYMENT APPLECARD")).isCardPayment)
        XCTAssertTrue(try XCTUnwrap(t.first { $0.details.contains("TRANSFER") && $0.moneyIn == nil }).isTransfer)
        XCTAssertTrue(try XCTUnwrap(row("PRE APPLE CASH")).isPending)
        XCTAssertNil(try XCTUnwrap(row("LOAN SAMPLE MORTGAGE")).moneyIn, "A mortgage payment is spending")

        XCTAssertEqual(row("PAYROLL")?.moneyIn, .income)
        XCTAssertEqual(row("PAYROLL")?.amountCents, 210_000)
        XCTAssertEqual(row("INS PAYMNT")?.moneyIn, .refund, "An insurance claim gives money back")
        XCTAssertEqual(row("BANK XFER")?.moneyIn, .skip)
        XCTAssertEqual(t.first { $0.details.contains("TRANSFER FROM") && $0.moneyIn != nil }?.moneyIn, .skip)
        XCTAssertEqual(row("INTEREST")?.moneyIn, .income)
    }

    func testOneLineRowsWithBalanceAndMarks() throws {
        let text = """
        Date Description Withdrawals Deposits Balance
        01/05/26 COFFEE SHOP 4.50 DR 995.50
        01/06/26 PAYROLL ACME 1,200.00 CR 2,195.50
        2026-01-07 RENT (1,000.00) 1,195.50
        01/08/26 ELECTRIC CO 2100.00 DR 9,095.50
        """
        let t = try StatementText.parse(text).transactions
        XCTAssertEqual(t.map(\.amountCents), [450, 120_000, 100_000, 210_000])
        XCTAssertEqual(t[3].merchant, "Electric Co")
        XCTAssertNil(t[0].moneyIn)
        XCTAssertEqual(t[1].moneyIn, .income)
        XCTAssertNil(t[2].moneyIn)
    }

    func testNoTransactions() {
        XCTAssertThrowsError(try StatementText.parse("Just a letter\nwith no transactions"))
    }
}
