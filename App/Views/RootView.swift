import SwiftUI
import CoreData

/// App-wide navigation requests from outside the view tree (links, controls, widgets).
@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()
    @Published var showAddExpense = false
    /// The selected tab, so links (twocents://tab/reports) can switch tabs.
    @Published var tab: AppTab = .budget
    /// Category to preselect when a widget opens Add Expense for one category.
    var addCategoryID: UUID?
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .quickAddRequested, object: nil, queue: .main) { _ in
            Task { @MainActor in AppRouter.shared.checkPendingQuickAdd() }
        }
    }

    /// The Control Center control and Shortcuts set a flag, then open the app.
    func checkPendingQuickAdd() {
        if AppConfig.consumePendingQuickAdd() { showAddExpense = true }
    }

    /// twocents://add opens the Add Expense sheet; a file URL (a CSV shared to the app)
    /// opens the import preview.
    func handle(_ url: URL) {
        if url.isFileURL {
            ImportCoordinator.shared.open(url)
        } else if url.scheme == "twocents", url.host == "tab",
                  let tab = AppTab(rawValue: url.lastPathComponent) {
            // Custom product page deep links, e.g. twocents://tab/reports
            self.tab = tab
        } else if url.scheme == "twocents", url.host == "add" {
            addCategoryID = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "category" }?.value.flatMap(UUID.init(uuidString:))
            showAddExpense = true
        }
    }
}

enum AppTab: String, Hashable {
    case budget, activity, people, reports, settings
}

struct RootView: View {
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "createdAt", ascending: true)])
    private var households: FetchedResults<Household>

    @AppStorage(AppConfig.spenderNameKey, store: AppConfig.sharedDefaults)
    private var spenderName = ""
    // Observed so switching budgets in Settings redraws everything.
    @AppStorage(AppConfig.selectedHouseholdKey, store: AppConfig.sharedDefaults)
    private var selectedHousehold = ""
    @ObservedObject private var joining = ShareAcceptance.shared
    @ObservedObject private var importer = ImportCoordinator.shared

    var body: some View {
        Group {
            if let scene = ScreenshotMode.scene, scene.hasPrefix("messages") {
                MessagesScreenshotView(expanded: scene == "messages-expanded")
            } else if spenderName.isEmpty {
                NameSetupView()
            } else if let household = BudgetStore.preferredHousehold(from: Array(households)) {
                MainTabView(household: household)
            } else {
                OnboardingView()
            }
        }
        .animation(.default, value: households.count)
        .overlay(alignment: .top) {
            if case .joining(let title) = joining.phase {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Joining “\(title)”…").font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.default, value: joining.phase)
        .onOpenURL { AppRouter.shared.handle($0) }
        .sheet(item: $importer.pending) { pending in
            if let household = BudgetStore.preferredHousehold(from: Array(households)) {
                ImportPreviewView(pending: pending, household: household)
            } else {
                ContentUnavailableView("Create a budget first", systemImage: "tray",
                                       description: Text("Then open the file again to import it."))
            }
        }
        .alert("Couldn't read that file", isPresented: Binding(
            get: { importer.errorMessage != nil }, set: { if !$0 { importer.errorMessage = nil } }
        )) {
            Button("OK") { importer.errorMessage = nil }
        } message: { Text(importer.errorMessage ?? "") }
        .alert("Couldn't join the budget", isPresented: Binding(
            get: { if case .failed = joining.phase { true } else { false } },
            set: { if !$0 { joining.phase = .idle } }
        )) {
            Button("OK") { joining.phase = .idle }
        } message: {
            if case .failed(let message) = joining.phase { Text(message) }
        }
    }
}

struct MainTabView: View {
    @ObservedObject var household: Household
    @State private var showingAdd = false
    @ObservedObject private var router = AppRouter.shared

    var body: some View {
        TabView(selection: $router.tab) {
            Tab("Budget", systemImage: "chart.pie.fill", value: AppTab.budget) {
                BudgetView(household: household, showingAdd: $showingAdd)
            }
            Tab("Activity", systemImage: "list.bullet.rectangle", value: AppTab.activity) {
                ActivityView(household: household, showingAdd: $showingAdd)
            }
            Tab("People", systemImage: "person.2.fill", value: AppTab.people) {
                PeopleView(household: household)
            }
            Tab("Reports", systemImage: "chart.bar.xaxis", value: AppTab.reports) {
                NavigationStack { ReportsView(household: household) }
            }
            Tab("Settings", systemImage: "gearshape.fill", value: AppTab.settings) {
                SettingsView(household: household)
            }
        }
        .sheet(isPresented: $showingAdd) {
            ExpenseEditorView(household: household, initialCategoryID: router.addCategoryID)
                .onDisappear { router.addCategoryID = nil }
        }
        .onChange(of: router.showAddExpense, initial: true) { _, show in
            if show { showingAdd = true; router.showAddExpense = false }
        }
        .task {
            if ScreenshotMode.scene == "import",
               let result = try? TransactionImporter.parse(ScreenshotMode.demoImportCSV) {
                ImportCoordinator.shared.pending = .init(result: result, fileName: "Apple Card")
                return
            }
            if ScreenshotMode.isActive { return }
            await BudgetNotifier.requestAuthorizationIfNeeded()
            await AppleCardImporter.checkInBackground()
        }
    }
}

struct NameSetupView: View {
    @State private var name = ""

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "person.2.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(.tint)
            Text("What's your name?")
                .font(.title.bold())
            Text("It shows next to the expenses you log, so you both know who spent what.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            TextField("Your first name", text: $name)
                .textContentType(.givenName)
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .submitLabel(.continue)
                .onSubmit(save)
            Button("Continue", action: save)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Spacer()
        }
        .padding(32)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        AppConfig.spenderName = trimmed
    }
}

struct OnboardingView: View {
    @State private var budgetName = "Our Budget"
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                Image(systemName: "dollarsign.circle.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(.tint)
                    .padding(.top, 48)

                VStack(spacing: 8) {
                    Text("Start your budget")
                        .font(.largeTitle.bold())
                    Text("Set it up once, then invite your spouse. You'll both see every expense as it's added, here and in Messages.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Budget name").font(.subheadline.weight(.semibold))
                    TextField("Our Budget", text: $budgetName)
                        .textFieldStyle(.roundedBorder)
                }

                Button {
                    do {
                        _ = try BudgetStore.createHousehold(name: budgetName.nilIfEmpty ?? "Our Budget")
                    } catch {
                        self.error = error.localizedDescription
                    }
                } label: {
                    Text("Create Budget").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                GroupBox {
                    Label {
                        Text("**Joining your spouse's budget?** Open the invite link they sent you. Their budget will show up here by itself, so there's no need to create one.")
                    } icon: {
                        Image(systemName: "envelope.open.fill")
                    }
                    .font(.callout)
                }

                if let error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .padding(24)
        }
    }
}

#Preview {
    RootView()
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
}
