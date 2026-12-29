import 'package:flutter/material.dart';
import 'package:jne_household_app/design/category_icons.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/services/statistics.dart';

/// Explains the lines and the warning icon of the chart.
class StatisticsLegend extends StatelessWidget {
  /// The budget in words, null without one.
  final String? budget;
  final bool mean;
  final bool over;

  const StatisticsLegend({super.key, required this.budget, required this.mean, required this.over});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    Widget line(Color color, {bool dashed = false}) => Row(mainAxisSize: MainAxisSize.min, spacing: 3, children: [
      for (int i = 0; i < (dashed ? 2 : 1); i++) Container(width: dashed ? 7 : 17, height: 2, color: color),
    ]);
    Widget item(Widget mark, String text) => Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
      mark,
      Flexible(child: Text(text, style: TextStyle(fontSize: 12, color: c.mute))),
    ]);
    return Wrap(
      spacing: 16,
      runSpacing: 4,
      children: [
        if (budget != null) item(line(c.mute, dashed: true), budget!),
        if (mean) item(line(c.ink), I18n.translate("floatingMean")),
        if (over) item(Icon(Icons.error_rounded, size: 14, color: c.danger), I18n.translate("overBudget")),
      ],
    );
  }
}

/// The categories of the chart with their amounts. Tapping one shows it alone.
class CategoryLegend extends StatelessWidget {
  final List<CategoryLegendEntry> entries;
  final int? selected;
  final ValueChanged<int?> onSelect;
  final String currency;

  const CategoryLegend({super.key, required this.entries, required this.selected, required this.onSelect, required this.currency});

  @override
  Widget build(BuildContext context) => PBCard(
    child: Column(children: [
      for (final entry in entries)
        _CategoryLegendRow(entry: entry, currency: currency, selected: entry.id == selected, onTap: () => onSelect(entry.id == selected ? null : entry.id)),
    ]),
  );
}

typedef CategoryLegendEntry = ({int id, StatsCategory category, double amount, double budget, double carriedOver, double? overspent});

class _CategoryLegendRow extends StatelessWidget {
  final CategoryLegendEntry entry;
  final String currency;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryLegendRow({required this.entry, required this.currency, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final over = entry.overspent;
    final details = [
      if (entry.budget > 0) "${I18n.translate("budget")} ${formatMoney(entry.budget, currency)}",
      if (entry.carriedOver > 0) "${I18n.translate("statsCarriedOver")} ${formatMoney(entry.carriedOver, currency)}",
    ].join(" · ");
    final amount = Text(formatMoney(entry.amount, currency), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: tabular));
    // large text needs the width for the name
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? c.soft : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(spacing: 12, children: [
                CategoryTile(color: entry.category.color, icon: categoryIcon(entry.category.icon, name: entry.category.name, unassigned: entry.id == -1)),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(spacing: 6, children: [
                    Flexible(child: Text(statsCategoryName(entry.id, entry.category), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500))),
                    if (entry.category.fixedOnly) Tooltip(message: I18n.translate("dynamicPot"), child: Icon(Icons.autorenew_rounded, size: 16, color: c.mute)),
                  ]),
                  if (details.isNotEmpty) Text(details, style: TextStyle(fontSize: 13, color: c.mute, fontFeatures: tabular)),
                  if (over != null) Row(spacing: 4, children: [
                    Icon(Icons.error_rounded, size: 14, color: c.danger),
                    Flexible(child: Text(I18n.translate("amountOver", placeholders: {"value": formatMoney(over, currency)}), style: TextStyle(fontSize: 13, color: c.danger, fontFeatures: tabular))),
                  ]),
                  if (stacked) amount,
                ])),
                if (!stacked) amount,
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

String statsCategoryName(int id, StatsCategory category) => id == -1 ? I18n.translate("unassigned") : category.name;
