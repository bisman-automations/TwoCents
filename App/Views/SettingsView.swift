import SwiftUI
import CloudKit
import CoreData
import UIKit

struct SettingsView: View {
    @ObservedObject var household: Household
    @AppStorage(AppConfig.spenderNameKey, store: AppConfig.sharedDefaults) private var spenderName = ""
    @State private var budgetName = ""
    @State private var people: [SharePerson] = []
    @State private var removingPerson: SharePerson?
    @State private var isSharing = false
    @State private var errorMessage: String?
    @State private var confirmingRemoval = false

    private var persistence: PersistenceController { .shared }
    private var isOwner: Bool { persistence.isOwner(of: household) }

    var body: some View {
        NavigationStack {
            Form {
                Section("You") {
                    TextField("Your name", text: $spenderName)
                }

                Section("Budget") {
                    TextField("Budget name", text: $budgetName)
                        .onSubmit { rename() }
                        .disabled(!persistence.canEdit(household))
                }

                sharingSection

                Section("Planning") {
                    NavigationLink("Categories & Limits") { CategoryListView(household: household) }
                    NavigationLink("Recurring Bills") { RecurringBillsView(household: household) }
                    NavigationLink("Budgets") { BudgetsListView() }
                }

                Section("iCloud") {
                    NavigationLink { SyncStatusView() } label: {
                        Label("iCloud Sync", systemImage: "icloud")
                    }
                }

                Section {
                    ImportTransactionsButton()
                } header: {
                    Text("Import")
                } footer: {
                    Text("In Wallet, open Apple Card → Card Balance → Export Transactions, choose CSV, then share it to Two Cents. Most bank CSV exports work too.")
                }

                Section("Notifications") {
                    ForEach(BudgetNotifier.Kind.allCases) { kind in
                        Toggle(kind.title, isOn: Binding(
                            get: { BudgetNotifier.isEnabled(kind) },
                            set: { BudgetNotifier.setEnabled(kind, $0) }))
                    }
                }

                Section("Automation") {
                    NavigationLink { AutomationGuideView() } label: {
                        Label("Siri, Shortcuts & Apple Wallet", systemImage: "wand.and.stars")
                    }
                    NavigationLink { MessagesGuideView() } label: {
                        Label("Using it in Messages", systemImage: "message.fill")
                    }
                }

                Section {
                    Link("Privacy Policy", destination: URL(string: "https://github.com/bisman-automations/TwoCents/blob/main/PRIVACY.md")!)
                } footer: {
                    Text("Your budget is stored only in your iCloud account and the accounts you share it with. The developer can't see it.")
                }

                Section {
                    Button(role: .destructive) { confirmingRemoval = true } label: {
                        Label(isOwner ? "Delete This Budget" : "Leave This Budget",
                              systemImage: isOwner ? "trash" : "rectangle.portrait.and.arrow.right")
                    }
                }

                #if DEBUG
                Section("Developer") {
                    Button("Initialize CloudKit Schema") {
                        Task {
                            do { try await persistence.initializeCloudKitSchema() }
                            catch { errorMessage = PersistenceController.describe(error) }
                        }
                    }
                }
                #endif
            }
            .navigationTitle("Settings")
            .onAppear {
                budgetName = household.displayName
                loadParticipants()
            }
            .onReceive(NotificationCenter.default.publisher(for: .budgetDataChanged)) { _ in loadParticipants() }
            .budgetRemovalDialog(for: confirmingRemoval ? household : nil,
                                 isPresented: $confirmingRemoval) { errorMessage = $0 }
            .alert("Something went wrong", isPresented: .constant(errorMessage != nil)) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func rename() {
        household.name = budgetName
        try? BudgetStore.save()
    }

    /// A budget is shared by exactly two people. The owner can invite one spouse; once
    /// someone is invited or has joined, inviting is replaced by removing that person.
    @ViewBuilder
    private var sharingSection: some View {
        let spouses = people.filter { !$0.isOwner }
        Section {
            if isOwner {
                if spouses.isEmpty {
                    Button {
                        Task { await presentSharing() }
                    } label: {
                        Label("Invite Spouse", systemImage: "person.crop.circle.badge.plus")
                    }
                    .disabled(isSharing)
                } else {
                    ForEach(spouses) { person in
                        HStack {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(person.name)
                                    Text(person.statusText).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: person.isPending ? "person.badge.clock" : "person.fill.checkmark")
                            }
                            Spacer()
                            Button("Remove", role: .destructive) { removingPerson = person }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            } else if let owner = people.first(where: \.isOwner) {
                Label("Shared by \(owner.name)", systemImage: "person.2.fill")
            }
        } header: {
            Text("Sharing")
        } footer: {
            if !isOwner {
                Text("You can leave this budget at the bottom of Settings.")
            } else if spouses.isEmpty {
                Text("Invite one person, your spouse, over Messages. Once they open the invite, you'll both see the same budget through iCloud.")
            } else if spouses.count > 1 {
                Text("A budget is shared between two people. Remove anyone who shouldn't have access.")
                    .foregroundStyle(.orange)
            } else {
                Text("A budget is shared between the two of you. To invite someone else, remove \(spouses[0].name) first.")
            }
        }
        .confirmationDialog("Remove \(removingPerson?.name ?? "")?", isPresented: Binding(
            get: { removingPerson != nil }, set: { if !$0 { removingPerson = nil } }
        ), titleVisibility: .visible) {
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
    }

    private func loadParticipants() {
        guard let share = persistence.existingShare(for: household) else { people = []; return }
        let me = share.currentUserParticipant
        people = share.participants
            .filter { $0.acceptanceStatus != .removed }
            .map { SharePerson(participant: $0, isMe: $0 == me) }
    }

    @MainActor
    private func presentSharing() async {
        isSharing = true
        defer { isSharing = false }
        do {
            let share = try await persistence.share(for: household)
            CloudSharingPresenter.present(share: share, container: persistence.cloudKitContainer,
                                          title: household.displayName) { loadParticipants() }
        } catch {
            errorMessage = PersistenceController.describe(error)
        }
    }
}

/// Presents Apple's iCloud sharing sheet (invite via Messages, manage participants, stop sharing).
@MainActor
enum CloudSharingPresenter {
    private static var delegate: Delegate?

    static func present(share: CKShare, container: CKContainer, title: String, onChange: @escaping () -> Void) {
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowReadWrite, .allowPrivate]
        let delegate = Delegate(title: title, onChange: onChange)
        self.delegate = delegate
        controller.delegate = delegate
        controller.modalPresentationStyle = .formSheet
        topViewController()?.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    private final class Delegate: NSObject, UICloudSharingControllerDelegate {
        let title: String
        let onChange: () -> Void
        init(title: String, onChange: @escaping () -> Void) { self.title = title; self.onChange = onChange }

        func itemTitle(for csc: UICloudSharingController) -> String? { title }

        func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
            print("Share failed: \(error)")
        }

        func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) {
            DispatchQueue.main.async { self.onChange() }
        }

        func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
            DispatchQueue.main.async { self.onChange() }
        }
    }
}

struct CategoryListView: View {
    let household: Household
    @FetchRequest private var categories: FetchedResults<BudgetCategory>
    @State private var editing: BudgetCategory?
    @State private var adding = false
    @State private var overallText = ""
    @FocusState private var overallFocused: Bool

    init(household: Household) {
        self.household = household
        _categories = FetchRequest(sortDescriptors: [NSSortDescriptor(key: "sortOrder", ascending: true)],
                                   predicate: NSPredicate(format: "household == %@ AND isArchived == NO AND name != %@",
                                                          household, Household.overallBudgetMarker))
    }

    private var categoryTotal: Int64 { categories.reduce(Int64(0)) { $0 + $1.monthlyLimitCents } }

    var body: some View {
        List {
            Section {
                HStack {
                    Text("Overall monthly budget")
                    Spacer()
                    TextField(Money.format(categoryTotal, showCents: false), text: $overallText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .focused($overallFocused)
                        .onSubmit(saveOverall)
                }
            } header: {
                Text("Monthly Budget")
            } footer: {
                if let overall = Money.cents(from: overallText), overall > 0 {
                    let unassigned = overall - categoryTotal
                    Text(unassigned >= 0
                         ? "\(Money.format(unassigned, showCents: false)) of this isn't assigned to a category. Uncategorized spending and anything you don't plan for comes out of it. Clear the field to use the category total."
                         : "Your categories add up to \(Money.format(-unassigned, showCents: false)) more than this. Clear the field to use the category total.")
                } else {
                    Text("Optional. Set a total for the month that's higher than your categories add up to, to leave room for things you don't budget for. Without it, your budget is the category total (\(Money.format(categoryTotal, showCents: false))).")
                }
            }

            Section {
                ForEach(categories) { category in
                    Button { editing = category } label: {
                        HStack {
                            Text(category.displayEmoji)
                            Text(category.displayName).foregroundStyle(.primary)
                            if category.rolloverEnabled {
                                Image(systemName: "arrow.uturn.forward").font(.caption).foregroundStyle(.secondary)
                                    .accessibilityLabel("Rolls over")
                            }
                            Spacer()
                            Text(Money.format(category.monthlyLimitCents, showCents: false))
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                .onMove(perform: move)
                .onDelete(perform: delete)
            } header: {
                Text("Categories")
            } footer: {
                Text("Categories total: \(Money.format(categoryTotal, showCents: false))")
            }
        }
        .navigationTitle("Categories & Limits")
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { overallFocused = false }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                Button { adding = true } label: { Image(systemName: "plus") }
            }
        }
        .onAppear {
            overallText = household.overallBudgetCents.map { Money.plain($0) } ?? ""
        }
        .onChange(of: overallFocused) { _, focused in
            if !focused { saveOverall() }
        }
        .onDisappear(perform: saveOverall)
        .sheet(item: $editing) { CategoryEditorView(household: household, category: $0) }
        .sheet(isPresented: $adding) { CategoryEditorView(household: household, category: nil) }
    }

    private func saveOverall() {
        let cents = Money.cents(from: overallText)
        guard cents != household.overallBudgetCents else { return }
        try? BudgetStore.setOverallBudget(cents, for: household)
    }

    private func move(from source: IndexSet, to destination: Int) {
        var items = Array(categories)
        items.move(fromOffsets: source, toOffset: destination)
        for (index, item) in items.enumerated() { item.sortOrder = Int16(index) }
        try? BudgetStore.save()
    }

    private func delete(at offsets: IndexSet) {
        offsets.map { categories[$0] }.forEach { BudgetStore.context.delete($0) }
        try? BudgetStore.save()
        BudgetShortcuts.updateAppShortcutParameters()
    }
}

struct CategoryEditorView: View {
    let household: Household
    let category: BudgetCategory?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = ""
    @State private var limit = ""
    @State private var rollover = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Emoji", text: $emoji)
                        .onChange(of: emoji) { _, value in if value.count > 1 { emoji = String(value.suffix(1)) } }
                    TextField("Name", text: $name)
                    TextField("Monthly limit", text: $limit).keyboardType(.decimalPad)
                }
                Section {
                    Toggle("Roll over unspent money", isOn: $rollover)
                } footer: {
                    Text("What's left at the end of the month is added to next month's limit, and overspending comes out of it. Good for things you save up for, like car repairs or Christmas.")
                }
            }
            .navigationTitle(category == nil ? "New Category" : "Edit Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let category {
                    name = category.displayName
                    emoji = category.emoji ?? ""
                    limit = Money.plain(category.monthlyLimitCents)
                    rollover = category.rolloverEnabled
                }
            }
        }
    }

    private func save() {
        let cents = Money.cents(from: limit) ?? 0
        if let category {
            category.name = name
            category.emoji = emoji
            category.monthlyLimitCents = cents
            category.rolloverEnabled = rollover
            try? BudgetStore.save()
        } else if let created = try? BudgetStore.addCategory(name: name, emoji: emoji.isEmpty ? "💵" : emoji,
                                                             limitCents: cents, to: household) {
            created.rolloverEnabled = rollover
            try? BudgetStore.save()
        }
        BudgetShortcuts.updateAppShortcutParameters()
        dismiss()
    }
}

struct AutomationGuideView: View {
    var body: some View {
        List {
            Section("Siri") {
                Text("Say “Log an expense in Two Cents” or “Log Gas in Two Cents”. Siri asks for the amount and logs it.")
                Text("Ask “How much is left in Two Cents?” for what's left this month.")
            }
            Section {
                step(1, "Open the Shortcuts app → Automation → New Automation → Transaction.")
                step(2, "Choose the cards to watch, leave “When I Tap” selected, then pick Run Immediately.")
                step(3, "Create a new shortcut and add the “Log Wallet Transaction” action from Two Cents.")
                step(4, "Set Amount to the Shortcut Input's Amount, Merchant to Merchant, and Card to Card or Pass.")
            } header: {
                Text("Apple Wallet: automatic logging")
            } footer: {
                Text("Every Apple Pay tap is logged on its own. Two Cents learns which category each merchant belongs to whenever you pick one, so the next purchase there lands in the right category.")
            }
        }
        .navigationTitle("Automation")
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline).frame(width: 24, height: 24).background(.tint.opacity(0.2), in: Circle())
            Text(text)
        }
    }
}

struct MessagesGuideView: View {
    var body: some View {
        List {
            Text("Open your conversation with your spouse, tap ＋ next to the text field, and choose Two Cents.")
            Text("Log an expense: it's saved to your budget and posted as a bubble showing what's left in that category.")
            Text("Share Summary: posts this month's totals to the conversation.")
            Text("Tap any bubble to see the latest numbers.")
        }
        .navigationTitle("Messages")
    }
}

/// Shows the latest iCloud setup, import and export results, to explain sync or sharing problems.
struct SyncStatusView: View {
    @ObservedObject private var status = PersistenceController.shared.syncStatus
    @State private var account = "Checking…"

    var body: some View {
        List {
            Section("Account") {
                LabeledContent("iCloud", value: account)
            }
            Section {
                if status.sorted.isEmpty {
                    Text("No sync activity yet. Keep the app open for a moment.")
                        .foregroundStyle(.secondary)
                }
                ForEach(status.sorted) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(entry.succeeded ? .green : .orange)
                            Text("\(entry.store) \(entry.type)").font(.body.weight(.medium))
                            Spacer()
                            Text(entry.date, style: .relative).font(.caption).foregroundStyle(.secondary)
                        }
                        if let error = entry.error {
                            Text(error).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Recent activity")
            } footer: {
                Text("If sharing fails, take a screenshot of this screen. It shows what iCloud reported.")
            }
        }
        .navigationTitle("iCloud Sync")
        .task {
            let status = try? await PersistenceController.shared.cloudKitContainer.accountStatus()
            account = switch status {
            case .available: "Signed in"
            case .noAccount: "Not signed in"
            case .restricted: "Restricted"
            case .temporarilyUnavailable: "Temporarily unavailable"
            default: "Unknown"
            }
        }
    }
}

// MARK: - Budgets

/// Every budget on this iPhone: yours, and any shared with you. Tap one to switch to it;
/// swipe to delete one you own or leave one shared with you.
struct BudgetsListView: View {
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "createdAt", ascending: true)])
    private var households: FetchedResults<Household>
    @AppStorage(AppConfig.selectedHouseholdKey, store: AppConfig.sharedDefaults) private var selected = ""
    @State private var removing: Household?
    @State private var errorMessage: String?

    private var persistence: PersistenceController { .shared }

    var body: some View {
        let active = BudgetStore.preferredHousehold(from: Array(households))
        List {
            Section {
                ForEach(households) { household in
                    Button {
                        selected = household.id?.uuidString ?? ""
                        BudgetStore.refreshSnapshot()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(household.displayName).foregroundStyle(.primary)
                                Text(kind(of: household)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if household == active {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { removing = household } label: {
                            Label(persistence.isOwner(of: household) ? "Delete" : "Leave",
                                  systemImage: persistence.isOwner(of: household) ? "trash" : "rectangle.portrait.and.arrow.right")
                        }
                    }
                }
            } footer: {
                Text("Tap a budget to use it. Swipe left to delete a budget you created, or to leave one your spouse shared with you.")
            }
        }
        .navigationTitle("Budgets")
        .budgetRemovalDialog(for: removing, isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        )) { errorMessage = $0 }
        .alert("Something went wrong", isPresented: .constant(errorMessage != nil)) {
            Button("OK") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func kind(of household: Household) -> String {
        guard persistence.isOwner(of: household) else { return "Shared with you" }
        return persistence.existingShare(for: household) == nil ? "Yours" : "Yours · shared"
    }
}

extension View {
    /// Confirms and performs deleting (owner) or leaving (participant) a budget.
    func budgetRemovalDialog(for household: Household?, isPresented: Binding<Bool>,
                             onError: @escaping (String) -> Void) -> some View {
        let persistence = PersistenceController.shared
        let isOwner = household.map { persistence.isOwner(of: $0) } ?? true
        let isShared = household.flatMap { persistence.existingShare(for: $0) } != nil
        let name = household?.displayName ?? "this budget"
        let title = isOwner ? "Delete “\(name)”?" : "Leave “\(name)”?"
        let message: String = if !isOwner {
            "It will be removed from this iPhone. The person who shared it keeps it."
        } else if isShared {
            "This deletes the budget and all its expenses for you and everyone you shared it with. This can't be undone."
        } else {
            "This deletes the budget and all its expenses. This can't be undone."
        }
        return confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible) {
            Button(isOwner ? "Delete Budget" : "Leave Budget", role: .destructive) {
                guard let household else { return }
                Task { @MainActor in
                    do { try await persistence.deleteOrLeave(household) }
                    catch { onError(PersistenceController.describe(error)) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(message)
        }
    }
}

/// One person on a shared budget, as shown in Settings.
struct SharePerson: Identifiable {
    let participant: CKShare.Participant
    let isMe: Bool

    var id: String { participant.participantID }
    var isOwner: Bool { participant.role == .owner }
    var isPending: Bool { participant.acceptanceStatus == .pending }

    var name: String {
        if isMe { return "You" }
        let identity = participant.userIdentity
        if let components = identity.nameComponents {
            let name = PersonNameComponentsFormatter.localizedString(from: components, style: .default)
            if !name.isEmpty { return name }
        }
        return identity.lookupInfo?.emailAddress ?? identity.lookupInfo?.phoneNumber ?? "Your spouse"
    }

    var statusText: String {
        switch participant.acceptanceStatus {
        case .accepted: "Joined"
        case .pending: "Invited, hasn't joined yet"
        default: "Unknown status"
        }
    }
}

