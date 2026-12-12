import SwiftUI
import CloudKit
import AppKit

@main
struct TwoCentsMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    init() {
        AppConfig.processAuthor = "mac"
        _ = PersistenceController.shared
        #if DEBUG
        // scripts/setup-cloudkit-schema.sh: create the Development schema, print the result, quit.
        if SchemaSetup.isActive {
            Task { @MainActor in exit(await SchemaSetup.run() ? 0 : 1) }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            MacRootView()
                .environment(\.managedObjectContext, PersistenceController.shared.container.viewContext)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 1040, height: 700)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                RecurringBills.postDue()
                BudgetStore.refreshSnapshot()
                BudgetNotifier.scheduleMonthSummary()
            }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Expense") { MacRouter.shared.showAddExpense = true }
                    .keyboardShortcut("n")
                Button("Import Transactions…") { MacRouter.shared.showFileImporter = true }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
            }
        }

        Settings {
            MacSettingsView()
        }
    }
}

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Lets CloudKit push changes from the iPhones while the app is open.
        NSApplication.shared.registerForRemoteNotifications()
    }

    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        Task { @MainActor in ShareAcceptance.shared.accept(metadata) }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls where url.isFileURL { ImportCoordinator.shared.open(url) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
final class MacRouter: ObservableObject {
    static let shared = MacRouter()
    @Published var showAddExpense = false
    @Published var showFileImporter = false
}
