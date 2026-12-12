import CoreData
import Foundation

/// Merchant names: one name for every raw name a store comes in as on imports, statements
/// and Shortcuts ("GIV*SAINT GIANNA AND P", "Saint Gianna's Maternity Home").
///
/// Expenses keep their raw merchant, which imports use to spot duplicates and to learn
/// categories. A `MerchantRule` (one per raw name, keyed by `BudgetStore.merchantKey`)
/// can carry a `displayName`; raw names that share one are a single merchant: they're
/// shown and grouped under that name and share a category. A raw name without a display
/// name is shown tidied (payment processor prefix dropped, capitalized).
enum MerchantNames {
    // MARK: Showing names

    /// The name to show for a raw merchant.
    static func displayName(for raw: String, in household: Household?) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if let household, let name = names(in: household)[BudgetStore.merchantKey(trimmed)] { return name }
        return tidy(trimmed)
    }

    /// Two names are the same merchant when their keys match.
    static func groupKey(_ name: String) -> String { BudgetStore.merchantKey(name) }

    /// A readable default for a raw merchant: drops a payment processor prefix
    /// ("GIV*", "SQ *", "TST* ", "PAYPAL *") and fixes all-caps or all-lowercase text.
    static func tidy(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        name = name.replacingOccurrences(of: processorPrefix, with: "", options: [.regularExpression, .caseInsensitive])
        name = name.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
        let letters = name.filter(\.isLetter)
        if !letters.isEmpty, letters == letters.uppercased() || letters == letters.lowercased() {
            name = name.capitalized
        }
        if let first = name.first, first.isLowercase {
            name = first.uppercased() + name.dropFirst()
        }
        return name
    }

    /// Codes card processors put before the merchant, always followed by "*".
    private static let processorPrefix =
        #"^(?:GIV|SQ|TST|PAYPAL|PP|SP|DD|DOORDASH|IC|CKE|PY|FSP|BT|EB|ZSK|LS|SMP|PAR|OLO|TOAST|CLOVER)\s*\*\s*"#

    // MARK: Suggestions

    /// A known merchant a new raw name probably is: the same name cut short on a
    /// statement ("Stmarysiste" → "St Mary Sisters"), or one that starts the same way
    /// ("Saint Gianna And P" → "Saint Gianna's Maternity Home"). nil when the raw name
    /// is already linked, or nothing is close enough.
    static func suggestion(for raw: String, among merchants: [String], in household: Household?) -> String? {
        let rawKey = BudgetStore.merchantKey(raw)
        if let household, names(in: household)[rawKey] != nil { return nil }
        let own = groupKey(tidy(raw))
        guard own.count >= 6 else { return nil }
        var best: (name: String, score: Int)?
        for name in merchants {
            let other = groupKey(name)
            guard other != own, other.count >= 6 else { continue }
            let score = similarity(own, other)
            if score > 0, score > (best?.score ?? 0) { best = (name, score) }
        }
        return best?.name
    }

    /// How alike two merchant keys are: the length of their shared start, if it's long
    /// enough to be the same store, else 0.
    static func similarity(_ a: String, _ b: String) -> Int {
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        if long.hasPrefix(short) { return short.count }
        let shared = zip(short, long).prefix { $0 == $1 }.count
        return shared >= max(8, Int((Double(short.count) * 0.6).rounded(.up))) ? shared : 0
    }

    // MARK: Cache

    /// merchantKey → display name, per household. Rebuilt after any merchant rule changes.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [NSManagedObjectID: [String: String]] = [:]
    nonisolated(unsafe) private static var observer: NSObjectProtocol?

    static func names(in household: Household) -> [String: String] {
        lock.lock()
        startObserving()
        if let cached = cache[household.objectID] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        var built: [String: String] = [:]
        let read = {
            for rule in (household.merchantRules as? Set<MerchantRule>) ?? [] where !rule.isDeleted {
                if let key = rule.merchantKey, let name = rule.displayName?.nilIfEmpty { built[key] = name }
            }
        }
        if let context = household.managedObjectContext { context.performAndWait(read) } else { read() }
        lock.lock()
        cache[household.objectID] = built
        lock.unlock()
        return built
    }

    static func invalidate() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    /// Call with the lock held.
    private static func startObserving() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextObjectsDidChange, object: nil, queue: nil) { note in
            let keys = [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey,
                        NSRefreshedObjectsKey, NSInvalidatedObjectsKey]
            let touched = keys.contains { key in
                (note.userInfo?[key] as? Set<NSManagedObject>)?.contains { $0 is MerchantRule } == true
            }
            if touched || note.userInfo?[NSInvalidatedAllObjectsKey] != nil { invalidate() }
        }
    }
}

// MARK: - Editing names

/// A merchant as Settings → Merchants shows it: a name and the raw names behind it.
struct Merchant: Identifiable, Hashable {
    var id: String { key }
    let name: String
    let key: String
    /// Raw names seen on expenses, most used first.
    let rawNames: [String]
    let expenseCount: Int
    /// Whether the name was set by you (rather than tidied from a raw name).
    let isRenamed: Bool
}

@MainActor
extension MerchantNames {
    /// Every merchant with expenses in the budget, by name.
    static func merchants(in household: Household) -> [Merchant] {
        let context = household.managedObjectContext ?? BudgetStore.context
        let request = NSFetchRequest<NSDictionary>(entityName: "Expense")
        request.predicate = NSPredicate(format: "household == %@ AND merchant != nil AND merchant != ''", household)
        let count = NSExpressionDescription()
        count.name = "count"
        count.expression = NSExpression(forFunction: "count:", arguments: [NSExpression(forKeyPath: "merchant")])
        count.expressionResultType = .integer64AttributeType
        request.propertiesToFetch = ["merchant", count]
        request.propertiesToGroupBy = ["merchant"]
        request.resultType = .dictionaryResultType
        let rows = (try? context.fetch(request)) ?? []
        let custom = names(in: household)
        var groups: [String: (name: String, raws: [(String, Int)], renamed: Bool)] = [:]
        for row in rows {
            guard let raw = (row["merchant"] as? String)?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { continue }
            let n = (row["count"] as? Int) ?? 0
            let customName = custom[BudgetStore.merchantKey(raw)]
            let name = customName ?? tidy(raw)
            let key = groupKey(name)
            var group = groups[key] ?? (name, [], false)
            if customName != nil { group.name = customName!; group.renamed = true }
            group.raws.append((raw, n))
            groups[key] = group
        }
        return groups.map { key, g in
            let raws = g.raws.sorted { $0.1 > $1.1 }
            return Merchant(name: g.name, key: key, rawNames: raws.map(\.0),
                            expenseCount: raws.reduce(0) { $0 + $1.1 }, isRenamed: g.renamed)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Shows these raw names as `name` from now on, and gives them one category.
    static func rename(_ rawNames: [String], to name: String, in household: Household, save: Bool = true) throws {
        let newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty else { return }
        let context = household.managedObjectContext ?? BudgetStore.context
        var touched: [MerchantRule] = []
        for raw in rawNames {
            let key = BudgetStore.merchantKey(raw)
            guard !key.isEmpty else { continue }
            let rule = rule(for: key, in: household, context: context, create: true)!
            rule.displayName = newName
            rule.updatedAt = .now
            touched.append(rule)
        }
        // One merchant, one category: the most recently learned one wins.
        let siblings = rules(named: newName, in: household, context: context)
        let all = Set(touched).union(siblings)
        if let category = all.filter({ $0.category != nil })
            .max(by: { ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast) })?.category {
            for rule in all where rule.category == nil { rule.category = category }
        }
        invalidate()
        if save { try BudgetStore.save() }
    }

    /// Folds `merchant` into `target`: its raw names take the target's name.
    static func combine(_ merchant: Merchant, into target: Merchant, in household: Household) throws {
        try rename(merchant.rawNames + target.rawNames, to: target.name, in: household)
    }

    /// Stops showing a raw name under its merchant's name.
    static func unlink(_ raw: String, in household: Household) throws {
        let context = household.managedObjectContext ?? BudgetStore.context
        guard let rule = rule(for: BudgetStore.merchantKey(raw), in: household, context: context, create: false) else { return }
        rule.displayName = nil
        if rule.category == nil { context.delete(rule) }
        invalidate()
        try BudgetStore.save()
    }

    /// Forgets every merchant name. Learned categories stay.
    static func forgetAll(in household: Household) throws {
        let context = household.managedObjectContext ?? BudgetStore.context
        for rule in (household.merchantRules as? Set<MerchantRule>) ?? [] where rule.displayName != nil {
            rule.displayName = nil
            if rule.category == nil { context.delete(rule) }
        }
        invalidate()
        try BudgetStore.save()
    }

    static func rule(for key: String, in household: Household, context: NSManagedObjectContext,
                     create: Bool) -> MerchantRule? {
        let request = MerchantRule.request()
        request.predicate = NSPredicate(format: "household == %@ AND merchantKey == %@", household, key)
        request.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: false)]
        if let found = try? context.fetch(request).first { return found }
        guard create else { return nil }
        let rule = BudgetStore.insert(MerchantRule.self, near: household, in: context)
        rule.id = UUID()
        rule.merchantKey = key
        rule.household = household
        rule.updatedAt = .now
        return rule
    }

    /// Rules for every raw name shown as `name`.
    static func rules(named name: String, in household: Household, context: NSManagedObjectContext) -> [MerchantRule] {
        let request = MerchantRule.request()
        request.predicate = NSPredicate(format: "household == %@ AND displayName ==[c] %@", household, name)
        return (try? context.fetch(request)) ?? []
    }
}

extension Expense {
    /// The merchant as Two Cents shows it (its merchant name, or the raw name tidied).
    var merchantName: String? {
        guard let merchant = merchant?.nilIfEmpty else { return nil }
        return MerchantNames.displayName(for: merchant, in: household)
    }
}
