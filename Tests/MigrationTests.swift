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

    /// A 1.3 store opens with the 1.4 model: bills stay monthly, features start off.
    func testOneDotThreeStoreMigratesToCurrentModel() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("private.sqlite")

        let old = NSPersistentContainer(name: "V4", managedObjectModel: BudgetModel.v4)
        let oldDescription = NSPersistentStoreDescription(url: url)
        oldDescription.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        old.persistentStoreDescriptions = [oldDescription]
        var loadError: Error?
        old.loadPersistentStores { _, error in loadError = error }
        XCTAssertNil(loadError)
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: old.viewContext)
        household.setValue(UUID(), forKey: "id")
        let bill = NSEntityDescription.insertNewObject(forEntityName: "RecurringBill", into: old.viewContext)
        bill.setValue(UUID(), forKey: "id")
        bill.setValue("Internet", forKey: "name")
        bill.setValue(Int64(8_000), forKey: "amountCents")
        bill.setValue(household, forKey: "household")
        let expense = NSEntityDescription.insertNewObject(forEntityName: "Expense", into: old.viewContext)
        expense.setValue(UUID(), forKey: "id")
        expense.setValue("Visa ••1234", forKey: "paymentCard")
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
        let migratedBill = try new.viewContext.fetch(RecurringBill.request()).first
        XCTAssertEqual(migratedBill?.interval, 1)
        XCTAssertEqual(migratedBill?.isDue(in: .now), true)
        let migratedExpense = try new.viewContext.fetch(Expense.request()).first
        XCTAssertEqual(migratedExpense?.paymentCard, "Visa ••1234")
        XCTAssertEqual(migratedExpense?.isReimbursable, false)
        let migratedHousehold = try new.viewContext.fetch(Household.request()).first
        XCTAssertEqual(migratedHousehold?.features.isEmpty, true)
        XCTAssertNil(migratedHousehold?.rolloverStartDate)
    }

    func testDebtPayoffProjection() throws {
        // $1,200 at 0% with $100 a month: 12 months, no interest.
        let flat = try XCTUnwrap(DebtPayoff.project(balanceCents: 120_000, aprPercent: 0, paymentCents: 10_000))
        XCTAssertEqual(flat.months, 12)
        XCTAssertEqual(flat.interestCents, 0)
        // Interest makes it longer; a payment below the interest never pays off.
        let withInterest = try XCTUnwrap(DebtPayoff.project(balanceCents: 120_000, aprPercent: 12, paymentCents: 10_000))
        XCTAssertEqual(withInterest.months, 13)
        XCTAssertGreaterThan(withInterest.interestCents, 0)
        XCTAssertNil(DebtPayoff.project(balanceCents: 1_000_000, aprPercent: 24, paymentCents: 10_000))
    }

    func testBiweeklyPaydaysFindThirdPaycheckMonths() throws {
        let container = NSPersistentContainer(name: "Pay", managedObjectModel: BudgetModel.shared)
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [description]
        container.loadPersistentStores { _, _ in }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let schedule = PaySchedule(context: container.viewContext)
        schedule.frequency = PaySchedule.Frequency.biweekly.rawValue
        schedule.anchorDate = calendar.date(from: DateComponents(year: 2026, month: 1, day: 2))
        let january = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 10)))
        let february = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 2, day: 10)))
        XCTAssertEqual(schedule.paydays(in: january, calendar: calendar).map { calendar.component(.day, from: $0) }, [2, 16, 30])
        XCTAssertEqual(schedule.paydays(in: february, calendar: calendar).map { calendar.component(.day, from: $0) }, [13, 27])
        // A yearly bill is due only in its month.
        let bill = RecurringBill(context: container.viewContext)
        bill.intervalMonths = 12
        bill.anchorMonth = 2
        bill.amountCents = 120_000
        XCTAssertFalse(bill.isDue(in: january, calendar: calendar))
        XCTAssertTrue(bill.isDue(in: february, calendar: calendar))
        XCTAssertEqual(bill.monthlySetAsideCents, 10_000)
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
