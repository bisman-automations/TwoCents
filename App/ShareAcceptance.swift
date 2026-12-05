import CloudKit
import SwiftUI

/// Accepts a budget invite and follows it until the shared budget has downloaded, so the
/// app can show "Joining…" and then switch to it, instead of nothing visibly happening.
@MainActor
final class ShareAcceptance: ObservableObject {
    static let shared = ShareAcceptance()

    enum Phase: Equatable {
        case idle
        case joining(String)
        case failed(String)
    }

    @Published var phase: Phase = .idle

    func accept(_ metadata: CKShare.Metadata) {
        let title = (metadata.share[CKShare.SystemFieldKey.title] as? String) ?? "your spouse's budget"
        phase = .joining(title)
        Task {
            let persistence = PersistenceController.shared
            do {
                try await persistence.acceptShare(metadata)
                // The shared records download in the background; wait up to a minute.
                var attempts = 0
                while persistence.sharedHouseholds().isEmpty && attempts < 120 {
                    try? await Task.sleep(for: .milliseconds(500))
                    attempts += 1
                }
                if let joined = persistence.sharedHouseholds().first {
                    AppConfig.selectedHouseholdID = joined.id?.uuidString
                    BudgetStore.refreshSnapshot()
                    phase = .idle
                } else {
                    phase = .failed("You've joined “\(title)”, but it hasn't finished downloading yet. Keep Two Cents open for a minute. It will appear under Settings → Budgets.")
                }
            } catch {
                phase = .failed(PersistenceController.describe(error))
            }
        }
    }
}
