import Foundation

/// CloudKit schema setup mode, used by scripts/setup-cloudkit-schema.sh.
/// Launching a Debug build with `-initializeCloudKitSchema` creates every record type in
/// the Development environment (including cloudkit.share) using a throwaway store, prints
/// the result and quits. Release builds ignore the flag.
enum SchemaSetup {
    #if DEBUG
    static let isActive = ProcessInfo.processInfo.arguments.contains("-initializeCloudKitSchema")

    @MainActor
    static func run() async -> Bool {
        // Let the app finish launching before starting the long-running setup.
        try? await Task.sleep(for: .seconds(2))
        print("TWOCENTS: initializing the CloudKit Development schema…")
        do {
            try await PersistenceController.shared.initializeCloudKitSchema()
            print("TWOCENTS: record types created; creating the share type…")
            print("TWOCENTS_SCHEMA_OK")
            return true
        } catch {
            print("TWOCENTS_SCHEMA_FAILED: \(PersistenceController.describe(error))")
            return false
        }
    }
    #else
    static let isActive = false
    #endif
}
