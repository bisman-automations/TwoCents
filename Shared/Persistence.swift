import CoreData
import CloudKit

/// Core Data + CloudKit stack with two stores:
/// - **private**: records you own, in your private iCloud database. The person who creates
///   the budget keeps it here and shares it.
/// - **shared**: records other people have shared with you. Your partner's copy of the
///   budget lives here once they accept the invite.
///
/// The store files sit in the App Group, so the app, the Messages extension and Siri all
/// read and write the same data.
extension Notification.Name {
    /// Posted on the main thread after changes from CloudKit or another process are merged.
    static let budgetDataChanged = Notification.Name("budgetDataChanged")
}

final class PersistenceController: @unchecked Sendable {
    /// In screenshot mode the store is in memory, so CI simulators never touch iCloud.
    static let shared = PersistenceController(inMemory: ScreenshotMode.isActive)

    static let preview: PersistenceController = {
        let controller = PersistenceController(inMemory: true)
        MainActor.assumeIsolated {
            let ctx = controller.container.viewContext
            let household = BudgetStore.makeHousehold(name: "Our Budget", in: ctx, store: controller.privateStore)
            BudgetStore.addStarterCategories(to: household, in: ctx)
            try? ctx.save()
        }
        return controller
    }()

    let container: NSPersistentCloudKitContainer
    private(set) var privateStore: NSPersistentStore?
    private(set) var sharedStore: NSPersistentStore?

    var cloudKitContainer: CKContainer { CKContainer(identifier: AppConfig.cloudContainerID) }

    private let historyQueue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        return q
    }()
    private var remoteChangeObserver: NSObjectProtocol?
    private var historyTokenKey: String { "historyToken.\(AppConfig.processAuthor)" }

    init(inMemory: Bool = false) {
        container = NSPersistentCloudKitContainer(name: "TwoCents", managedObjectModel: BudgetModel.shared)

        let folder = AppConfig.containerURL.appendingPathComponent("Stores", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let privateDescription = NSPersistentStoreDescription(url: folder.appendingPathComponent("private.sqlite"))
        let sharedDescription = NSPersistentStoreDescription(url: folder.appendingPathComponent("shared.sqlite"))

        if inMemory {
            privateDescription.type = NSInMemoryStoreType
            privateDescription.url = URL(fileURLWithPath: "/dev/null/private")
            sharedDescription.type = NSInMemoryStoreType
            sharedDescription.url = URL(fileURLWithPath: "/dev/null/shared")
        } else {
            let privateOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: AppConfig.cloudContainerID)
            privateOptions.databaseScope = .private
            privateDescription.cloudKitContainerOptions = privateOptions

            let sharedOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: AppConfig.cloudContainerID)
            sharedOptions.databaseScope = .shared
            sharedDescription.cloudKitContainerOptions = sharedOptions
        }

        for description in [privateDescription, sharedDescription] {
            description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        }

        container.persistentStoreDescriptions = [privateDescription, sharedDescription]
        let privateURL = privateDescription.url
        let sharedURL = sharedDescription.url

        container.loadPersistentStores { description, error in
            if let error {
                // A failure here usually means a bad entitlement or a corrupt store.
                assertionFailure("Failed to load store \(description.url?.lastPathComponent ?? "?"): \(error)")
            }
        }

        let coordinator = container.persistentStoreCoordinator
        privateStore = privateURL.flatMap { coordinator.persistentStore(for: $0) }
        sharedStore = sharedURL.flatMap { coordinator.persistentStore(for: $0) }

        let viewContext = container.viewContext
        viewContext.automaticallyMergesChangesFromParent = true
        viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        viewContext.transactionAuthor = AppConfig.processAuthor
        viewContext.name = "viewContext"

        // Changes arrive from CloudKit, and from the other processes (app, Messages, Siri)
        // writing to the same files. Merge both into the view context.
        remoteChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange,
            object: coordinator,
            queue: historyQueue
        ) { [weak self] _ in
            self?.processHistory()
        }
    }

    // MARK: - History merging

    private var lastHistoryToken: NSPersistentHistoryToken? {
        get {
            guard let data = AppConfig.sharedDefaults.data(forKey: historyTokenKey) else { return nil }
            return try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSPersistentHistoryToken.self, from: data)
        }
        set {
            let data = newValue.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
            AppConfig.sharedDefaults.set(data, forKey: historyTokenKey)
        }
    }

    private func processHistory() {
        let context = container.newBackgroundContext()
        var transactions: [NSPersistentHistoryTransaction] = []
        context.performAndWait {
            let request = NSPersistentHistoryChangeRequest.fetchHistory(after: lastHistoryToken)
            if let result = try? context.execute(request) as? NSPersistentHistoryResult {
                transactions = (result.result as? [NSPersistentHistoryTransaction]) ?? []
            }
        }
        guard let lastToken = transactions.last?.token else { return }
        lastHistoryToken = lastToken

        let foreign = transactions.filter { $0.author != AppConfig.processAuthor }
        let viewContext = container.viewContext
        viewContext.perform {
            for transaction in foreign {
                viewContext.mergeChanges(fromContextDidSave: transaction.objectIDNotification())
            }
        }
        Task { @MainActor in
            BudgetStore.refreshSnapshot()
            NotificationCenter.default.post(name: .budgetDataChanged, object: nil)
        }
    }

    // MARK: - Sharing

    func isOwner(of object: NSManagedObject) -> Bool {
        object.objectID.persistentStore == privateStore
    }

    func canEdit(_ object: NSManagedObject) -> Bool {
        container.canUpdateRecord(forManagedObjectWith: object.objectID)
    }

    func existingShare(for object: NSManagedObject) -> CKShare? {
        (try? container.fetchShares(matching: [object.objectID]))?[object.objectID]
    }

    /// Returns the household's share, creating it the first time.
    func share(for household: Household) async throws -> CKShare {
        if let share = existingShare(for: household) { return share }
        let (_, share, _) = try await container.share([household], to: nil)
        share[CKShare.SystemFieldKey.title] = household.displayName as CKRecordValue
        share.publicPermission = .none
        if let privateStore {
            try await container.persistUpdatedShare(share, in: privateStore)
        }
        return share
    }

    /// Called when your partner taps the invite link you sent them.
    func acceptShare(_ metadata: CKShare.Metadata) async throws {
        guard let sharedStore else { return }
        try await container.acceptShareInvitations(from: [metadata], into: sharedStore)
    }

    #if DEBUG
    /// Pushes every record type to the CloudKit Development environment.
    /// Run once after changing the model, then deploy the schema to Production in the
    /// CloudKit Console before shipping.
    func initializeCloudKitSchema() throws {
        try container.initializeCloudKitSchema(options: [])
    }
    #endif
}
