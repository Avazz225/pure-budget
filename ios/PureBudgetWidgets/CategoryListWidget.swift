import WidgetKit
import SwiftUI

/// SF Symbols for the keys in lib/design/category_icons.dart.
private let categorySymbols: [String: String] = [
    "basket": "basket.fill",
    "cart": "cart.fill",
    "bag": "bag.fill",
    "restaurant": "fork.knife",
    "cafe": "cup.and.saucer.fill",
    "bakery": "birthday.cake.fill",
    "home": "house.fill",
    "bolt": "bolt.fill",
    "water": "drop.fill",
    "heating": "flame.fill",
    "wifi": "wifi",
    "phone": "iphone",
    "subscriptions": "play.rectangle.on.rectangle.fill",
    "tv": "tv.fill",
    "insurance": "checkmark.shield.fill",
    "bank": "building.columns.fill",
    "savings": "chart.line.uptrend.xyaxis",
    "payments": "banknote.fill",
    "receipt": "doc.text.fill",
    "car": "car.fill",
    "fuel": "fuelpump.fill",
    "bus": "bus.fill",
    "train": "tram.fill",
    "bike": "bicycle",
    "flight": "airplane",
    "hotel": "bed.double.fill",
    "ticket": "ticket.fill",
    "games": "gamecontroller.fill",
    "music": "music.note",
    "movie": "film.fill",
    "sport": "dumbbell.fill",
    "outdoor": "tree.fill",
    "book": "book.fill",
    "school": "graduationcap.fill",
    "work": "briefcase.fill",
    "health": "cross.case.fill",
    "pharmacy": "pills.fill",
    "care": "leaf.fill",
    "hair": "scissors",
    "clothes": "tshirt.fill",
    "child": "figure.and.child.holdinghands",
    "family": "figure.2.and.child.holdinghands",
    "pets": "pawprint.fill",
    "gift": "gift.fill",
    "party": "party.popper.fill",
    "charity": "heart.fill",
    "tools": "wrench.and.screwdriver.fill",
    "furniture": "chair.lounge.fill",
    "garden": "camera.macro",
    "laundry": "washer.fill",
    "computer": "desktopcomputer",
    "other": "square.grid.2x2.fill",
    "unassigned": "questionmark.circle",
]

// MARK: - Entry
struct CategoryEntry: TimelineEntry {
    let date: Date
    let total: TotalData
    let categories: [CategoryData]
}

// MARK: - Category Data Model
struct CategoryData: Identifiable {
    let id: Int
    let name: String
    let symbol: String
    let red: Double
    let green: Double
    let blue: Double
    let amount: String
    let detail: String
    let percent: Int
    let over: Bool
    let fixedOnly: Bool
    let addText: String

    var color: Color { Color(red: red, green: green, blue: blue) }

    /// The category color mixed into a base color.
    func mixed(into base: (Double, Double, Double), _ amount: Double) -> Color {
        Color(
            red: base.0 + (red - base.0) * amount,
            green: base.1 + (green - base.1) * amount,
            blue: base.2 + (blue - base.2) * amount
        )
    }
}

// MARK: - Timeline Provider
struct CategoriesProvider: TimelineProvider {
    func placeholder(in context: Context) -> CategoryEntry {
        CategoryEntry(date: Date(), total: .placeholder, categories: [])
    }

    func getSnapshot(in context: Context, completion: @escaping (CategoryEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CategoryEntry>) -> Void) {
        completion(Timeline(entries: [loadEntry()], policy: .never))
    }

    private func loadEntry() -> CategoryEntry {
        let defaults = UserDefaults(suiteName: "group.pureBudgetIOS")
        let currency = defaults?.string(forKey: "currency") ?? "€"
        let totalFrom = defaults?.string(forKey: "totalFrom") ?? "from"
        let json = defaults?.string(forKey: "categoryList") ?? "[]"
        let rows = json.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []

        let categories = rows.map { dict -> CategoryData in
            let total = dict["total"] as? String ?? "0"
            let spent = dict["fraction"] as? String ?? "0"
            return CategoryData(
                id: dict["id"] as? Int ?? -1,
                name: dict["name"] as? String ?? "",
                symbol: categorySymbols[dict["icon"] as? String ?? ""] ?? "tag.fill",
                red: (dict["colorR"] as? Double ?? 128) / 255,
                green: (dict["colorG"] as? Double ?? 128) / 255,
                blue: (dict["colorB"] as? Double ?? 128) / 255,
                amount: dict["amountText"] as? String ?? "\(spent) \(currency)",
                detail: dict["detailText"] as? String ?? "\(totalFrom) \(total) \(currency)",
                percent: dict["percent"] as? Int ?? percentOf(spent, total),
                over: dict["over"] as? Bool ?? false,
                fixedOnly: dict["fixedOnly"] as? Bool ?? false,
                addText: dict["addText"] as? String ?? "+"
            )
        }
        return CategoryEntry(date: Date(), total: .load(), categories: categories)
    }

    private func percentOf(_ part: String, _ whole: String) -> Int {
        func number(_ text: String) -> Double { Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let total = number(whole)
        if total <= 0 { return number(part) > 0 ? 100 : 0 }
        return Int(min(max(number(part) / total * 100, 0), 100))
    }
}

// MARK: - Widget View
struct CategoryRowView: View {
    @Environment(\.colorScheme) var colorScheme
    let category: CategoryData

    var body: some View {
        let dark = colorScheme == .dark
        let amountColor = category.over ? PBColor.danger(colorScheme) : PBColor.text(colorScheme)

        HStack(spacing: 10) {
            Image(systemName: category.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(dark ? category.mixed(into: (1, 1, 1), 0.45) : category.mixed(into: (0.118, 0.149, 0.173), 0.88))
                .frame(width: 34, height: 34)
                .background(dark ? category.mixed(into: (0.102, 0.118, 0.129), 0.3) : category.mixed(into: (1, 1, 1), 0.15))
                .cornerRadius(10)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(category.name)
                        .font(.subheadline)
                        .foregroundColor(PBColor.text(colorScheme))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if category.over {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(amountColor)
                            .accessibilityHidden(true)
                    }
                    Text(category.amount)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundColor(amountColor)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                BudgetBar(percent: category.percent, color: category.over ? amountColor : category.color)
                Text(category.detail)
                    .font(.caption2)
                    .foregroundColor(PBColor.mute(colorScheme))
                    .lineLimit(1)
            }
            if !category.fixedOnly, let url = URL(string: "PureBudget://addExpense?categoryId=\(category.id)") {
                Link(destination: url) {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(PBColor.accent(colorScheme))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(category.addText)
            }
        }
        .frame(height: 48)
    }
}

struct CategoriesWidgetEntryView: View {
    @Environment(\.colorScheme) var colorScheme
    let entry: CategoryEntry

    var body: some View {
        GeometryReader { geo in
            let rows = max(Int((geo.size.height - 26) / 48), 1)

            VStack(spacing: 0) {
                HStack {
                    Text(entry.total.label)
                        .font(.footnote)
                        .foregroundColor(PBColor.mute(colorScheme))
                    Spacer()
                    Text(entry.total.amount)
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundColor(entry.total.over ? PBColor.danger(colorScheme) : PBColor.text(colorScheme))
                }
                .lineLimit(1)
                .frame(height: 26)
                ForEach(entry.categories.prefix(rows)) { category in
                    CategoryRowView(category: category)
                }
                Spacer(minLength: 0)
            }
        }
        .containerBackground(for: .widget) { PBColor.background(colorScheme) }
    }
}

// MARK: - Widget Definition
struct CategoriesWidget: Widget {
    let kind: String = "CategoriesWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CategoriesProvider()) { entry in
            CategoriesWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(NSLocalizedString("WIDGET_CATEGORIES_TITLE", comment: "Title of the categories widget"))
        .description(NSLocalizedString("WIDGET_CATEGORIES_DESCRIPTION", comment: "Description of the categories widget"))
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLarge])
    }
}
