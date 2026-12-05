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
}

@objc(BudgetCategory)
final class BudgetCategory: NSManagedObject, Identifiable {
    @NSManaged var id: UUID?
    @NSManaged var name: String?
    @NSManaged var emoji: String?
    @NSManaged var monthlyLimitCents: Int64
    @NSManaged var sortOrder: Int16
    @NSManaged var isArchived: Bool
    @NSManaged var household: Household?
    @NSManaged var expenses: NSSet?
    @NSManaged var merchantRules: NSSet?

    static func request() -> NSFetchRequest<BudgetCategory> { NSFetchRequest(entityName: "BudgetCategory") }

    var displayName: String { name ?? "Untitled" }
    var displayEmoji: String { emoji?.isEmpty == false ? emoji! : "💵" }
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
    @NSManaged var category: BudgetCategory?
    @NSManaged var household: Household?

    static func request() -> NSFetchRequest<Expense> { NSFetchRequest(entityName: "Expense") }

    var expenseSource: ExpenseSource { ExpenseSource(rawValue: source ?? "") ?? .app }
    var title: String {
        if let merchant, !merchant.isEmpty { return merchant }
        return category?.displayName ?? "Expense"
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

enum ExpenseSource: String, CaseIterable, Sendable {
    case app, messages, siri, wallet

    var label: String {
        switch self {
        case .app: "App"
        case .messages: "Messages"
        case .siri: "Siri"
        case .wallet: "Wallet"
        }
    }

    var systemImage: String {
        switch self {
        case .app: "iphone"
        case .messages: "message.fill"
        case .siri: "mic.fill"
        case .wallet: "wallet.pass.fill"
        }
    }
}

enum BudgetModel {
    /// One model instance per process. Loading a second copy makes Core Data warn that
    /// several entity descriptions claim the same class.
    static let shared: NSManagedObjectModel = make()

    private static func make() -> NSManagedObjectModel {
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
            e.managedObjectClassName = name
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

        household.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("name", .stringAttributeType),
            attribute("createdAt", .dateAttributeType),
            hCategories, hExpenses, hRules,
        ]
        category.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("name", .stringAttributeType),
            attribute("emoji", .stringAttributeType),
            attribute("monthlyLimitCents", .integer64AttributeType, default: 0),
            attribute("sortOrder", .integer16AttributeType, default: 0),
            attribute("isArchived", .booleanAttributeType, default: false),
            cHousehold, cExpenses, cRules,
        ]
        expense.properties = [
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

        let model = NSManagedObjectModel()
        model.entities = [household, category, expense, rule]
        return model
    }
}
