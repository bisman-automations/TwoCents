import SwiftUI
import CloudKit
import CoreData

// Settings pieces used by both the iPhone and Mac apps.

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

/// Every budget on this device: yours, and any shared with you. Tap one to switch to it;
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
                    .swipeActions { removeButton(for: household) }
                    .contextMenu { removeButton(for: household) }
                }
            } footer: {
                #if os(macOS)
                Text("Click a budget to use it. Right-click to delete a budget you created, or to leave one your spouse shared with you.")
                #else
                Text("Tap a budget to use it. Swipe left to delete a budget you created, or to leave one your spouse shared with you.")
                #endif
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

    private func removeButton(for household: Household) -> some View {
        Button(role: .destructive) { removing = household } label: {
            Label(persistence.isOwner(of: household) ? "Delete" : "Leave",
                  systemImage: persistence.isOwner(of: household) ? "trash" : "rectangle.portrait.and.arrow.right")
        }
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
            "It will be removed from your devices. The person who shared it keeps it."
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

