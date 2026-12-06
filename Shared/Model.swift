import CoreData

// The Core Data model is defined in code (no .xcdatamodeld) so it can be shared by every
// target without a separate resource. It follows CloudKit's rules: every attribute is
// optional or has a default, every relationship is optional with an inverse, nothing is
// ordered, and there are no unique constraints.
//
// Sharing works on an object graph: the Household is the share root, and everything that
// hangs off it (categories, expenses, merchant rules) is shared along with it.

@objc(Household)
final class Household: NSManagedObject, Identifiable {
    @NSManaged var id: UUID?
    @NSManaged var name: String?
    @NSManaged var createdAt: Date?
    @NSManaged var categories: NSSet?
    @NSManaged var expenses: NSSet?
    @NSManaged var merchantRules: NSSet?
    @NSManaged var recurringBills: NSSet?
    @NSManaged var incomes: NSSet?
    @NSManaged var goals: NSSet?
    @NSManaged var goalContributions: NSSet?

    static func request() -> NSFetchRequest<Household> { NSFetchRequest(entityName: "Household") }

    var displayName: String { name?.isEmpty == false ? name! : "Our Budget" }

    /// The overall monthly budget is kept in a hidden, archived category record with this
    /// name, so it syncs and shares like everything else without a schema change.
    static let overallBudgetMarker = "__TwoCents.overallBudget__"

    var overallBudgetRecord: BudgetCategory? {
        ((categories as? Set<BudgetCategory>) ?? []).first { $0.name == Household.overallBudgetMarker }
    }

    /// The overall monthly budget, or nil to use the sum of the category limits.
    var overallBudgetCents: Int64? {
        let value = overallBudgetRecord?.monthlyLimitCents ?? 0
        return value > 0 ? value : nil
    }

    var activeCategories: [BudgetCategory] {
        ((categories as? Set<BudgetCategory>) ?? [])
            .filter { !$0.isArchived && $0.name != Household.overallBudgetMarker }
            .sorted { ($0.sortOrder, $0.displayName) < ($1.sortOrder, $1.displayName) }
    }

    var activeGoals: [Goal] {
        ((goals as? Set<Goal>) ?? [])
            .filter { !$0.isArchived }
            .sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
    }
}

@objc(BudgetCategory)
final class BudgetCategory: NSManagedObject, Identifiable {
    @NSManaged var id: UUID?
    @NSManaged var name: String?
    @NSManaged var emoji: String?
    @NSManaged var monthlyLimitCents: Int64
    @NSManaged var sortOrder: Int16
    @NSManaged var isArchived: Bool
    /// Unspent money (or overspending) carries into the next month.
    @NSManaged var rolloverEnabled: Bool
    /// When above zero, the monthly limit is this percentage of the month's income
    /// (for example 10 for a tithe) instead of `monthlyLimitCents`.
    @NSManaged var incomePercent: Double
    /// Counts toward the yearly giving total (tithing, charity).
    @NSManaged var isGiving: Bool
    @NSManaged var household: Household?
    @NSManaged var expenses: NSSet?
    @NSManaged var merchantRules: NSSet?
    @NSManaged var recurringBills: NSSet?

    static func request() -> NSFetchRequest<BudgetCategory> { NSFetchRequest(entityName: "BudgetCategory") }

    var displayName: String { name ?? "Untitled" }
    var displayEmoji: String { emoji?.isEmpty == false ? emoji! : "💵" }

    var usesIncomePercent: Bool { incomePercent > 0 }

    /// The limit for a month with the given income.
    func limit(income: Int64) -> Int64 {
        usesIncomePercent ? Int64((Double(income) * incomePercent / 100).rounded()) : monthlyLimitCents
    }
}

@objc(Expense)
final class Expense: NSManagedObject, Identifiable {
    @NSManaged var id: UUID?
    @NSManaged var amountCents: Int64
    @NSManaged var merchant: String?
    @NSManaged var note: String?
    @NSManaged var date: Date?
    @NSManaged var createdAt: Date?
    @NSManaged var spenderName: String?
    /// Where the expense came from: see `ExpenseSource`.
    @NSManaged var source: String?
    /// Identifies where an imported or automatic expense came from, to avoid duplicates:
    /// "csv:<hash>" for imported rows, "bill:<bill id>:<yyyy-MM>" for recurring bills.
    @NSManaged var externalID: String?
    /// Comma-separated tags, stored lowercase without "#".
    @NSManaged var tags: String?
    /// A JPEG of the receipt (synced to iCloud as an asset).
    @NSManaged var receiptImage: Data?
    /// Parts of one purchase split across categories share this ID.
    @NSManaged var splitGroupID: UUID?
    /// The card or account it was paid with ("Apple Card", "Chase ••1234"). Never a full
    /// card number: imports keep only the last four digits.
    @NSManaged var paymentCard: String?
    /// Kept for the record but left out of every total (a reimbursed work expense, say).
    @NSManaged var excludeFromBudget: Bool
    @NSManaged var category: BudgetCategory?
    @NSManaged var household: Household?

    static func request() -> NSFetchRequest<Expense> { NSFetchRequest(entityName: "Expense") }

    var expenseSource: ExpenseSource { ExpenseSource(rawValue: source ?? "") ?? .app }
    var title: String {
        if let merchant, !merchant.isEmpty { return merchant }
        return category?.displayName ?? "Expense"
    }

    var tagList: [String] { Expense.parseTags(tags) }

    static func parseTags(_ text: String?) -> [String] {
        var seen = Set<String>()
        return (text ?? "")
            .split(whereSeparator: { $0 == "," || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func joinTags(_ tags: [String]) -> String? {
        let list = parseTags(tags.joined(separator: ","))
        return list.isEmpty ? nil : list.joined(separator: ",")
    }
}

/// Remembers which category a merchant belongs to, so Wallet and Siri entries file themselves.
@objc(MerchantRule)
final class MerchantRule: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var merchantKey: String?
    @NSManaged var updatedAt: Date?
    @NSManaged var category: BudgetCategory?
    @NSManaged var household: Household?

    static func request() -> NSFetchRequest<MerchantRule> { NSFetchRequest(entityName: "MerchantRule") }
}

/// A bill that's added to the budget automatically every month (mortgage, utilities,
/// subscriptions).
@objc(RecurringBill)
final class RecurringBill: NSManagedObject, Identifiable {
    @NSManaged var id: UUID?
    @NSManaged var name: String?
    @NSManaged var merchant: String?
    @NSManaged var amountCents: Int64
    @NSManaged var dayOfMonth: Int16
    @NSManaged var isActive: Bool
    @NSManaged var spenderName: String?
    @NSManaged var createdAt: Date?
    @NSManaged var household: Household?
    @NSManaged var category: BudgetCategory?

    static func request() -> NSFetchRequest<RecurringBill> { NSFetchRequest(entityName: "RecurringBill") }

    var displayName: String { name?.isEmpty == false ? name! : (merchant ?? "Bill") }
}

/// Money coming in: a paycheck, a side job, a refund.
@objc(Income)
final class Income: NSManagedObject, Identifiable {
    @NSManaged var id: UUID?
    @NSManaged var amountCents: Int64
    @NSManaged var source: String?
    @NSManaged var date: Date?
    @NSManaged var createdAt: Date?
    @NSManaged var spenderName: String?
    /// Set for imported income ("csvin:<hash>", "fk:<id>") so importing twice doesn't double it.
    @NSManaged var externalID: String?
    @NSManaged var household: Household?

    static func request() -> NSFetchRequest<Income> { NSFetchRequest(entityName: "Income") }

    var displayName: String { source?.isEmpty == false ? source! : "Income" }
}

/// Something you're saving up for: Christmas, a vacation, car repairs.
@objc(Goal)
final class Goal: NSManagedObject, Identifiable {
    @NSManaged var id: UUID?
    @NSManaged var name: String?
    @NSManaged var emoji: String?
    @NSManaged var targetCents: Int64
    /// The amount you plan to set aside each month. It counts as budgeted money.
    @NSManaged var monthlyCents: Int64
    @NSManaged var targetDate: Date?
    @NSManaged var isArchived: Bool
    @NSManaged var createdAt: Date?
    @NSManaged var household: Household?
    @NSManaged var contributions: NSSet?

    static func request() -> NSFetchRequest<Goal> { NSFetchRequest(entityName: "Goal") }

    var displayName: String { name?.isEmpty == false ? name! : "Goal" }
    var displayEmoji: String { emoji?.isEmpty == false ? emoji! : "🎯" }

    var contributionList: [GoalContribution] {
        ((contributions as? Set<GoalContribution>) ?? []).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Saved so far: deposits minus withdrawals.
    var savedCents: Int64 { ((contributions as? Set<GoalContribution>) ?? []).reduce(0) { $0 + $1.amountCents } }

    var progress: Double {
        guard targetCents > 0 else { return 0 }
        return min(max(Double(savedCents) / Double(targetCents), 0), 1)
    }
}

/// Money put into (positive) or taken out of (negative) a goal.
@objc(GoalContribution)
final class GoalContribution: NSManagedObject, Identifiable {
    @NSManaged var id: UUID?
    @NSManaged var amountCents: Int64
    @NSManaged var date: Date?
    @NSManaged var spenderName: String?
    @NSManaged var note: String?
    @NSManaged var goal: Goal?
    @NSManaged var household: Household?

    static func request() -> NSFetchRequest<GoalContribution> { NSFetchRequest(entityName: "GoalContribution") }
}

enum ExpenseSource: String, CaseIterable, Sendable {
    case app, messages, siri, wallet, imported, recurring, financeKit

    var label: String {
        switch self {
        case .app: "App"
        case .messages: "Messages"
        case .siri: "Siri"
        case .wallet: "Wallet"
        case .imported: "Imported"
        case .recurring: "Recurring"
        case .financeKit: "Apple Card"
        }
    }

    var systemImage: String {
        switch self {
        case .app: "iphone"
        case .messages: "message.fill"
        case .siri: "mic.fill"
        case .wallet: "wallet.pass.fill"
        case .imported: "square.and.arrow.down"
        case .recurring: "repeat"
        case .financeKit: "creditcard.fill"
        }
    }
}

enum BudgetModel {
    /// The current model. One instance per process: loading a second copy that maps to
    /// the same classes makes Core Data warn that several entities claim the class.
    static let shared: NSManagedObjectModel = locked(make(version: currentVersion))
    static let currentVersion = 4

    /// The 1.0 model, kept so stores created by 1.0 can be migrated. It isn't mapped to
    /// the model classes, so it doesn't clash with `shared`.
    static let v1: NSManagedObjectModel = locked(make(version: 1))
    /// The 1.1 model, kept so stores created by 1.1 can be migrated.
    static let v2: NSManagedObjectModel = locked(make(version: 2))
    /// The 1.2 model.
    static let v3: NSManagedObjectModel = locked(make(version: 3))

    /// A model becomes immutable once a coordinator uses it. Staged migration reads each
    /// model's version checksum, which Core Data refuses to compute for an editable model.
    private static func locked(_ model: NSManagedObjectModel) -> NSManagedObjectModel {
        _ = NSPersistentStoreCoordinator(managedObjectModel: model)
        return model
    }

    /// Version history:
    /// - 1 (app 1.0): Household, BudgetCategory, Expense, MerchantRule
    /// - 2 (app 1.1): BudgetCategory.rolloverEnabled, Expense.externalID, RecurringBill
    /// - 3 (app 1.2): Income, Goal, GoalContribution; BudgetCategory.incomePercent/isGiving;
    ///   Expense.tags/receiptImage/splitGroupID
    /// - 4 (app 1.3): Expense.paymentCard/excludeFromBudget, Income.externalID
    ///
    /// Every change must stay CloudKit-compatible (optional or defaulted attributes,
    /// optional relationships with inverses) and lightweight-migratable (add, don't
    /// rename or remove). After changing the model, run scripts/setup-cloudkit-schema.sh
    /// and deploy the CloudKit schema to Production.
    private static func make(version: Int) -> NSManagedObjectModel {
        let mapsToClasses = version == currentVersion

        func attribute(_ name: String, _ type: NSAttributeType, default value: Any? = nil) -> NSAttributeDescription {
            let a = NSAttributeDescription()
            a.name = name
            a.attributeType = type
            a.isOptional = true
            a.defaultValue = value
            return a
        }
        func entity(_ name: String) -> NSEntityDescription {
            let e = NSEntityDescription()
            e.name = name
            e.managedObjectClassName = mapsToClasses ? name : NSStringFromClass(NSManagedObject.self)
            return e
        }
        func relationship(_ name: String, to destination: NSEntityDescription, toMany: Bool,
                          deleteRule: NSDeleteRule = .nullifyDeleteRule) -> NSRelationshipDescription {
            let r = NSRelationshipDescription()
            r.name = name
            r.destinationEntity = destination
            r.isOptional = true
            r.minCount = 0
            r.maxCount = toMany ? 0 : 1
            r.deleteRule = deleteRule
            return r
        }
        func link(_ a: NSRelationshipDescription, _ b: NSRelationshipDescription) {
            a.inverseRelationship = b
            b.inverseRelationship = a
        }

        let household = entity("Household")
        let category = entity("BudgetCategory")
        let expense = entity("Expense")
        let rule = entity("MerchantRule")

        // Household ⇄ children (deleting a household removes everything in it)
        let hCategories = relationship("categories", to: category, toMany: true, deleteRule: .cascadeDeleteRule)
        let cHousehold = relationship("household", to: household, toMany: false)
        link(hCategories, cHousehold)

        let hExpenses = relationship("expenses", to: expense, toMany: true, deleteRule: .cascadeDeleteRule)
        let eHousehold = relationship("household", to: household, toMany: false)
        link(hExpenses, eHousehold)

        let hRules = relationship("merchantRules", to: rule, toMany: true, deleteRule: .cascadeDeleteRule)
        let rHousehold = relationship("household", to: household, toMany: false)
        link(hRules, rHousehold)

        // Category ⇄ expenses / rules (deleting a category leaves its expenses uncategorized)
        let cExpenses = relationship("expenses", to: expense, toMany: true)
        let eCategory = relationship("category", to: category, toMany: false)
        link(cExpenses, eCategory)

        let cRules = relationship("merchantRules", to: rule, toMany: true, deleteRule: .cascadeDeleteRule)
        let rCategory = relationship("category", to: category, toMany: false)
        link(cRules, rCategory)

        var householdProps: [NSPropertyDescription] = [
            attribute("id", .UUIDAttributeType),
            attribute("name", .stringAttributeType),
            attribute("createdAt", .dateAttributeType),
            hCategories, hExpenses, hRules,
        ]
        var categoryProps: [NSPropertyDescription] = [
            attribute("id", .UUIDAttributeType),
            attribute("name", .stringAttributeType),
            attribute("emoji", .stringAttributeType),
            attribute("monthlyLimitCents", .integer64AttributeType, default: 0),
            attribute("sortOrder", .integer16AttributeType, default: 0),
            attribute("isArchived", .booleanAttributeType, default: false),
            cHousehold, cExpenses, cRules,
        ]
        var expenseProps: [NSPropertyDescription] = [
            attribute("id", .UUIDAttributeType),
            attribute("amountCents", .integer64AttributeType, default: 0),
            attribute("merchant", .stringAttributeType),
            attribute("note", .stringAttributeType),
            attribute("date", .dateAttributeType),
            attribute("createdAt", .dateAttributeType),
            attribute("spenderName", .stringAttributeType),
            attribute("source", .stringAttributeType),
            eHousehold, eCategory,
        ]
        rule.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("merchantKey", .stringAttributeType),
            attribute("updatedAt", .dateAttributeType),
            rHousehold, rCategory,
        ]
        var entities = [household, category, expense, rule]

        if version >= 2 {
            let bill = entity("RecurringBill")
            let hBills = relationship("recurringBills", to: bill, toMany: true, deleteRule: .cascadeDeleteRule)
            let bHousehold = relationship("household", to: household, toMany: false)
            link(hBills, bHousehold)
            let cBills = relationship("recurringBills", to: bill, toMany: true)
            let bCategory = relationship("category", to: category, toMany: false)
            link(cBills, bCategory)

            householdProps.append(hBills)
            categoryProps.append(contentsOf: [
                attribute("rolloverEnabled", .booleanAttributeType, default: false),
                cBills,
            ])
            expenseProps.append(attribute("externalID", .stringAttributeType))
            bill.properties = [
                attribute("id", .UUIDAttributeType),
                attribute("name", .stringAttributeType),
                attribute("merchant", .stringAttributeType),
                attribute("amountCents", .integer64AttributeType, default: 0),
                attribute("dayOfMonth", .integer16AttributeType, default: 1),
                attribute("isActive", .booleanAttributeType, default: true),
                attribute("spenderName", .stringAttributeType),
                attribute("createdAt", .dateAttributeType),
                bHousehold, bCategory,
            ]
            entities.append(bill)
        }

        if version >= 3 {
            let income = entity("Income")
            let hIncomes = relationship("incomes", to: income, toMany: true, deleteRule: .cascadeDeleteRule)
            let iHousehold = relationship("household", to: household, toMany: false)
            link(hIncomes, iHousehold)

            let goal = entity("Goal")
            let hGoals = relationship("goals", to: goal, toMany: true, deleteRule: .cascadeDeleteRule)
            let gHousehold = relationship("household", to: household, toMany: false)
            link(hGoals, gHousehold)

            let contribution = entity("GoalContribution")
            let hContributions = relationship("goalContributions", to: contribution, toMany: true, deleteRule: .cascadeDeleteRule)
            let gcHousehold = relationship("household", to: household, toMany: false)
            link(hContributions, gcHousehold)
            let gContributions = relationship("contributions", to: contribution, toMany: true, deleteRule: .cascadeDeleteRule)
            let gcGoal = relationship("goal", to: goal, toMany: false)
            link(gContributions, gcGoal)

            householdProps.append(contentsOf: [hIncomes, hGoals, hContributions])
            categoryProps.append(contentsOf: [
                attribute("incomePercent", .doubleAttributeType, default: 0.0),
                attribute("isGiving", .booleanAttributeType, default: false),
            ])
            let receipt = attribute("receiptImage", .binaryDataAttributeType)
            receipt.allowsExternalBinaryDataStorage = true
            expenseProps.append(contentsOf: [
                attribute("tags", .stringAttributeType),
                receipt,
                attribute("splitGroupID", .UUIDAttributeType),
            ])
            income.properties = [
                attribute("id", .UUIDAttributeType),
                attribute("amountCents", .integer64AttributeType, default: 0),
                attribute("source", .stringAttributeType),
                attribute("date", .dateAttributeType),
                attribute("createdAt", .dateAttributeType),
                attribute("spenderName", .stringAttributeType),
                iHousehold,
            ]
            goal.properties = [
                attribute("id", .UUIDAttributeType),
                attribute("name", .stringAttributeType),
                attribute("emoji", .stringAttributeType),
                attribute("targetCents", .integer64AttributeType, default: 0),
                attribute("monthlyCents", .integer64AttributeType, default: 0),
                attribute("targetDate", .dateAttributeType),
                attribute("isArchived", .booleanAttributeType, default: false),
                attribute("createdAt", .dateAttributeType),
                gHousehold, gContributions,
            ]
            contribution.properties = [
                attribute("id", .UUIDAttributeType),
                attribute("amountCents", .integer64AttributeType, default: 0),
                attribute("date", .dateAttributeType),
                attribute("spenderName", .stringAttributeType),
                attribute("note", .stringAttributeType),
                gcHousehold, gcGoal,
            ]
            entities.append(contentsOf: [income, goal, contribution])
            if version >= 4 {
                income.properties.append(attribute("externalID", .stringAttributeType))
            }
        }

        if version >= 4 {
            expenseProps.append(contentsOf: [
                attribute("paymentCard", .stringAttributeType),
                attribute("excludeFromBudget", .booleanAttributeType, default: false),
            ])
        }

        household.properties = householdProps
        category.properties = categoryProps
        expense.properties = expenseProps

        let model = NSManagedObjectModel()
        model.entities = entities
        return model
    }
}
