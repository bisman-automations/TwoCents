import SwiftUI

/// Tap the month label (iPhone toolbar, Mac header): pick a year, then a month. Future months are disabled.
struct MonthJumpGrid: View {
    @Binding var month: Date
    let onDone: () -> Void
    @State private var year: Int

    private let calendar = Calendar.current
    private var thisYear: Int { calendar.component(.year, from: .now) }
    private var thisMonth: Int { calendar.component(.month, from: .now) }
    private let earliestYear = 2000

    init(month: Binding<Date>, onDone: @escaping () -> Void) {
        _month = month
        self.onDone = onDone
        _year = State(initialValue: Calendar.current.component(.year, from: month.wrappedValue))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button { year -= 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(year <= earliestYear)
                    .accessibilityLabel("Previous year")
                Spacer()
                Menu {
                    Picker("Year", selection: $year) {
                        ForEach((earliestYear...thisYear).reversed(), id: \.self) { Text(String($0)).tag($0) }
                    }
                } label: {
                    Text(String(year)).font(.headline).monospacedDigit()
                }
                Spacer()
                Button { year += 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(year >= thisYear)
                    .accessibilityLabel("Next year")
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(1...12, id: \.self) { m in
                    let selected = m == calendar.component(.month, from: month)
                        && year == calendar.component(.year, from: month)
                    let future = year > thisYear || (year == thisYear && m > thisMonth)
                    Button { pick(m) } label: {
                        Text(calendar.shortMonthSymbols[m - 1])
                            .font(.subheadline.weight(selected ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(selected ? Color.accentColor : Color.secondary.opacity(0.12),
                                        in: .rect(cornerRadius: 8))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(future)
                    .opacity(future ? 0.35 : 1)
                    .accessibilityLabel("\(calendar.monthSymbols[m - 1]) \(year)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            Button("This Month") {
                month = .now
                onDone()
            }
            .font(.subheadline)
            .disabled(calendar.isDate(month, equalTo: .now, toGranularity: .month))
        }
        .padding()
        .frame(width: 280)
    }

    private func pick(_ m: Int) {
        if let date = calendar.date(from: DateComponents(year: year, month: m, day: 1)) {
            month = date
        }
        onDone()
    }
}
