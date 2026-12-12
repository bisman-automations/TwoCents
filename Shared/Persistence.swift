import CoreData
import CloudKit

/// Core Data + CloudKit stack with two stores:
/// - **private**: records you own, in your private iCloud database. The person who creates
///   the budget keeps it here and shares it.
/// - **shared**: records other people have shared with you. Your spouse's copy of the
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
    static let shared = PersistenceController(inMemory: ScreenshotMode.isActive || AppConfig.isRunningTests)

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
    private var eventObserver: NSObjectProtocol?
    private var historyTokenKey: String { "historyToken.\(AppConfig.processAuthor)" }

    init(inMemory: Bool = false) {
        container = NSPersistentCloudKitContainer(name: "TwoCents", managedObjectModel: BudgetModel.shared)

        // Schema setup mode works in a throwaway folder so it never touches real data.
        let folder = SchemaSetup.isActive
            ? FileManager.default.temporaryDirectory.appendingPathComponent("schema-setup-\(UUID().uuidString)", isDirectory: true)
            : AppConfig.containerURL.appendingPathComponent("Stores", isDirectory: true)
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

        let migration = Self.stagedMigrationManager()
        for description in [privateDescription, sharedDescription] {
            description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
            description.shouldMigrateStoreAutomatically = true
            description.shouldInferMappingModelAutomatically = true
            description.setOption(migration, forKey: NSPersistentStoreStagedMigrationManagerOptionKey)
        }

        container.persistentStoreDescriptions = [privateDescription, sharedDescription]
        let privateURL = privateDescription.url
        let sharedURL = sharedDescription.url

        var failed: [NSPersistentStoreDescription] = []
        container.loadPersistentStores { description, error in
            if let error {
                print("Store \(description.url?.lastPathComponent ?? "?") failed to load: \(error)")
                failed.append(description)
            }
        }

        // Safety net: if a store can't be opened or migrated, delete the local copy and
        // load a fresh one. Everything is in iCloud, so CloudKit downloads it again.
        let coordinator = container.persistentStoreCoordinator
        let retry = failed.filter { $0.type != NSInMemoryStoreType && $0.url != nil }
        if !retry.isEmpty {
            for description in retry {
                try? coordinator.destroyPersistentStore(at: description.url!, type: .sqlite)
                print("Recreating \(description.url!.lastPathComponent); its data will download from iCloud again.")
            }
            // Load through the container again (not the coordinator) so CloudKit mirroring
            // is set up for the fresh stores.
            container.persistentStoreDescriptions = retry
            container.loadPersistentStores { description, error in
                if let error {
                    assertionFailure("Couldn't recreate store \(description.url?.lastPathComponent ?? "?"): \(error)")
                }
            }
            container.persistentStoreDescriptions = [privateDescription, sharedDescription]
        }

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
        if !inMemory { observeCloudKitEvents() }
    }

    // MARK: - Migration

    /// Upgrades stores created by older app versions, one model version at a time.
    /// The models are built in code, so each stage names its source and destination model
    /// explicitly; Core Data infers the (lightweight) mapping.
    static func stagedMigrationManager() -> NSStagedMigrationManager {
        func reference(_ model: NSManagedObjectModel) -> NSManagedObjectModelReference {
            NSManagedObjectModelReference(model: model, versionChecksum: model.versionChecksum)
        }
        let v1 = reference(BudgetModel.v1), v2 = reference(BudgetModel.v2)
        let v3 = reference(BudgetModel.v3), v4 = reference(BudgetModel.v4)
        let v5 = reference(BudgetModel.v5), v6 = reference(BudgetModel.shared)
        // Each stage only adds entities and attributes, so no custom handlers are needed.
        return NSStagedMigrationManager([
            NSCustomMigrationStage(migratingFrom: v1, to: v2),
            NSCustomMigrationStage(migratingFrom: v2, to: v3),
            NSCustomMigrationStage(migratingFrom: v3, to: v4),
            NSCustomMigrationStage(migratingFrom: v4, to: v5),
            NSCustomMigrationStage(migratingFrom: v5, to: v6),
        ])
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
        // Expenses that just arrived from iCloud (logged on another device).
        var arrived: [NSManagedObjectID] = []
        context.performAndWait {
            for transaction in foreign where (transaction.author ?? "").contains("CloudKit") {
                for change in transaction.changes ?? [] where change.changeType == .insert
                    && change.changedObjectID.entity.name == "Expense" {
                    arrived.append(change.changedObjectID)
                }
            }
        }
        let viewContext = container.viewContext
        viewContext.perform {
            for transaction in foreign {
                viewContext.mergeChanges(fromContextDidSave: transaction.objectIDNotification())
            }
        }
        Task { @MainActor in
            BudgetStore.refreshSnapshot()
            BudgetNotifier.expensesArrived(arrived)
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
    ///
    /// Checks the iCloud account first, waits for CloudKit setup to finish on a fresh
    /// install (sharing fails if it's called before that), and retries once, because the
    /// first share on a new install sometimes fails while the zone is still being created.
    func share(for household: Household) async throws -> CKShare {
        if let share = existingShare(for: household) { return share }

        let status = try await cloudKitContainer.accountStatus()
        guard status == .available else { throw SharingError.account(status) }

        if !(await waitForSetup(timeout: 30)) {
            if let failure = syncStatus.lastSetupError { throw SharingError.setupFailed(failure) }
        }

        do {
            return try await createShare(for: household)
        } catch {
            try? await Task.sleep(for: .seconds(3))
            return try await createShare(for: household)
        }
    }

    private func createShare(for household: Household) async throws -> CKShare {
        let (_, share, _) = try await container.share([household], to: nil)
        share[CKShare.SystemFieldKey.title] = household.displayName as CKRecordValue
        share.publicPermission = .none
        if let privateStore {
            try await container.persistUpdatedShare(share, in: privateStore)
        }
        return share
    }

    // MARK: - Sync status

    /// The latest CloudKit setup, import and export results, shown in Settings → iCloud Sync.
    let syncStatus = SyncStatus()

    /// True once CloudKit setup has succeeded for the private store.
    private func waitForSetup(timeout: TimeInterval) async -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline {
            if syncStatus.privateSetupSucceeded { return true }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return syncStatus.privateSetupSucceeded
    }

    private func observeCloudKitEvents() {
        eventObserver = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: container,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.endDate != nil else { return }
            let store = event.storeIdentifier == self.sharedStore?.identifier ? "Shared" : "Private"
            self.syncStatus.record(event, store: store)
        }
    }

    /// A readable explanation of a Core Data / CloudKit error, including the underlying
    /// cause, which the bare "Cocoa error 134xxx" message leaves out.
    static func describe(_ error: Error) -> String {
        if let sharing = error as? SharingError { return sharing.localizedDescription }
        let ns = error as NSError
        var lines: [String] = []
        if let reason = ns.userInfo[NSLocalizedFailureReasonErrorKey] as? String { lines.append(reason) }
        if let ckError = error as? CKError {
            lines.append("iCloud: \(ckError.localizedDescription)")
            if let partial = ckError.partialErrorsByItemID?.values.first {
                lines.append("Detail: \(partial.localizedDescription)")
            }
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            lines.append("Cause: \(underlying.localizedDescription) (\(underlying.domain) \(underlying.code))")
        }
        if lines.isEmpty { lines.append(ns.localizedDescription) }
        lines.append("Code: \(ns.domain) \(ns.code)")
        return lines.joined(separator: "\n\n")
    }

    /// Deletes a budget you own (for everyone it's shared with), or leaves a budget that
    /// was shared with you. Shared budgets live in their own CloudKit zone, so the whole
    /// zone is purged; an unshared budget is deleted like any other object.
    @MainActor
    func deleteOrLeave(_ household: Household) async throws {
        let wasSelected = AppConfig.selectedHouseholdID == household.id?.uuidString
        if let share = existingShare(for: household), let store = household.objectID.persistentStore {
            try await container.purgeObjectsAndRecordsInZone(with: share.recordID.zoneID, in: store)
            container.viewContext.refreshAllObjects()
        } else {
            container.viewContext.delete(household)
            try container.viewContext.save()
        }
        if wasSelected { AppConfig.selectedHouseholdID = nil }
        BudgetStore.refreshSnapshot()
        NotificationCenter.default.post(name: .budgetDataChanged, object: nil)
    }

    /// Households in the shared store, i.e. budgets someone else shared with you.
    @MainActor
    func sharedHouseholds() -> [Household] {
        guard let sharedStore else { return [] }
        let request = Household.request()
        request.affectedStores = [sharedStore]
        return (try? container.viewContext.fetch(request)) ?? []
    }

    /// Removes someone from a budget you own. They lose access; your data stays.
    @MainActor
    func removeParticipant(_ participant: CKShare.Participant, from household: Household) async throws {
        guard let share = existingShare(for: household), let privateStore else { return }
        share.removeParticipant(participant)
        try await container.persistUpdatedShare(share, in: privateStore)
    }

    /// Called when your spouse taps the invite link you sent them.
    func acceptShare(_ metadata: CKShare.Metadata) async throws {
        guard let sharedStore else { return }
        try await container.acceptShareInvitations(from: [metadata], into: sharedStore)
    }

    #if DEBUG
    /// Pushes every record type to the CloudKit Development environment, including the
    /// system `cloudkit.share` type that only appears once a share has been saved.
    /// Run after changing the model (or use scripts/setup-cloudkit-schema.sh), then
    /// deploy the schema to Production in the CloudKit Console before shipping.
    @MainActor
    func initializeCloudKitSchema() async throws {
        // This call blocks until CloudKit answers, which can take a while. Run it off the
        // main thread so iOS doesn't kill the app as unresponsive (signal 9) during launch.
        nonisolated(unsafe) let container = self.container
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try container.initializeCloudKitSchema(options: [])
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        // Save a temporary share so cloudkit.share exists in the Development schema,
        // then delete its zone and the temporary household again.
        guard let privateStore else { throw CocoaError(.persistentStoreOpen) }
        _ = await waitForSetup(timeout: 60)
        let context = container.viewContext
        let temporary = BudgetStore.makeHousehold(name: "Schema setup (temporary)", in: context, store: privateStore)
        try context.save()
        let (_, share, _) = try await container.share([temporary], to: nil)
        try await container.purgeObjectsAndRecordsInZone(with: share.recordID.zoneID, in: privateStore)
    }
    #endif
}
