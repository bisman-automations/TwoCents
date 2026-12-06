import SwiftUI
import CloudKit
import BackgroundTasks

@main
struct TwoCentsApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    init() {
        AppConfig.processAuthor = "app"
        _ = PersistenceController.shared
        if ScreenshotMode.isActive {
            MainActor.assumeIsolated { ScreenshotMode.seed() }
        }
        #if DEBUG
        if SchemaSetup.isActive {
            Task { @MainActor in exit(await SchemaSetup.run() ? 0 : 1) }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.managedObjectContext, PersistenceController.shared.container.viewContext)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                RecurringBills.postDue()
                BudgetStore.refreshSnapshot()
                BudgetNotifier.scheduleMonthSummary()
                AppRouter.shared.checkPendingQuickAdd()
                BudgetShortcuts.updateAppShortcutParameters()
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Lets CloudKit wake the app with silent pushes when your spouse adds something,
        // so the widget stays current.
        application.registerForRemoteNotifications()
        BackgroundRefresh.register()
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        BackgroundRefresh.schedule()
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

/// Receives the iCloud share invitation when your spouse taps the link you sent.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            accept(metadata)
        }
    }

    func windowScene(_ windowScene: UIWindowScene,
                     userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        accept(cloudKitShareMetadata)
    }

    private func accept(_ metadata: CKShare.Metadata) {
        Task { @MainActor in ShareAcceptance.shared.accept(metadata) }
    }
}

/// A few times a day iOS wakes the app to add due recurring bills, check category alerts
/// and refresh the widget, even if Two Cents hasn't been opened.
enum BackgroundRefresh {
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "twocents") + ".refresh" }

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            schedule()
            Task { @MainActor in
                RecurringBills.postDue()
                BudgetStore.refreshSnapshot()
                task.setTaskCompleted(success: true)
            }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date.now.addingTimeInterval(4 * 3600)
        Task { try? await BGTaskScheduler.shared.submitTaskRequest(request) }
    }
}

