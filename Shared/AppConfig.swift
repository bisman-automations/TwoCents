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

    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static var containerURL: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static let spenderNameKey = "spenderName"

    /// The name shown on expenses this person logs ("Donavan", "Gianna", …).
    /// Stored per device, so each partner sets their own.
    static var spenderName: String {
        get { sharedDefaults.string(forKey: spenderNameKey) ?? "" }
        set { sharedDefaults.set(newValue, forKey: spenderNameKey) }
    }
}
