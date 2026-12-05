import AppIntents
import Foundation

extension Notification.Name {
    static let quickAddRequested = Notification.Name("quickAddRequested")
}

extension AppConfig {
    static let pendingQuickAddKey = "pendingQuickAdd"

    /// True once if a control, widget or shortcut asked to open the Add Expense sheet.
    static func consumePendingQuickAdd() -> Bool {
        guard sharedDefaults.bool(forKey: pendingQuickAddKey) else { return false }
        sharedDefaults.set(false, forKey: pendingQuickAddKey)
        return true
    }
}

/// Opens Two Cents straight to the Add Expense sheet. Used by the Control Center control,
/// the Action button and Shortcuts.
struct OpenAddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Expense"
    static let description = IntentDescription("Opens Two Cents ready to log an expense.")
    static let openAppWhenRun = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        AppConfig.sharedDefaults.set(true, forKey: AppConfig.pendingQuickAddKey)
        NotificationCenter.default.post(name: .quickAddRequested, object: nil)
        return .result()
    }
}
