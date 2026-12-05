import SwiftUI
import Messages

/// Screenshot mode only: the real Two Cents Messages views (the same SwiftUI views the
/// iMessage extension shows) inside a Messages-style conversation, for App Store
/// iMessage screenshots.
struct MessagesScreenshotView: View {
    let expanded: Bool
    @StateObject private var model = MessagesModel()

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                transcript.padding(.horizontal, 12).padding(.vertical, 8)
            }
            .defaultScrollAnchor(.bottom)
            inputBar
            MessagesRootView(model: model)
                .frame(height: expanded ? 470 : 250)
                .background(Color(.secondarySystemBackground))
        }
        .background(Color(.systemBackground))
        .onAppear {
            model.reload()
            model.style = expanded ? .expanded : .compact
        }
    }

    private var header: some View {
        VStack(spacing: 4) {
            Circle()
                .fill(LinearGradient(colors: [.gray.opacity(0.6), .gray], startPoint: .top, endPoint: .bottom))
                .frame(width: 52, height: 52)
                .overlay(Text("M").font(.title2.weight(.semibold)).foregroundStyle(.white))
            HStack(spacing: 2) {
                Text("Mike").font(.caption.weight(.medium))
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var transcript: some View {
        VStack(spacing: 10) {
            textBubble("Just filled up the car ⛽️", outgoing: false)
            if let gas = payload(category: "Gas", merchant: "Shell", cents: 54_12, spender: "Mike") {
                appBubble(gas, outgoing: false)
            }
            textBubble("Thanks! Grabbed groceries on the way home", outgoing: true)
            if let groceries = payload(category: "Groceries", merchant: "Trader Joe's", cents: 86_42, spender: "Sarah") {
                appBubble(groceries, outgoing: true)
            }
            if !expanded {
                HStack { Spacer(); Text("Delivered").font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus")
                .font(.title3)
                .frame(width: 34, height: 34)
                .background(Color(.systemGray5), in: Circle())
            Capsule()
                .stroke(Color(.systemGray4))
                .frame(height: 36)
                .overlay(alignment: .leading) {
                    Text("iMessage").foregroundStyle(.secondary).padding(.leading, 14)
                }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func textBubble(_ text: String, outgoing: Bool) -> some View {
        HStack {
            if outgoing { Spacer(minLength: 60) }
            Text(text)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(outgoing ? Color.blue : Color(.systemGray5), in: RoundedRectangle(cornerRadius: 18))
                .foregroundStyle(outgoing ? .white : .primary)
            if !outgoing { Spacer(minLength: 60) }
        }
    }

    private func appBubble(_ payload: BubblePayload, outgoing: Bool) -> some View {
        HStack {
            if outgoing { Spacer() }
            VStack(alignment: .leading, spacing: 0) {
                BubbleCard(payload: payload, summary: model.summary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(payload.emoji) \(Money.format(payload.amountCents)) · \(payload.categoryName)")
                        .font(.subheadline.weight(.semibold))
                    Text([payload.merchant, payload.spender].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(width: 300, alignment: .leading)
                .background(Color(.systemGray5))
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            if !outgoing { Spacer() }
        }
    }

    private func payload(category: String, merchant: String, cents: Int64, spender: String) -> BubblePayload? {
        guard let row = model.summary?.categories.first(where: { $0.name == category }) else { return nil }
        var payload = BubblePayload(kind: .expense)
        payload.amountCents = cents
        payload.categoryName = row.name
        payload.emoji = row.emoji
        payload.merchant = merchant
        payload.spender = spender
        payload.remainingCents = row.remainingCents
        payload.limitCents = row.limitCents
        return payload
    }
}
