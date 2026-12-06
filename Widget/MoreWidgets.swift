import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Category picker for widget configuration

/// A category from the widget's snapshot of this month's budget.
struct WidgetCategory: AppEntity {
    let id: String
    let name: String
    let emoji: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Category"
    static let defaultQuery = WidgetCategoryQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(emoji) \(name)") }
}

struct WidgetCategoryQuery: EntityQuery {
    private var all: [WidgetCategory] {
        (SnapshotStore.read()?.categories ?? MonthSummary.sample.categories)
            .filter { $0.name != "Uncategorized" }
            .map { WidgetCategory(id: $0.id.uuidString, name: $0.name, emoji: $0.emoji) }
    }
    func entities(for identifiers: [String]) async throws -> [WidgetCategory] {
        all.filter { identifiers.contains($0.id) }
    }
    func suggestedEntities() async throws -> [WidgetCategory] { all }
    func defaultResult() async -> WidgetCategory? { all.first }
}

struct SelectCategoryIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Category"
    static let description = IntentDescription("Pick the category this widget shows.")

    @Parameter(title: "Category")
    var category: WidgetCategory?

    init() {}
}

// MARK: - One category

struct CategoryEntry: TimelineEntry {
    let date: Date
    let row: CategorySummary?
    let month: Date
}

struct CategoryProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CategoryEntry {
        CategoryEntry(date: .now, row: MonthSummary.sample.categories.first, month: .now)
    }

    func snapshot(for configuration: SelectCategoryIntent, in context: Context) async -> CategoryEntry {
        context.isPreview ? placeholder(in: context) : entry(for: configuration)
    }

    func timeline(for configuration: SelectCategoryIntent, in context: Context) async -> Timeline<CategoryEntry> {
        let now = Date.now
        let nextMonth = Calendar.current.dateInterval(of: .month, for: now)?.end ?? now.addingTimeInterval(3600)
        return Timeline(entries: [entry(for: configuration)], policy: .after(min(nextMonth, now.addingTimeInterval(3 * 3600))))
    }

    private func entry(for configuration: SelectCategoryIntent) -> CategoryEntry {
        let summary = SnapshotStore.read()?.rolledForward(to: .now)
        let rows = summary?.categories.filter { $0.name != "Uncategorized" } ?? []
        let row = rows.first { $0.id.uuidString == configuration.category?.id } ?? rows.first
        return CategoryEntry(date: .now, row: row, month: summary?.month ?? .now)
    }
}

struct CategoryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    let entry: CategoryEntry

    var body: some View {
        if let row = entry.row {
            switch family {
            case .accessoryCircular:
                Gauge(value: row.progress) {
                    Text(row.emoji)
                } currentValueLabel: {
                    Text(Money.format(row.remainingCents, showCents: false)).minimumScaleFactor(0.5)
                }
                .gaugeStyle(.accessoryCircularCapacity)
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Text("\(row.emoji) \(row.name)").font(.caption).lineLimit(1)
                    Text(row.isOver ? "\(Money.format(-row.remainingCents, showCents: false)) over"
                                    : "\(Money.format(row.remainingCents, showCents: false)) left")
                        .font(.headline)
                        .widgetAccentable()
                    ProgressView(value: row.progress)
                }
            case .accessoryInline:
                Text("\(row.emoji) \(Money.format(row.remainingCents, showCents: false)) left")
            default:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(row.emoji).font(showsBackground ? .title2 : .largeTitle)
                        Spacer()
                        Link(destination: URL(string: "twocents://add?category=\(row.id.uuidString)")!) {
                            Image(systemName: "plus.circle.fill").font(.title3)
                                .symbolRenderingMode(.hierarchical).foregroundStyle(.tint)
                        }
                        .accessibilityLabel("Log \(row.name) expense")
                    }
                    Spacer(minLength: 0)
                    Text(row.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                    Text(Money.format(abs(row.remainingCents), showCents: false))
                        .font(.system(showsBackground ? .title : .largeTitle, design: .rounded).bold())
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(row.isOver ? .red : .primary)
                    Text(row.isOver ? "over" : "left of \(Money.format(row.availableCents, showCents: false))")
                        .font(.caption2).foregroundStyle(.secondary)
                    ProgressView(value: row.progress)
                        .tint(row.isOver ? .red : (row.progress > 0.85 ? .orange : .green))
                }
            }
        } else {
            Text("Open Two Cents to set up your budget").font(.caption).multilineTextAlignment(.center)
        }
    }
}

struct CategoryWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "CategoryWidget", intent: SelectCategoryIntent.self, provider: CategoryProvider()) { entry in
            CategoryWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Category")
        .description("What's left in one category, like Groceries or Gas.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - Quick log

/// Buttons for your most-used categories. Each opens Add Expense with that category picked.
struct QuickLogWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BudgetEntry

    private var categories: [CategorySummary] {
        let rows = entry.summary?.categories.filter { $0.name != "Uncategorized" } ?? []
        // Busiest categories first.
        return Array(rows.sorted { $0.spentCents > $1.spentCents }.prefix(family == .systemSmall ? 4 : 8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Log Expense").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button(intent: OpenAddExpenseIntent()) {
                    Image(systemName: "plus.circle.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityLabel("Log expense")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: family == .systemSmall ? 2 : 4),
                      spacing: 6) {
                ForEach(categories) { row in
                    Link(destination: URL(string: "twocents://add?category=\(row.id.uuidString)")!) {
                        VStack(spacing: 2) {
                            Text(row.emoji).font(.title3)
                            Text(row.name).font(.caption2).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(.fill.secondary, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .accessibilityLabel("Log \(row.name) expense")
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct QuickLogWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuickLogWidget", provider: BudgetProvider()) { entry in
            QuickLogWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Quick Log")
        .description("Tap a category to log an expense in it.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
