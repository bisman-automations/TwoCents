import XCTest
import CoreData
@testable import Two_Cents

/// Opens a store written with the 1.0 model using the current model, the way an iPhone
/// upgrading from 1.0 to 1.1 does, and checks nothing is lost.
final class MigrationTests: XCTestCase {
    func testOneDotZeroStoreMigratesToCurrentModel() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("private.sqlite")

        // 1. Write a store with the 1.0 model.
        let old = NSPersistentContainer(name: "V1", managedObjectModel: BudgetModel.v1)
        let oldDescription = NSPersistentStoreDescription(url: url)
        oldDescription.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        old.persistentStoreDescriptions = [oldDescription]
        var loadError: Error?
        old.loadPersistentStores { _, error in loadError = error }
        XCTAssertNil(loadError)

        let context = old.viewContext
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: context)
        household.setValue(UUID(), forKey: "id")
        household.setValue("Our Budget", forKey: "name")
        let category = NSEntityDescription.insertNewObject(forEntityName: "BudgetCategory", into: context)
        category.setValue(UUID(), forKey: "id")
        category.setValue("Groceries", forKey: "name")
        category.setValue(Int64(800_00), forKey: "monthlyLimitCents")
        category.setValue(household, forKey: "household")
        let expense = NSEntityDescription.insertNewObject(forEntityName: "Expense", into: context)
        expense.setValue(UUID(), forKey: "id")
        expense.setValue(Int64(42_18), forKey: "amountCents")
        expense.setValue(category, forKey: "category")
        expense.setValue(household, forKey: "household")
        try context.save()
        for store in old.persistentStoreCoordinator.persistentStores {
            try old.persistentStoreCoordinator.remove(store)
        }

        // 2. Open it with the current model and the app's staged migration.
        let new = NSPersistentContainer(name: "Current", managedObjectModel: BudgetModel.shared)
        let newDescription = NSPersistentStoreDescription(url: url)
        newDescription.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        newDescription.setOption(PersistenceController.stagedMigrationManager(),
                                 forKey: NSPersistentStoreStagedMigrationManagerOptionKey)
        new.persistentStoreDescriptions = [newDescription]
        new.loadPersistentStores { _, error in loadError = error }
        XCTAssertNil(loadError, "Migration failed: \(String(describing: loadError))")

        // 3. Data survived and the new fields have their defaults.
        let categories = try new.viewContext.fetch(BudgetCategory.request())
        XCTAssertEqual(categories.count, 1)
        XCTAssertEqual(categories.first?.monthlyLimitCents, 800_00)
        XCTAssertEqual(categories.first?.rolloverEnabled, false)
        let expenses = try new.viewContext.fetch(Expense.request())
        XCTAssertEqual(expenses.first?.amountCents, 42_18)
        XCTAssertNil(expenses.first?.externalID)
        XCTAssertEqual(try new.viewContext.count(for: RecurringBill.request()), 0)
        XCTAssertEqual(categories.first?.incomePercent, 0)
        XCTAssertNil(expenses.first?.tags)
    }

    /// A 1.1 store (with a recurring bill) opens with the 1.2 model.
    func testOneDotOneStoreMigratesToCurrentModel() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("private.sqlite")

        let old = NSPersistentContainer(name: "V2", managedObjectModel: BudgetModel.v2)
        let oldDescription = NSPersistentStoreDescription(url: url)
        oldDescription.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        old.persistentStoreDescriptions = [oldDescription]
        var loadError: Error?
        old.loadPersistentStores { _, error in loadError = error }
        XCTAssertNil(loadError)
        let context = old.viewContext
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: context)
        household.setValue(UUID(), forKey: "id")
        let category = NSEntityDescription.insertNewObject(forEntityName: "BudgetCategory", into: context)
        category.setValue(UUID(), forKey: "id")
        category.setValue(true, forKey: "rolloverEnabled")
        category.setValue(household, forKey: "household")
        let bill = NSEntityDescription.insertNewObject(forEntityName: "RecurringBill", into: context)
        bill.setValue(UUID(), forKey: "id")
        bill.setValue(Int64(1_500_00), forKey: "amountCents")
        bill.setValue(household, forKey: "household")
        try context.save()
        for store in old.persistentStoreCoordinator.persistentStores {
            try old.persistentStoreCoordinator.remove(store)
        }

        let new = NSPersistentContainer(name: "Current", managedObjectModel: BudgetModel.shared)
        let newDescription = NSPersistentStoreDescription(url: url)
        newDescription.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        newDescription.setOption(PersistenceController.stagedMigrationManager(),
                                 forKey: NSPersistentStoreStagedMigrationManagerOptionKey)
        new.persistentStoreDescriptions = [newDescription]
        new.loadPersistentStores { _, error in loadError = error }
        XCTAssertNil(loadError, "Migration failed: \(String(describing: loadError))")

        XCTAssertEqual(try new.viewContext.fetch(BudgetCategory.request()).first?.rolloverEnabled, true)
        XCTAssertEqual(try new.viewContext.fetch(RecurringBill.request()).first?.amountCents, 1_500_00)
        XCTAssertEqual(try new.viewContext.count(for: Goal.request()), 0)
        XCTAssertEqual(try new.viewContext.count(for: Income.request()), 0)
    }

    /// A 1.2 store opens with the 1.3 model and the new card field starts empty.
    func testOneDotTwoStoreMigratesToCurrentModel() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("private.sqlite")

        let old = NSPersistentContainer(name: "V3", managedObjectModel: BudgetModel.v3)
        let oldDescription = NSPersistentStoreDescription(url: url)
        oldDescription.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        old.persistentStoreDescriptions = [oldDescription]
        var loadError: Error?
        old.loadPersistentStores { _, error in loadError = error }
        XCTAssertNil(loadError)
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: old.viewContext)
        household.setValue(UUID(), forKey: "id")
        let expense = NSEntityDescription.insertNewObject(forEntityName: "Expense", into: old.viewContext)
        expense.setValue(UUID(), forKey: "id")
        expense.setValue("christmas", forKey: "tags")
        expense.setValue(household, forKey: "household")
        try old.viewContext.save()
        for store in old.persistentStoreCoordinator.persistentStores {
            try old.persistentStoreCoordinator.remove(store)
        }

        let new = NSPersistentContainer(name: "Current", managedObjectModel: BudgetModel.shared)
        let newDescription = NSPersistentStoreDescription(url: url)
        newDescription.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        newDescription.setOption(PersistenceController.stagedMigrationManager(),
                                 forKey: NSPersistentStoreStagedMigrationManagerOptionKey)
        new.persistentStoreDescriptions = [newDescription]
        new.loadPersistentStores { _, error in loadError = error }
        XCTAssertNil(loadError, "Migration failed: \(String(describing: loadError))")
        let migrated = try new.viewContext.fetch(Expense.request()).first
        XCTAssertEqual(migrated?.tags, "christmas")
        XCTAssertNil(migrated?.paymentCard)
        XCTAssertEqual(migrated?.excludeFromBudget, false)
    }

    func testCardLabelsKeepOnlyLastFourDigits() {
        XCTAssertEqual(TransactionImporter.cardLabel("4111 1111 1111 1234"), "••1234")
        XCTAssertEqual(TransactionImporter.cardLabel("1234"), "••1234")
        XCTAssertEqual(TransactionImporter.cardLabel("Freedom Unlimited"), "Freedom Unlimited")
        XCTAssertNil(TransactionImporter.cardLabel("  "))
    }

    func testTagParsing() {
        XCTAssertEqual(Expense.parseTags("#Christmas, gifts  gifts,#KIDS"), ["christmas", "gifts", "kids"])
        XCTAssertNil(Expense.joinTags([" ", "#"]))
    }
}
