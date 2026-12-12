import Foundation

/// Search text plus optional category, person, tag and receipt filters.
struct ActivityFilter: Equatable {
    var text = ""
    var categoryID: UUID?
    var person: String?
    var tag: String?
    var card: String?
    var receiptsOnly = false

    var isActive: Bool {
        !text.trimmingCharacters(in: .whitespaces).isEmpty || categoryID != nil || person != nil || tag != nil || card != nil || receiptsOnly
    }
    var hasMenuFilters: Bool { categoryID != nil || person != nil || tag != nil || card != nil || receiptsOnly }

    func matches(_ expense: Expense) -> Bool {
        if let categoryID, expense.category?.id != categoryID { return false }
        if let person, expense.spenderName != person { return false }
        if let tag, !expense.tagList.contains(tag) { return false }
        if let card, expense.paymentCard != card { return false }
        if receiptsOnly, expense.receiptImage == nil { return false }
        let query = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return true }
        if query.hasPrefix("#") {
            let wanted = String(query.dropFirst())
            return expense.tagList.contains { $0.hasPrefix(wanted) }
        }
        let haystack = [expense.merchant, expense.merchantName, expense.note, expense.category?.displayName, expense.spenderName,
                        expense.tagList.joined(separator: " "), expense.paymentCard, Money.plain(expense.amountCents)]
            .compactMap { $0?.lowercased() }
        return haystack.contains { $0.contains(query) }
    }
}
