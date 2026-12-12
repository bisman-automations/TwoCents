import SwiftUI
import CloudKit
import CoreData
import AppKit

/// Two Cents → Settings… (⌘,)
struct MacSettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { MacGeneralSettings() }
            Tab("Sharing", systemImage: "person.2") { MacSharingSettings() }
            Tab("Merchants", systemImage: "storefront") {
                CurrentHousehold { household in NavigationStack { MerchantsView(household: household) } }
            }
            Tab("Features", systemImage: "switch.2") {
                CurrentHousehold { household in NavigationStack { FeaturesSettingsView(household: household) } }
            }
            Tab("Reset", systemImage: "arrow.counterclockwise") {
                CurrentHousehold { household in
                    NavigationStack {
                        ResetView(household: household)
                            .toolbar {
                                NavigationLink("Set Up from a Spreadsheet…") { SpreadsheetSetupView(household: household) }
                            }
                    }
                }
            }
            Tab("Notifications", systemImage: "bell.badge") { MacNotificationSettings() }
            Tab("iCloud Sync", systemImage: "icloud") {
                NavigationStack { SyncStatusView() }
            }
            Tab("About", systemImage: "info.circle") {
                NavigationStack { AboutView() }
            }
        }
        .frame(width: 560, height: 520)
        .environment(\.managedObjectContext, PersistenceController.shared.container.viewContext)
    }
}

/// The budget currently shown in the main window, or nil before one exists.
private struct CurrentHousehold<Content: View>: View {
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "createdAt", ascending: true)])
    private var households: FetchedResults<Household>
    @AppStorage(AppConfig.selectedHouseholdKey, store: AppConfig.sharedDefaults) private var selected = ""
    @ViewBuilder let content: (Household) -> Content

    var body: some View {
        if let household = BudgetStore.preferredHousehold(from: Array(households)) {
            content(household).id(household.objectID)
        } else {
            ContentUnavailableView("No budget yet", systemImage: "icloud.and.arrow.down",
                                   description: Text("Your budget appears here once iCloud brings it over from your iPhone."))
        }
    }
}

// MARK: - General

private struct MacGeneralSettings: View {
    @AppStorage(AppConfig.spenderNameKey, store: AppConfig.sharedDefaults) private var spenderName = ""

    var body: some View {
        Form {
            Section("You") {
                TextField("Your name", text: $spenderName)
                Text("Shown next to the expenses you log. Use the same name as on your iPhone.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            CurrentHousehold { household in BudgetNameField(household: household) }
            Section("Budgets") {
                BudgetsListView()
                    .frame(minHeight: 120)
            }
        }
        .formStyle(.grouped)
    }
}

private struct BudgetNameField: View {
    @ObservedObject var household: Household
    @State private var name = ""

    var body: some View {
        Section("This Budget") {
            TextField("Budget name", text: $name)
                .onSubmit(save)
                .disabled(!PersistenceController.shared.canEdit(household))
        }
        .onAppear { name = household.displayName }
        .onDisappear(perform: save)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != household.displayName else { return }
        household.name = trimmed
        try? BudgetStore.save()
    }
}

// MARK: - Sharing

private struct MacSharingSettings: View {
    var body: some View {
        CurrentHousehold { household in MacSharingForm(household: household) }
    }
}

private struct MacSharingForm: View {
    @ObservedObject var household: Household
    @State private var people: [SharePerson] = []
    @State private var removingPerson: SharePerson?
    @State private var isSharing = false
    @State private var errorMessage: String?
    @State private var anchor: NSView?

    private var persistence: PersistenceController { .shared }
    private var isOwner: Bool { persistence.isOwner(of: household) }

    var body: some View {
        let spouses = people.filter { !$0.isOwner }
        Form {
            Section {
                if isOwner {
                    if spouses.isEmpty {
                        Button {
                            Task { await invite() }
                        } label: {
                            Label("Invite Spouse…", systemImage: "person.crop.circle.badge.plus")
                        }
                        .disabled(isSharing)
                        .background(AnchorView(view: $anchor))
                    } else {
                        ForEach(spouses) { person in
                            HStack {
                                Image(systemName: person.isPending ? "person.badge.clock" : "person.fill.checkmark")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(person.name)
                                    Text(person.statusText).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Remove", role: .destructive) { removingPerson = person }
                            }
                        }
                    }
                } else if let owner = people.first(where: \.isOwner) {
                    Label("Shared by \(owner.name)", systemImage: "person.2.fill")
                }
            } header: {
                Text(household.displayName)
            } footer: {
                Group {
                    if !isOwner {
                        Text("To leave this budget, right-click it in General → Budgets.")
                    } else if spouses.isEmpty {
                        Text("Invite one person, your spouse. Once they open the invite, you'll both see the same budget through iCloud.")
                    } else {
                        Text("A budget is shared between the two of you. To invite someone else, remove \(spouses[0].name) first.")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: loadParticipants)
        .onReceive(NotificationCenter.default.publisher(for: .budgetDataChanged)) { _ in loadParticipants() }
        .confirmationDialog("Remove \(removingPerson?.name ?? "")?", isPresented: Binding(
            get: { removingPerson != nil }, set: { if !$0 { removingPerson = nil } }
        )) {
            Button("Remove", role: .destructive) {
                guard let person = removingPerson else { return }
                Task {
                    do {
                        try await persistence.removeParticipant(person.participant, from: household)
                        loadParticipants()
                    } catch {
                        errorMessage = PersistenceController.describe(error)
                    }
                }
            }
        } message: {
            Text("They'll lose access to this budget on their devices. Your data stays as it is.")
        }
        .alert("Something went wrong", isPresented: .constant(errorMessage != nil)) {
            Button("OK") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func loadParticipants() {
        guard let share = persistence.existingShare(for: household) else { people = []; return }
        let me = share.currentUserParticipant
        people = share.participants
            .filter { $0.acceptanceStatus != .removed }
            .map { SharePerson(participant: $0, isMe: $0 == me) }
    }

    /// Opens the system share picker (Messages, Mail, Copy Link) for the budget's iCloud share.
    @MainActor
    private func invite() async {
        isSharing = true
        defer { isSharing = false }
        do {
            let share = try await persistence.share(for: household)
            let provider = NSItemProvider()
            provider.registerCKShare(share, container: persistence.cloudKitContainer,
                                     allowedSharingOptions: CKAllowedSharingOptions(
                                        allowedParticipantPermissionOptions: .readWrite,
                                        allowedParticipantAccessOptions: .specifiedRecipientsOnly))
            guard let anchor else { return }
            NSSharingServicePicker(items: [provider])
                .show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        } catch {
            errorMessage = PersistenceController.describe(error)
        }
    }
}

/// Gives the share picker an AppKit view to point at.
private struct AnchorView: NSViewRepresentable {
    @Binding var view: NSView?
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { self.view = view }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Notifications

private struct MacNotificationSettings: View {
    @State private var refresh = false

    var body: some View {
        Form {
            Section {
                ForEach(BudgetNotifier.Kind.allCases) { kind in
                    Toggle(kind.title, isOn: Binding(
                        get: { _ = refresh; return BudgetNotifier.isEnabled(kind) },
                        set: { BudgetNotifier.setEnabled(kind, $0); refresh.toggle() }))
                }
            } footer: {
                Text("macOS asks once whether Two Cents may show notifications. You can change that in System Settings → Notifications.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
