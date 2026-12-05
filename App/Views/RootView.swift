import SwiftUI
import CoreData

struct RootView: View {
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "createdAt", ascending: true)])
    private var households: FetchedResults<Household>

    @AppStorage(AppConfig.spenderNameKey, store: AppConfig.sharedDefaults)
    private var spenderName = ""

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
    }
}

struct MainTabView: View {
    @ObservedObject var household: Household
    @State private var showingAdd = false

    var body: some View {
        TabView {
            Tab("Budget", systemImage: "chart.pie.fill") {
                BudgetView(household: household, showingAdd: $showingAdd)
            }
            Tab("Activity", systemImage: "list.bullet.rectangle") {
                ActivityView(household: household, showingAdd: $showingAdd)
            }
            Tab("People", systemImage: "person.2.fill") {
                PeopleView(household: household)
            }
            Tab("Settings", systemImage: "gearshape.fill") {
                SettingsView(household: household)
            }
        }
        .sheet(isPresented: $showingAdd) {
            ExpenseEditorView(household: household)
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
                    Text("Set it up once, then invite your partner. You'll both see every expense as it's added, here and in Messages.")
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
                        Text("**Joining your partner's budget?** Open the invite link they sent you. Their budget will show up here by itself, so there's no need to create one.")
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
