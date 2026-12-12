import CoreData
import Foundation
import UserNotifications

/// Local notifications: when your spouse logs something, when a category reaches 80% or
/// goes over, and at the end of the month. Only the main app sends them.
@MainActor
enum BudgetNotifier {
    enum Kind: String, CaseIterable, Identifiable {
        case spouseLogged, categoryAlerts, monthSummary
        var id: String { rawValue }

        var title: String {
            switch self {
            case .spouseLogged: "When your spouse logs an expense"
            case .categoryAlerts: "When a category reaches 80% or goes over"
            case .monthSummary: "End-of-month reminder"
            }
        }
    }

    private static var defaults: UserDefaults { AppConfig.sharedDefaults }
    /// The iPhone app and the Mac app send notifications; extensions and the watch don't
    /// (the watch shows the iPhone's notifications).
    private static var isMainApp: Bool {
        ["app", "mac"].contains(AppConfig.processAuthor) && !ScreenshotMode.isActive
    }

    static func isEnabled(_ kind: Kind) -> Bool {
        defaults.object(forKey: "notify.\(kind.rawValue)") as? Bool ?? true
    }

    static func setEnabled(_ kind: Kind, _ enabled: Bool) {
        defaults.set(enabled, forKey: "notify.\(kind.rawValue)")
        if kind == .monthSummary { scheduleMonthSummary() }
    }

    /// Asks once, the first time there's a budget to notify about.
    static func requestAuthorizationIfNeeded() async {
        guard isMainApp, !defaults.bool(forKey: "notify.asked") else { return }
        defaults.set(true, forKey: "notify.asked")
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        scheduleMonthSummary()
    }

    // MARK: Spouse logged

    /// Called with expenses that just arrived from iCloud.
    static func expensesArrived(_ objectIDs: [NSManagedObjectID]) {
        guard isMainApp, isEnabled(.spouseLogged), !objectIDs.isEmpty else { return }
        let me = AppConfig.spenderName
        let recent = Date.now.addingTimeInterval(-6 * 3600)
        let expenses = objectIDs
            .compactMap { try? BudgetStore.context.existingObject(with: $0) as? Expense }
            .filter { ($0.spenderName ?? "") != me && ($0.createdAt ?? .distantPast) > recent }
            .filter { $0.expenseSource != .recurring }
        // A big batch is a first sync or an import, not something to announce row by row.
        guard !expenses.isEmpty, expenses.count <= 25 else { return }

        if expenses.count <= 3 {
            for expense in expenses {
                let who = expense.spenderName ?? "Your spouse"
                var body = expense.category?.displayName ?? "Expense"
                if let category = expense.category, category.monthlyLimitCents > 0 {
                    let left = BudgetStore.remaining(in: category)
                    body += left >= 0 ? " · \(Money.format(left, showCents: false)) left" : " · \(Money.format(-left, showCents: false)) over"
                }
                send(id: "expense-\(expense.id?.uuidString ?? UUID().uuidString)",
                     title: "\(who) logged \(Money.format(expense.amountCents)) at \(expense.title)",
                     body: body)
            }
        } else {
            let who = Set(expenses.compactMap(\.spenderName)).sorted().joined(separator: " & ")
            let total = expenses.reduce(0) { $0 + $1.amountCents }
            send(id: "expenses-\(UUID().uuidString)",
                 title: "\(who.isEmpty ? "Your spouse" : who) added \(expenses.count) expenses",
                 body: "\(Money.format(total)) in total. Open Two Cents to see them.")
        }
    }

    // MARK: Category alerts

    static func checkCategoryAlerts() {
        guard isMainApp, isEnabled(.categoryAlerts), let household = BudgetStore.currentHousehold() else { return }
        let summary = BudgetStore.summary(for: household)
        let monthKey = summary.month.formatted(.iso8601.year().month())
        for row in summary.categories where row.availableCents > 0 {
            let level: Int? = row.spentCents > row.availableCents ? 100
                : Double(row.spentCents) >= Double(row.availableCents) * 0.8 ? 80 : nil
            guard let level else { continue }
            let key = "alerted.\(row.id.uuidString).\(monthKey).\(level)"
            guard !defaults.bool(forKey: key) else { continue }
            defaults.set(true, forKey: key)
            if level == 100 {
                send(id: key, title: "\(row.emoji) \(row.name) is over budget",
                     body: "\(Money.format(-row.remainingCents, showCents: false)) over this month.")
            } else if !defaults.bool(forKey: "alerted.\(row.id.uuidString).\(monthKey).100") {
                let percent = Int((Double(row.spentCents) / Double(row.availableCents) * 100).rounded())
                send(id: key, title: "\(row.emoji) \(row.name) is at \(percent)%",
                     body: "\(Money.format(row.remainingCents, showCents: false)) left of \(Money.format(row.availableCents, showCents: false)) this month.")
            }
        }
    }

    // MARK: Month summary

    /// Schedules a reminder for 7 PM on the last day of the month.
    static func scheduleMonthSummary() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["month-summary"])
        guard isMainApp, isEnabled(.monthSummary) else { return }
        let calendar = Calendar.current
        func lastEvening(of month: Date) -> Date? {
            guard let end = calendar.dateInterval(of: .month, for: month)?.end,
                  let lastDay = calendar.date(byAdding: .day, value: -1, to: end) else { return nil }
            return calendar.date(bySettingHour: 19, minute: 0, second: 0, of: lastDay)
        }
        var fire = lastEvening(of: .now)
        if let date = fire, date <= .now,
           let next = calendar.date(byAdding: .month, value: 1, to: .now) {
            fire = lastEvening(of: next)
        }
        guard let fire else { return }
        let content = UNMutableNotificationContent()
        content.title = "Your \(fire.formatted(.dateTime.month(.wide))) budget wraps up today"
        content.body = "See how the month went and get ready for the next one."
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire), repeats: false)
        center.add(UNNotificationRequest(identifier: "month-summary", content: content, trigger: trigger))
    }

    private static func send(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}
