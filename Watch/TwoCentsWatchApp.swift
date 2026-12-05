import SwiftUI
import CoreData

@main
struct TwoCentsWatchApp: App {
    init() {
        AppConfig.processAuthor = "watch"
        _ = PersistenceController.shared
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(\.managedObjectContext, PersistenceController.shared.container.viewContext)
        }
    }
}

struct WatchRootView: View {
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "createdAt", ascending: true)])
    private var households: FetchedResults<Household>
    @AppStorage(AppConfig.spenderNameKey, store: AppConfig.sharedDefaults) private var spenderName = ""

    var body: some View {
        NavigationStack {
            if let household = BudgetStore.preferredHousehold(from: Array(households)) {
                if spenderName.isEmpty {
                    WatchNamePicker(household: household)
                } else {
                    WatchHomeView(household: household)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "icloud.and.arrow.down").font(.title2)
                    Text("Set up Two Cents on your iPhone. Your budget appears here through iCloud.")
                        .font(.footnote).multilineTextAlignment(.center)
                }
                .padding()
            }
        }
    }
}

/// The watch keeps its own settings, so ask once whose watch this is.
private struct WatchNamePicker: View {
    let household: Household

    private var names: [String] {
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@", household)
        request.fetchLimit = 200
        let spenders = ((try? BudgetStore.context.fetch(request)) ?? []).compactMap(\.spenderName)
        return Array(Set(spenders)).sorted()
    }

    var body: some View {
        List {
            Section("Who's wearing this watch?") {
                ForEach(names, id: \.self) { name in
                    Button(name) { AppConfig.spenderName = name }
                }
                NavigationLink("Someone else") { WatchNameEntry() }
            }
        }
    }
}

private struct WatchNameEntry: View {
    @State private var name = ""
    var body: some View {
        Form {
            TextField("Your first name", text: $name)
            Button("Done") { if !name.isEmpty { AppConfig.spenderName = name } }
        }
    }
}
