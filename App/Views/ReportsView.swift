import SwiftUI
import Charts
import CoreData

/// A year of spending: a month-by-month chart, totals by category, month-over-month
/// change, the year's giving, and CSV / PDF export.
struct ReportsView: View {
    let household: Household
    @State private var year = Calendar.current.component(.year, from: .now)

    var body: some View {
        YearReport(household: household, year: year)
            .id(year)
            .navigationTitle("Reports")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 12) {
                        Button { year -= 1 } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("Previous year")
                        Text(String(year)).font(.headline).monospacedDigit()
                        Button { year += 1 } label: { Image(systemName: "chevron.right") }
                            .accessibilityLabel("Next year")
                            .disabled(year >= Calendar.current.component(.year, from: .now))
                    }
                }
            }
    }
}

@MainActor
struct ReportData {
    struct MonthTotal: Identifiable {
        let month: Date
        let spent: Int64
        let income: Int64
        var id: Date { month }
    }
    struct CategoryTotal: Identifiable {
        let id: String
        let name: String
        let emoji: String
        let total: Int64
        let thisMonth: Int64
        let lastMonth: Int64
        let isGiving: Bool
    }

    let year: Int
    let months: [MonthTotal]
    let categories: [CategoryTotal]
    let expenses: [Expense]
    let givingTotal: Int64
    /// Year totals by card, biggest first. Expenses without a card are left out.
    let byCard: [(card: String, total: Int64)]

    var totalSpent: Int64 { months.reduce(0) { $0 + $1.spent } }
    var totalIncome: Int64 { months.reduce(0) { $0 + $1.income } }
    var averageMonth: Int64 {
        let active = months.filter { $0.spent > 0 }.count
        return active == 0 ? 0 : totalSpent / Int64(active)
    }

    init(year: Int, expenses: [Expense], incomes: [Income], calendar: Calendar = .current, now: Date = .now) {
        self.year = year
        self.expenses = expenses
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? now
        var spentByMonth: [Date: Int64] = [:]
        var incomeByMonth: [Date: Int64] = [:]
        for expense in expenses {
            guard let date = expense.date else { continue }
            spentByMonth[BudgetStore.monthInterval(for: date, calendar: calendar).start, default: 0] += expense.amountCents
        }
        for income in incomes {
            guard let date = income.date else { continue }
            incomeByMonth[BudgetStore.monthInterval(for: date, calendar: calendar).start, default: 0] += income.amountCents
        }
        months = (0..<12).compactMap { offset in
            guard let month = calendar.date(byAdding: .month, value: offset, to: start) else { return nil }
            return MonthTotal(month: month, spent: spentByMonth[month] ?? 0, income: incomeByMonth[month] ?? 0)
        }

        // "This month" is the current month for this year, or December for past years.
        let reference = calendar.component(.year, from: now) == year
            ? BudgetStore.monthInterval(for: now, calendar: calendar).start
            : calendar.date(byAdding: .month, value: 11, to: start) ?? start
        let previous = calendar.date(byAdding: .month, value: -1, to: reference) ?? reference

        struct Bucket { var name: String; var emoji: String; var total: Int64 = 0; var this: Int64 = 0; var last: Int64 = 0; var giving = false }
        var buckets: [String: Bucket] = [:]
        var giving: Int64 = 0
        for expense in expenses {
            let key = expense.category?.id?.uuidString ?? "uncategorized"
            var bucket = buckets[key] ?? Bucket(name: expense.category?.displayName ?? "Uncategorized",
                                                emoji: expense.category?.displayEmoji ?? "❔",
                                                giving: expense.category?.isGiving ?? false)
            bucket.total += expense.amountCents
            if let date = expense.date {
                let month = BudgetStore.monthInterval(for: date, calendar: calendar).start
                if month == reference { bucket.this += expense.amountCents }
                if month == previous { bucket.last += expense.amountCents }
            }
            if bucket.giving { giving += expense.amountCents }
            buckets[key] = bucket
        }
        categories = buckets.map { key, b in
            CategoryTotal(id: key, name: b.name, emoji: b.emoji, total: b.total,
                          thisMonth: b.this, lastMonth: b.last, isGiving: b.giving)
        }
        .sorted { $0.total > $1.total }
        givingTotal = giving
        byCard = Dictionary(grouping: expenses.filter { $0.paymentCard != nil }, by: { $0.paymentCard! })
            .map { (card: $0.key, total: $0.value.reduce(0) { $0 + $1.amountCents }) }
            .sorted { $0.total > $1.total }
    }

    // MARK: Export

    func csv() -> String {
        func field(_ value: String) -> String {
            value.contains(where: { ",\"\n".contains($0) }) ? "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\"" : value
        }
        let dateFormat = Date.ISO8601FormatStyle().year().month().day()
        var lines = ["Date,Merchant,Category,Amount,Person,Card,Tags,Note"]
        for e in expenses.sorted(by: { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }) {
            lines.append([
                e.date.map { $0.formatted(dateFormat) } ?? "",
                field(e.merchantName ?? ""),
                field(e.category?.displayName ?? "Uncategorized"),
                Money.plain(e.amountCents),
                field(e.spenderName ?? ""),
                field(e.paymentCard ?? ""),
                field(e.tagList.joined(separator: " ")),
                field(e.note ?? ""),
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func writeCSV(householdName: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(householdName) \(year) Expenses.csv".replacingOccurrences(of: "/", with: "-"))
        try csv().write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @MainActor
    func writePDF(householdName: String) -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(householdName) \(year) Report.pdf".replacingOccurrences(of: "/", with: "-"))
        let renderer = ImageRenderer(content: PrintableReport(data: self, householdName: householdName))
        renderer.proposedSize = ProposedViewSize(width: 612, height: nil) // US Letter width in points
        var ok = false
        renderer.render { size, draw in
            var box = CGRect(x: 0, y: 0, width: 612, height: max(size.height, 792))
            guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            context.beginPDFPage(nil)
            context.translateBy(x: 0, y: box.height - size.height)
            draw(context)
            context.endPDFPage()
            context.closePDF()
            ok = true
        }
        return ok ? url : nil
    }
}

private struct YearReport: View {
    let household: Household
    let year: Int
    @FetchRequest private var expenses: FetchedResults<Expense>
    @FetchRequest private var incomes: FetchedResults<Income>
    @State private var csvURL: URL?
    @State private var pdfURL: URL?

    init(household: Household, year: Int) {
        self.household = household
        self.year = year
        let calendar = Calendar.current
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? .now
        let end = calendar.date(byAdding: .year, value: 1, to: start) ?? .now
        _expenses = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "date", ascending: true)],
                                 predicate: NSPredicate(format: "household == %@ AND excludeFromBudget == NO AND date >= %@ AND date < %@",
                                                        household, start as NSDate, end as NSDate))
        _incomes = FetchRequest(sortDescriptors: [],
                                predicate: NSPredicate(format: "household == %@ AND date >= %@ AND date < %@",
                                                       household, start as NSDate, end as NSDate))
    }

    var body: some View {
        let data = ReportData(year: year, expenses: Array(expenses), incomes: Array(incomes))
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading) {
                            Text("Spent in \(String(year))").font(.subheadline).foregroundStyle(.secondary)
                            Text(Money.format(data.totalSpent, showCents: false))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text("Monthly average").font(.caption).foregroundStyle(.secondary)
                            Text(Money.format(data.averageMonth, showCents: false)).font(.headline).monospacedDigit()
                        }
                    }
                    MonthChart(data: data).frame(height: 200)
                }
                .padding(.vertical, 6)
            }

            if data.givingTotal > 0 {
                Section {
                    LabeledContent {
                        Text(Money.format(data.givingTotal)).monospacedDigit()
                    } label: {
                        Label("Given in \(String(year))", systemImage: "heart.fill").foregroundStyle(.pink)
                    }
                    if data.totalIncome > 0 {
                        Text("\((Double(data.givingTotal) / Double(data.totalIncome) * 100).formatted(.number.precision(.fractionLength(1))))% of logged income")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Spending in categories marked Giving. Keep your receipts for tax time.")
                }
            }

            Section {
                if data.categories.isEmpty {
                    Text("No spending in \(String(year)).").foregroundStyle(.secondary)
                }
                ForEach(data.categories) { row in
                    HStack {
                        Text(row.emoji)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                            ChangeText(this: row.thisMonth, last: row.lastMonth)
                        }
                        Spacer()
                        Text(Money.format(row.total, showCents: false)).monospacedDigit()
                    }
                }
            } header: {
                Text("By Category")
            } footer: {
                Text("Arrows compare \(changeMonthName) with the month before.")
            }

            if !data.byCard.isEmpty {
                Section("By Card") {
                    ForEach(data.byCard, id: \.card) { row in
                        LabeledContent {
                            Text(Money.format(row.total, showCents: false)).monospacedDigit()
                        } label: {
                            Label(row.card, systemImage: "creditcard")
                        }
                    }
                }
            }

            Section("Export") {
                if let csvURL {
                    ShareLink(item: csvURL) { Label("Expenses (CSV)", systemImage: "tablecells") }
                }
                if let pdfURL {
                    ShareLink(item: pdfURL) { Label("Year Summary (PDF)", systemImage: "doc.richtext") }
                }
            }
        }
        .readableContentWidth(820)
        .task(id: expenses.count) {
            csvURL = try? data.writeCSV(householdName: household.displayName)
            pdfURL = data.writePDF(householdName: household.displayName)
        }
    }

    private var changeMonthName: String {
        Calendar.current.component(.year, from: .now) == year ? "this month" : "December"
    }
}

private struct ChangeText: View {
    let this: Int64
    let last: Int64

    var body: some View {
        if last == 0 && this == 0 {
            EmptyView()
        } else if last == 0 {
            Text("\(Money.format(this, showCents: false)) this month, new").font(.caption).foregroundStyle(.secondary)
        } else {
            let change = Double(this - last) / Double(last)
            HStack(spacing: 2) {
                Image(systemName: change > 0 ? "arrow.up.right" : "arrow.down.right")
                Text("\(abs(change).formatted(.percent.precision(.fractionLength(0)))) vs last month")
            }
            .font(.caption)
            .foregroundStyle(change > 0.1 ? Color.orange : Color.secondary)
        }
    }
}

private struct MonthChart: View {
    let data: ReportData

    var body: some View {
        Chart {
            ForEach(data.months) { month in
                BarMark(x: .value("Month", month.month, unit: .month),
                        y: .value("Spent", Double(month.spent) / 100))
                    .foregroundStyle(Color.accentColor)
            }
            if data.totalIncome > 0 {
                ForEach(data.months) { month in
                    LineMark(x: .value("Month", month.month, unit: .month),
                             y: .value("Income", Double(month.income) / 100))
                        .foregroundStyle(.green)
                        .interpolationMethod(.monotone)
                        .symbol(.circle)
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisValueLabel(format: .dateTime.month(.narrow))
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(Money.format(Money.cents(from: v), showCents: false)) }
                }
            }
        }
        .accessibilityLabel("Spending by month\(data.totalIncome > 0 ? " with income" : "")")
    }
}

/// The page rendered into the PDF export.
private struct PrintableReport: View {
    let data: ReportData
    let householdName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(householdName) · \(String(data.year))").font(.title.bold())
            HStack(spacing: 32) {
                stat("Spent", data.totalSpent)
                stat("Monthly average", data.averageMonth)
                if data.totalIncome > 0 { stat("Income", data.totalIncome) }
                if data.givingTotal > 0 { stat("Given", data.givingTotal) }
            }
            MonthChart(data: data).frame(height: 220)
            Text("By category").font(.headline)
            ForEach(data.categories) { row in
                HStack {
                    Text("\(row.emoji) \(row.name)")
                    Spacer()
                    Text(Money.format(row.total)).monospacedDigit()
                }
                .font(.callout)
                Divider()
            }
            Text("Made with Two Cents").font(.caption).foregroundStyle(.secondary)
        }
        .padding(40)
        .frame(width: 612, alignment: .leading)
        .foregroundStyle(.black)
        .background(.white)
        .environment(\.colorScheme, .light)
    }

    private func stat(_ title: String, _ cents: Int64) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.caption).foregroundStyle(.gray)
            Text(Money.format(cents, showCents: false)).font(.title3.bold())
        }
    }
}
