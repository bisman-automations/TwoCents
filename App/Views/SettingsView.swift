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
                    NavigationLink("Merchants") { MerchantsView(household: household) }
                    NavigationLink("Recurring Bills") { RecurringBillsView(household: household) }
                    NavigationLink("Budgets") { BudgetsListView() }
                    NavigationLink { FeaturesSettingsView(household: household) } label: {
                        LabeledContent("Features", value: household.features.isEmpty ? "Off" : "\(household.features.count) on")
                    }
                    NavigationLink("Set Up from a Spreadsheet") { SpreadsheetSetupView(household: household) }
                    NavigationLink("Reset") { ResetView(household: household) }
                }

                FeatureLinksSection(household: household)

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
                    Text("In Wallet, open Apple Card → Card Balance → Export Transactions, choose CSV, then share it to Two Cents. Most bank CSV exports work too, and so do PDF statements and transaction histories from banks without a CSV export.")
                }

                AppleCardImportSection()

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
                    NavigationLink { AboutView() } label: {
                        Label("About Two Cents", systemImage: "info.circle")
                    }
                } footer: {
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")) · Privacy, help and feedback")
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
            .readableContentWidth()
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

    private var categoryTotal: Int64 {
        let income = BudgetStore.incomeTotal(in: household, month: .now)
        return categories.reduce(Int64(0)) { $0 + $1.limit(income: income) }
    }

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
                            if category.isGiving {
                                Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink)
                                    .accessibilityLabel("Giving")
                            }
                            if category.rolloverEnabled {
                                Image(systemName: "arrow.uturn.forward").font(.caption).foregroundStyle(.secondary)
                                    .accessibilityLabel("Rolls over")
                            }
                            Spacer()
                            Text(category.usesIncomePercent
                                 ? "\(category.incomePercent.formatted())% of income"
                                 : Money.format(category.monthlyLimitCents, showCents: false))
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
    @State private var usePercent = false
    @State private var percent = ""
    @State private var giving = false
    @State private var confirmingRestart = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Emoji", text: $emoji)
                        .onChange(of: emoji) { _, value in if value.count > 1 { emoji = String(value.suffix(1)) } }
                    TextField("Name", text: $name)
                }
                Section {
                    Picker("Limit", selection: $usePercent) {
                        Text("Fixed amount").tag(false)
                        Text("% of income").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if usePercent {
                        HStack {
                            TextField("10", text: $percent).keyboardType(.decimalPad)
                            Text("% of each month's income").foregroundStyle(.secondary)
                        }
                    } else {
                        TextField("Monthly limit", text: $limit).keyboardType(.decimalPad)
                    }
                } footer: {
                    if usePercent {
                        Text("The limit follows the income you log each month. 10% is a traditional tithe.")
                    }
                }
                Section {
                    Toggle("Giving (tithe, charity)", isOn: $giving)
                } footer: {
                    Text("Spending here is added up for the year on the Reports tab, handy at tax time.")
                }
                Section {
                    Toggle("Roll over unspent money", isOn: $rollover)
                } footer: {
                    Text("What's left at the end of the month is added to next month's limit, and overspending comes out of it. Good for things you save up for, like car repairs or Christmas.")
                }
                if let category, category.rolloverEnabled {
                    Section {
                        Button("Start Rollover Over") { confirmingRestart = true }
                    } footer: {
                        if let start = category.rolloverStartDate {
                            Text("Rollover counts from \(start.formatted(.dateTime.month(.wide).year())).")
                        } else {
                            Text("Carries nothing over from before this month. Past expenses stay as they are.")
                        }
                    }
                    .confirmationDialog("Start rollover over for \(category.displayName)?", isPresented: $confirmingRestart,
                                        titleVisibility: .visible) {
                        Button("Start Over This Month", role: .destructive) {
                            try? ResetTools.restartRollover(in: household, category: category)
                        }
                    } message: {
                        Text("This month starts with no money carried over from earlier months.")
                    }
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
                    usePercent = category.usesIncomePercent
                    percent = category.usesIncomePercent ? category.incomePercent.formatted() : ""
                    giving = category.isGiving
                }
            }
        }
    }

    private func save() {
        let cents = Money.cents(from: limit) ?? 0
        let pct = usePercent ? min(max(Double(percent.replacingOccurrences(of: ",", with: ".")) ?? 0, 0), 100) : 0
        let target = category ?? (try? BudgetStore.addCategory(name: name, emoji: emoji.isEmpty ? "💵" : emoji,
                                                               limitCents: cents, to: household))
        if let target {
            target.name = name
            if !emoji.isEmpty { target.emoji = emoji }
            target.monthlyLimitCents = cents
            target.rolloverEnabled = rollover
            target.incomePercent = pct
            target.isGiving = giving
            try? BudgetStore.save()
        }
        BudgetShortcuts.updateAppShortcutParameters()
        dismiss()
    }
}

struct AutomationGuideView: View {
    /// A shared shortcut with one action, Log Wallet Transaction, reading the transaction
    /// from Shortcut Input. Apple doesn't allow sharing automations themselves.
    static let shortcutURL = URL(string: "https://www.icloud.com/shortcuts/05c7b5dda1ca43bab69aba12426843d8")!

    var body: some View {
        List {
            Section("Siri") {
                Text("Say “Log an expense in Two Cents” or “Log Gas in Two Cents”. Siri asks for the amount and logs it.")
                Text("Ask “How much is left in Two Cents?” for what's left this month.")
            }
            Section {
                Link(destination: Self.shortcutURL) {
                    Label("Get the Log Wallet Transaction Shortcut", systemImage: "square.and.arrow.down")
                }
                step(1, "Tap the link above and choose Add Shortcut.")
                step(2, "In Shortcuts, open Automation → New Automation → Transaction.")
                step(3, "Choose the cards to watch, leave “When I Tap” selected, then pick Run Immediately.")
                step(4, "Add the “Run Shortcut” action, choose Log Wallet Transaction, and set its input to Shortcut Input.")
            } header: {
                Text("Apple Wallet: automatic logging")
            } footer: {
                Text("Every Apple Pay tap is logged on its own, with the card it was paid with. Two Cents learns which category each merchant belongs to whenever you pick one, so the next purchase there lands in the right category.")
            }
            Section {
                step(1, "In Shortcuts, open Automation → New Automation → Transaction, set it up as above and pick Run Immediately.")
                step(2, "Add the “Log Wallet Transaction” action from Two Cents.")
                step(3, "Set Amount, Merchant, Card or Pass and Name to the Shortcut Input's matching values.")
            } header: {
                Text("Or set it up without the shortcut")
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
