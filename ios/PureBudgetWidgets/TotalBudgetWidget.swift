import WidgetKit
import SwiftUI

// MARK: - Shared design
enum PBColor {
    static func background(_ scheme: ColorScheme) -> Color { scheme == .dark ? rgb(0x1A1E21) : rgb(0xFFFFFF) }
    static func text(_ scheme: ColorScheme) -> Color { scheme == .dark ? rgb(0xEDF0F2) : rgb(0x1E262C) }
    static func mute(_ scheme: ColorScheme) -> Color { scheme == .dark ? rgb(0xA0AAB1) : rgb(0x5A646B) }
    static func track(_ scheme: ColorScheme) -> Color { scheme == .dark ? rgb(0x2A3034) : rgb(0xE6E7E7) }
    static func accent(_ scheme: ColorScheme) -> Color { scheme == .dark ? rgb(0x7DB8EA) : rgb(0x1F6FB5) }
    static func danger(_ scheme: ColorScheme) -> Color { scheme == .dark ? rgb(0xFFB4AB) : rgb(0xB3261E) }

    private static func rgb(_ hex: Int) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Thin rounded progress bar.
struct BudgetBar: View {
    @Environment(\.colorScheme) var colorScheme
    let percent: Int
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(PBColor.track(colorScheme))
                Capsule().fill(color).frame(width: geo.size.width * CGFloat(min(max(percent, 0), 100)) / 100)
            }
        }
        .frame(height: 5)
    }
}

/// The app saves finished texts. Right after an update only the data of the
/// previous version is there, so everything newer than 4.0 has a fallback.
struct TotalData {
    let label: String
    let amount: String
    let detail: String
    let percent: Int?
    let over: Bool

    static let placeholder = TotalData(label: "Pure Budget", amount: "123 €", detail: "456 €", percent: 40, over: false)

    static func load() -> TotalData {
        let defaults = UserDefaults(suiteName: "group.pureBudgetIOS")
        func text(_ key: String) -> String { defaults?.string(forKey: key) ?? "" }
        let currency = text("currency")

        return TotalData(
            label: defaults?.string(forKey: "totalLabel") ?? text("totalConnector"),
            amount: defaults?.string(forKey: "totalAmount") ?? "\(text("fractionTotalBudget")) \(currency)",
            detail: defaults?.string(forKey: "totalDetail") ?? "\(text("totalFrom")) \(text("totalBudget")) \(currency)",
            percent: Int(text("totalPercent")),
            over: text("totalOver") == "true"
        )
    }
}

struct TotalBudgetEntry: TimelineEntry {
    let date: Date
    let total: TotalData
}

struct TotalBudgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> TotalBudgetEntry {
        TotalBudgetEntry(date: Date(), total: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (TotalBudgetEntry) -> Void) {
        completion(TotalBudgetEntry(date: Date(), total: .load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TotalBudgetEntry>) -> Void) {
        completion(Timeline(entries: [TotalBudgetEntry(date: Date(), total: .load())], policy: .never))
    }
}

struct TotalBudgetWidgetEntryView: View {
    @Environment(\.colorScheme) var colorScheme
    var entry: TotalBudgetProvider.Entry

    var body: some View {
        let total = entry.total
        VStack(alignment: .leading, spacing: 4) {
            Text(total.label)
                .font(.subheadline)
                .foregroundColor(PBColor.mute(colorScheme))
            Text(total.amount)
                .font(.system(size: 30, weight: .bold))
                .monospacedDigit()
                .foregroundColor(total.over ? PBColor.danger(colorScheme) : PBColor.text(colorScheme))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let percent = total.percent {
                BudgetBar(percent: percent, color: total.over ? PBColor.danger(colorScheme) : PBColor.accent(colorScheme))
                    .padding(.vertical, 2)
            }
            Text(total.detail)
                .font(.footnote)
                .foregroundColor(PBColor.mute(colorScheme))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { PBColor.background(colorScheme) }
        .widgetURL(URL(string: "jnehousehold://"))
    }
}

struct TotalBudgetWidget: Widget {
    let kind: String = "TotalBudgetWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TotalBudgetProvider()) { entry in
            TotalBudgetWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(NSLocalizedString("WIDGET_TOTAL_BUDGET_TITLE", comment: "Title of the total budget widget"))
        .description(NSLocalizedString("WIDGET_TOTAL_BUDGET_DESCRIPTION", comment: "Description of the total budget widget"))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
