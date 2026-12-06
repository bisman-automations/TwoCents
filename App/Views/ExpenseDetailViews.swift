import SwiftUI
import PhotosUI
import UIKit

// MARK: - Receipts

enum ReceiptImage {
    /// Shrinks a photo to at most 1600 pixels on its longest side and compresses it, so a
    /// receipt stays well under a megabyte in iCloud.
    static func compress(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, 1600 / max(longest, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.6)
    }
}

/// Add, view, replace or remove the receipt photo on an expense.
struct ReceiptSection: View {
    @Binding var data: Data?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var viewing = false

    var body: some View {
        Section("Receipt") {
            if let data, let image = UIImage(data: data) {
                Button { viewing = true } label: {
                    Image(uiImage: image)
                        .resizable().scaledToFill()
                        .frame(height: 160).frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Receipt photo")
                .accessibilityHint("Opens the receipt full screen")
                Button("Remove Receipt", role: .destructive) { self.data = nil }
            } else {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { showingCamera = true } label: { Label("Take Photo", systemImage: "camera") }
                }
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Choose Photo", systemImage: "photo")
                }
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let raw = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: raw) {
                    data = ReceiptImage.compress(image)
                }
                pickerItem = nil
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            CameraPicker { image in data = ReceiptImage.compress(image) }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $viewing) {
            if let data, let image = UIImage(data: data) {
                NavigationStack {
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: image).resizable().scaledToFit()
                    }
                    .navigationTitle("Receipt")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { viewing = false } }
                }
            }
        }
    }
}

private struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

// MARK: - Splitting

/// Splits one purchase across several categories. The parts must add up to the total.
struct SplitExpenseView: View {
    let expense: Expense
    let household: Household
    var onDone: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    struct Part: Identifiable {
        let id = UUID()
        var categoryID: UUID?
        var amount: String
    }
    @State private var parts: [Part] = []
    @State private var errorMessage: String?

    private var categories: [BudgetCategory] { household.activeCategories }
    private var total: Int64 { expense.amountCents }
    private var assigned: Int64 { parts.reduce(0) { $0 + (Money.cents(from: $1.amount) ?? 0) } }
    private var isValid: Bool {
        parts.count >= 2 && assigned == total && parts.allSatisfy { (Money.cents(from: $0.amount) ?? 0) > 0 }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach($parts) { $part in
                        HStack {
                            Picker("Category", selection: $part.categoryID) {
                                Text("Uncategorized").tag(UUID?.none)
                                ForEach(categories) { c in
                                    Text("\(c.displayEmoji) \(c.displayName)").tag(c.id)
                                }
                            }
                            .labelsHidden()
                            Spacer()
                            TextField(Money.format(0), text: $part.amount)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 110)
                                .monospacedDigit()
                        }
                    }
                    .onDelete { parts.remove(atOffsets: $0) }
                    Button { addPart() } label: { Label("Add Category", systemImage: "plus.circle") }
                } header: {
                    Text("\(expense.title) · \(Money.format(total))")
                } footer: {
                    let left = total - assigned
                    Text(left == 0 ? "Adds up to the total." :
                         left > 0 ? "\(Money.format(left)) still to assign." : "\(Money.format(-left)) more than the total.")
                        .foregroundStyle(left == 0 ? Color.secondary : Color.orange)
                }
            }
            .navigationTitle("Split Purchase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Split", action: save).disabled(!isValid) }
            }
            .alert("Couldn't split", isPresented: .constant(errorMessage != nil)) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
            .onAppear {
                guard parts.isEmpty else { return }
                parts = [Part(categoryID: expense.category?.id, amount: Money.plain(total)),
                         Part(categoryID: nil, amount: "")]
            }
        }
    }

    /// New rows start with whatever is still unassigned.
    private func addPart() {
        let left = max(total - assigned, 0)
        parts.append(Part(categoryID: nil, amount: left > 0 ? Money.plain(left) : ""))
    }

    private func save() {
        let resolved = parts.map { part in
            (category: part.categoryID.flatMap { BudgetStore.category(id: $0) },
             amountCents: Money.cents(from: part.amount) ?? 0)
        }
        do {
            try BudgetStore.split(expense, into: resolved)
            dismiss()
            onDone()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Tags

/// Tag chips with a text field: type a tag and press return, or tap a suggestion.
struct TagEditor: View {
    @Binding var tags: [String]
    var suggestions: [String] = []
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        Button {
                            tags.removeAll { $0 == tag }
                        } label: {
                            HStack(spacing: 4) {
                                Text("#\(tag)")
                                Image(systemName: "xmark").font(.caption2)
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove tag \(tag)")
                    }
                }
            }
            TextField("Add a tag (vacation, christmas…)", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(add)
            let matches = suggestions.filter { !tags.contains($0) && (text.isEmpty || $0.hasPrefix(text.lowercased())) }.prefix(6)
            if !matches.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(matches), id: \.self) { tag in
                            Button("#\(tag)") { tags.append(tag); text = "" }
                                .font(.caption)
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    private func add() {
        for tag in Expense.parseTags(text) where !tags.contains(tag) { tags.append(tag) }
        text = ""
    }
}

/// Lays out children left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

extension BudgetStore {
    /// Tags used before in this budget, most used first, for suggestions.
    static func knownTags(in household: Household, limit: Int = 30) -> [String] {
        let request = Expense.request()
        request.predicate = NSPredicate(format: "household == %@ AND tags != nil", household)
        request.propertiesToFetch = ["tags"]
        var counts: [String: Int] = [:]
        for expense in (try? context.fetch(request)) ?? [] {
            for tag in expense.tagList { counts[tag, default: 0] += 1 }
        }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).map(\.key)
    }
}
