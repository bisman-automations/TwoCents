import CloudKit
import CoreData
import Foundation

/// Why inviting a spouse couldn't start, in words a person can act on.
enum SharingError: LocalizedError {
    case account(CKAccountStatus)
    case setupFailed(String)

    var errorDescription: String? {
        switch self {
        case .account(.noAccount):
            "You're not signed in to iCloud. Sign in under Settings → [your name] on this iPhone, then try again."
        case .account(.restricted):
            "iCloud is restricted on this iPhone (for example by Screen Time or a device profile)."
        case .account(.temporarilyUnavailable):
            "iCloud is temporarily unavailable. Open Settings → [your name] to finish signing in, then try again."
        case .account:
            "Two Cents couldn't reach your iCloud account. Check that iCloud is on and you're online."
        case .setupFailed(let detail):
            "iCloud sync hasn't finished setting up on this iPhone, so sharing can't start yet.\n\n\(detail)"
        }
    }
}

/// Keeps the latest CloudKit setup, import and export result for each store.
final class SyncStatus: ObservableObject, @unchecked Sendable {
    struct Entry: Identifiable, Hashable {
        var id: String { "\(store)-\(type)" }
        let store: String
        let type: String
        let succeeded: Bool
        let date: Date
        let error: String?
    }

    @Published private(set) var entries: [String: Entry] = [:]

    var privateSetupSucceeded: Bool { entries["Private-Setup"]?.succeeded == true }
    var lastSetupError: String? {
        entries.values.filter { $0.type == "Setup" && !$0.succeeded }.first?.error
    }

    var sorted: [Entry] {
        entries.values.sorted { ($0.store, $0.type) < ($1.store, $1.type) }
    }

    func record(_ event: NSPersistentCloudKitContainer.Event, store: String) {
        let type: String
        switch event.type {
        case .setup: type = "Setup"
        case .import: type = "Import"
        case .export: type = "Export"
        @unknown default: type = "Other"
        }
        let entry = Entry(store: store, type: type, succeeded: event.succeeded,
                          date: event.endDate ?? .now,
                          error: event.error.map { PersistenceController.describe($0) })
        entries[entry.id] = entry
    }
}
