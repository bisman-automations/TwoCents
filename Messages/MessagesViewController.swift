import Messages
import SwiftUI
import UIKit

/// The Two Cents iMessage app. Logging an expense here saves it straight to your shared
/// budget (synced over iCloud) and drops a bubble into the conversation showing what's left.
final class MessagesViewController: MSMessagesAppViewController {
    private let model = MessagesModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        AppConfig.processAuthor = "messages"
        _ = PersistenceController.shared
        model.controller = self

        let root = MessagesRootView(model: model)
            .environment(\.managedObjectContext, PersistenceController.shared.container.viewContext)
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        model.style = presentationStyle
        model.selected = conversation.selectedMessage.flatMap(BubblePayload.init(message:))
        model.reload()
    }

    override func didTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.didTransition(to: presentationStyle)
        model.style = presentationStyle
    }

    override func didSelect(_ message: MSMessage, conversation: MSConversation) {
        super.didSelect(message, conversation: conversation)
        model.selected = BubblePayload(message: message)
    }

    override func didResignActive(with conversation: MSConversation) {
        super.didResignActive(with: conversation)
        try? BudgetStore.save()
    }
}

/// What a bubble carries in its URL, so it reads correctly even before iCloud catches up.
struct BubblePayload: Equatable {
    enum Kind: String { case expense, summary }

    var kind: Kind
    var expenseID: UUID?
    var amountCents: Int64 = 0
    var categoryName: String = ""
    var emoji: String = "💵"
    var merchant: String?
    var spender: String = ""
    var remainingCents: Int64 = 0
    var limitCents: Int64 = 0
    /// What's left of the whole month's budget when the expense was logged (nil in
    /// bubbles sent by older versions).
    var overallRemainingCents: Int64?
    var overallLimitCents: Int64?

    var url: URL {
        var components = URLComponents()
        components.scheme = "twocents"
        components.host = kind.rawValue
        var items: [URLQueryItem] = [
            URLQueryItem(name: "amount", value: String(amountCents)),
            URLQueryItem(name: "category", value: categoryName),
            URLQueryItem(name: "emoji", value: emoji),
            URLQueryItem(name: "spender", value: spender),
            URLQueryItem(name: "remaining", value: String(remainingCents)),
            URLQueryItem(name: "limit", value: String(limitCents)),
        ]
        if let expenseID { items.append(URLQueryItem(name: "id", value: expenseID.uuidString)) }
        if let merchant { items.append(URLQueryItem(name: "merchant", value: merchant)) }
        if let overallRemainingCents, let overallLimitCents {
            items.append(URLQueryItem(name: "overallRemaining", value: String(overallRemainingCents)))
            items.append(URLQueryItem(name: "overallLimit", value: String(overallLimitCents)))
        }
        components.queryItems = items
        return components.url!
    }

    init(kind: Kind) { self.kind = kind }

    init?(message: MSMessage) {
        guard let url = message.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let kind = components.host.flatMap(Kind.init(rawValue:)) else { return nil }
        let q = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                           uniquingKeysWith: { a, _ in a })
        self.kind = kind
        expenseID = q["id"].flatMap(UUID.init(uuidString:))
        amountCents = Int64(q["amount"] ?? "") ?? 0
        categoryName = q["category"] ?? ""
        emoji = q["emoji"] ?? "💵"
        merchant = q["merchant"]
        spender = q["spender"] ?? ""
        remainingCents = Int64(q["remaining"] ?? "") ?? 0
        limitCents = Int64(q["limit"] ?? "") ?? 0
        overallRemainingCents = q["overallRemaining"].flatMap { Int64($0) }
        overallLimitCents = q["overallLimit"].flatMap { Int64($0) }
    }
}

@MainActor
final class MessagesModel: ObservableObject {
    weak var controller: MSMessagesAppViewController?

    @Published var style: MSMessagesAppPresentationStyle = .compact
    @Published var selected: BubblePayload?
    @Published var household: Household?
    @Published var summary: MonthSummary?

    func reload() {
        household = BudgetStore.currentHousehold()
        summary = household.map { BudgetStore.summary(for: $0) }
    }

    func expand() { controller?.requestPresentationStyle(.expanded) }
    func collapse() { controller?.requestPresentationStyle(.compact) }

    /// Saves the expense, then puts a bubble in the message field ready to send.
    func logAndShare(amountCents: Int64, category: BudgetCategory, merchant: String, note: String) throws {
        guard let household else { return }
        let expense = try BudgetStore.addExpense(amountCents: amountCents, category: category,
                                                 merchant: merchant, note: note,
                                                 source: .messages, household: household)
        var payload = BubblePayload(kind: .expense)
        payload.expenseID = expense.id
        payload.amountCents = amountCents
        payload.categoryName = category.displayName
        payload.emoji = category.displayEmoji
        payload.merchant = expense.merchantName
        payload.spender = expense.spenderName ?? ""
        payload.remainingCents = BudgetStore.remaining(in: category)
        payload.limitCents = category.monthlyLimitCents
        reload()
        if let summary {
            payload.overallRemainingCents = summary.totalRemainingCents
            payload.overallLimitCents = summary.totalLimitCents
        }
        insert(payload)
    }

    func shareSummary() {
        guard let summary else { return }
        var payload = BubblePayload(kind: .summary)
        payload.amountCents = summary.totalSpentCents
        payload.remainingCents = summary.totalRemainingCents
        payload.limitCents = summary.totalLimitCents
        payload.categoryName = summary.householdName
        payload.spender = AppConfig.spenderName
        insert(payload)
    }

    private func insert(_ payload: BubblePayload) {
        guard let conversation = controller?.activeConversation else { return }

        let layout = MSMessageTemplateLayout()
        let renderer = ImageRenderer(content: BubbleCard(payload: payload, summary: summary))
        renderer.scale = 3
        layout.image = renderer.uiImage

        switch payload.kind {
        case .expense:
            layout.caption = "\(payload.emoji) \(Money.format(payload.amountCents)) · \(payload.categoryName)"
            layout.subcaption = [payload.merchant, payload.spender.nilIfEmpty].compactMap { $0 }.joined(separator: " · ")
            layout.trailingSubcaption = payload.remainingCents >= 0
                ? "\(Money.format(payload.remainingCents, showCents: false)) left"
                : "\(Money.format(-payload.remainingCents, showCents: false)) over"
            if let overall = payload.overallRemainingCents {
                layout.trailingCaption = overall >= 0
                    ? "\(Money.format(overall, showCents: false)) left overall"
                    : "\(Money.format(-overall, showCents: false)) over overall"
            }
        case .summary:
            layout.caption = "\(payload.categoryName): \(Money.format(payload.remainingCents, showCents: false)) left"
            layout.subcaption = "\(Money.format(payload.amountCents, showCents: false)) of \(Money.format(payload.limitCents, showCents: false)) spent this month"
        }

        let message = MSMessage(session: conversation.selectedMessage?.session ?? MSSession())
        message.layout = layout
        message.url = payload.url
        message.summaryText = layout.caption

        conversation.insert(message) { error in
            if let error { print("Insert failed: \(error)") }
        }
        collapse()
    }
}
