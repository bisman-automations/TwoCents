import SwiftUI
import CoreData

// MARK: - Settings → Merchants

/// Every merchant in the budget. Rename one, combine two that are the same store, or
/// unlink a raw name that was combined by mistake.
struct MerchantsView: View {
    @ObservedObject var household: Household
    @State private var merchants: [Merchant] = []
    @State private var search = ""

    var body: some View {
        let shown = search.isEmpty ? merchants : merchants.filter {
            $0.name.localizedCaseInsensitiveContains(search)
                || $0.rawNames.contains { $0.localizedCaseInsensitiveContains(search) }
        }
        List {
            Section {
                if merchants.isEmpty {
                    Text("Merchants appear here once you log or import expenses.").foregroundStyle(.secondary)
                }
                ForEach(shown) { merchant in
                    NavigationLink {
                        MerchantDetailView(household: household, key: merchant.key)
                    } label: {
                        MerchantRow(merchant: merchant)
                    }
                }
            } footer: {
                Text("Stores show up under different names when they change card processors, or when a statement cuts the name short. Combine them so they're one merchant everywhere: Activity, Reports, Giving and the year-end giving statement.")
            }
        }
        .searchable(text: $search, prompt: "Search merchants")
        .readableContentWidth()
        .navigationTitle("Merchants")
        .task { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .budgetDataChanged)) { _ in reload() }
    }

    private func reload() { merchants = MerchantNames.merchants(in: household) }
}

private struct MerchantRow: View {
    let merchant: Merchant

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(merchant.name)
            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var subtitle: String {
        let expenses = "\(merchant.expenseCount) expense\(merchant.expenseCount == 1 ? "" : "s")"
        let others = merchant.rawNames.filter { $0 != merchant.name }
        guard !others.isEmpty else { return expenses }
        return "\(expenses) · also \(others.joined(separator: ", "))"
    }
}

/// One merchant: its name, the raw names behind it, and combining.
struct MerchantDetailView: View {
    @ObservedObject var household: Household
    /// The merchant's group key; looked up again after each change.
    @State var key: String
    @State private var merchants: [Merchant] = []
    @State private var name = ""
    @State private var combining = false
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    private var merchant: Merchant? { merchants.first { $0.key == key } }
    private var canEdit: Bool { PersistenceController.shared.canEdit(household) }

    var body: some View {
        Form {
            if let merchant {
                Section {
                    TextField("Name", text: $name)
                        .onSubmit { rename(merchant) }
                        .disabled(!canEdit)
                } header: {
                    Text("Name")
                } footer: {
                    Text("How this merchant appears everywhere in Two Cents. Imports keep the original names, so duplicates are still caught.")
                }
                if let category = BudgetStore.suggestedCategory(forMerchant: merchant.rawNames.first ?? "", in: household) {
                    Section {
                        LabeledContent("Category", value: "\(category.displayEmoji) \(category.displayName)")
                    } footer: {
                        Text("Learned from the categories you pick. Every name below uses it.")
                    }
                }
                Section {
                    ForEach(merchant.rawNames, id: \.self) { raw in
                        Text(raw)
                            .swipeActions {
                                if merchant.rawNames.count > 1 || merchant.isRenamed {
                                    Button("Unlink") { unlink(raw) }.tint(.orange)
                                }
                            }
                            .contextMenu {
                                if merchant.rawNames.count > 1 || merchant.isRenamed {
                                    Button("Unlink", systemImage: "scissors") { unlink(raw) }
                                }
                            }
                    }
                } header: {
                    Text("Names on statements and imports")
                } footer: {
                    Text("\(merchant.expenseCount) expense\(merchant.expenseCount == 1 ? "" : "s"). Unlink a name to show it on its own again.")
                }
                Section {
                    Button("Combine with Another Merchant…") { combining = true }
                        .disabled(!canEdit)
                }
            } else {
                ContentUnavailableView("Merchant not found", systemImage: "storefront")
            }
        }
        .readableContentWidth()
        .navigationTitle(merchant?.name ?? "Merchant")
        .task { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .budgetDataChanged)) { _ in reload() }
        .sheet(isPresented: $combining) {
            if let merchant {
                CombineMerchantsView(household: household, merchant: merchant) { target in
                    key = target.key
                    reload()
                }
            }
        }
        .alert("Something went wrong", isPresented: .constant(errorMessage != nil)) {
            Button("OK") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func reload() {
        merchants = MerchantNames.merchants(in: household)
        if let merchant { name = merchant.name }
    }

    private func rename(_ merchant: Merchant) {
        let newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != merchant.name else { name = merchant.name; return }
        do {
            try MerchantNames.rename(merchant.rawNames, to: newName, in: household)
            MerchantUI.didChange()
            key = MerchantNames.groupKey(newName)
            reload()
        } catch {
            errorMessage = PersistenceController.describe(error)
        }
    }

    private func unlink(_ raw: String) {
        do {
            try MerchantNames.unlink(raw, in: household)
            MerchantUI.didChange()
            reload()
            if merchant == nil { dismiss() }
        } catch {
            errorMessage = PersistenceController.describe(error)
        }
    }
}

/// Pick the merchant to fold this one into. The one picked keeps its name.
struct CombineMerchantsView: View {
    @ObservedObject var household: Household
    let merchant: Merchant
    var onCombined: (Merchant) -> Void = { _ in }
    @State private var search = ""
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let all = MerchantNames.merchants(in: household).filter { $0.key != merchant.key }
        let ranked = all.sorted {
            let a = MerchantNames.similarity(merchant.key, $0.key), b = MerchantNames.similarity(merchant.key, $1.key)
            return a != b ? a > b : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let shown = search.isEmpty ? ranked : ranked.filter { $0.name.localizedCaseInsensitiveContains(search) }
        NavigationStack {
            List {
                Section {
                    ForEach(shown) { target in
                        Button {
                            combine(into: target)
                        } label: {
                            MerchantRow(merchant: target).foregroundStyle(.primary)
                        }
                    }
                } footer: {
                    Text("\(merchant.name) will show as the merchant you pick, and use its category.")
                }
            }
            .searchable(text: $search, prompt: "Search merchants")
            .navigationTitle("Combine \(merchant.name)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert("Something went wrong", isPresented: .constant(errorMessage != nil)) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 420)
        #endif
    }

    private func combine(into target: Merchant) {
        do {
            try MerchantNames.combine(merchant, into: target, in: household)
            MerchantUI.didChange()
            onCombined(target)
            dismiss()
        } catch {
            errorMessage = PersistenceController.describe(error)
        }
    }
}

// MARK: - Rename and combine from a list (Giving, Reports)

/// Context menu items for a merchant shown in a list: Rename… and Combine With….
struct MerchantMenu: View {
    @ObservedObject var household: Household
    let name: String
    let rawNames: [String]
    /// Other merchants in the same list, offered first under Combine With.
    let neighbors: [MerchantRenameRequest]
    @Binding var renaming: MerchantRenameRequest?

    var body: some View {
        if !rawNames.isEmpty, PersistenceController.shared.canEdit(household) {
            Button("Rename…", systemImage: "pencil") {
                renaming = MerchantRenameRequest(name: name, rawNames: rawNames)
            }
            let others = neighbors.filter { !$0.rawNames.isEmpty && MerchantNames.groupKey($0.name) != MerchantNames.groupKey(name) }
            if !others.isEmpty {
                Menu("Combine With", systemImage: "arrow.triangle.merge") {
                    ForEach(others) { other in
                        Button(other.name) {
                            try? MerchantNames.rename(rawNames + other.rawNames, to: other.name, in: household)
                            MerchantUI.didChange()
                        }
                    }
                }
            }
        }
    }
}

struct MerchantRenameRequest: Identifiable {
    var id: String { name }
    let name: String
    let rawNames: [String]
}

extension View {
    /// The Rename… alert for `MerchantMenu`.
    func merchantRenameAlert(_ request: Binding<MerchantRenameRequest?>, household: Household) -> some View {
        modifier(MerchantRenameAlert(request: request, household: household))
    }
}

private struct MerchantRenameAlert: ViewModifier {
    @Binding var request: MerchantRenameRequest?
    let household: Household
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .alert("Rename Merchant", isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } })) {
                TextField("Name", text: $text)
                Button("Cancel", role: .cancel) { request = nil }
                Button("Rename") {
                    if let request { try? MerchantNames.rename(request.rawNames, to: text, in: household) }
                    MerchantUI.didChange()
                    request = nil
                }
            } message: {
                Text("Shown for every expense from this merchant, including future imports.")
            }
            .onChange(of: request?.id) { text = request?.name ?? "" }
    }
}

@MainActor
enum MerchantUI {
    /// Lists keyed on expenses don't change when only a merchant name does, so refresh
    /// the objects and tell open screens to reload.
    static func didChange() {
        MerchantNames.invalidate()
        BudgetStore.context.refreshAllObjects()
        NotificationCenter.default.post(name: .budgetDataChanged, object: nil)
    }
}
