import Foundation

/// Identifiers and small settings shared by the app, the Messages extension and the widget.
/// The identifiers come from Info.plist keys that project.yml fills in from build settings,
/// so they only need to be changed in one place.
enum AppConfig {
    static let appGroupID: String =
        Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String ?? "group.com.bismanautomations.twocents"

    static let cloudContainerID: String =
        Bundle.main.object(forInfoDictionaryKey: "CloudContainerID") as? String ?? "iCloud.com.bismanautomations.twocents"

    /// Which process is writing, recorded on Core Data transactions so each process can
    /// merge changes made by the others.
    nonisolated(unsafe) static var processAuthor = "app"

    /// True when the app is hosting unit tests (no iCloud, in-memory data).
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static var containerURL: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static let spenderNameKey = "spenderName"
    static let selectedHouseholdKey = "selectedHouseholdID"

    /// The budget to show when more than one is on this iPhone (for example your own
    /// and one your spouse shared with you). nil means pick automatically.
    static var selectedHouseholdID: String? {
        get { sharedDefaults.string(forKey: selectedHouseholdKey).flatMap { $0.isEmpty ? nil : $0 } }
        set { sharedDefaults.set(newValue ?? "", forKey: selectedHouseholdKey) }
    }

    /// The name shown on expenses this person logs ("Donavan", "Gianna", …).
    /// Stored per device, so each spouse sets their own.
    static var spenderName: String {
        get { sharedDefaults.string(forKey: spenderNameKey) ?? "" }
        set { sharedDefaults.set(newValue, forKey: spenderNameKey) }
    }
}
