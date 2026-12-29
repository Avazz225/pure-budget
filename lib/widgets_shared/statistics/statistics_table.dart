import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/design/category_icons.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/services/statistics.dart';
import 'package:jne_household_app/widgets_shared/dialogs/interval_picker.dart';
import 'package:jne_household_app/widgets_shared/statistics/statistics_legend.dart';

/// All intervals in numbers, newest first, for all [categories] together or one
/// table for each of them.
class StatisticsTable extends StatelessWidget {
  final StatisticsData data;
  final List<int>? categories;
  final String currency;

  const StatisticsTable({super.key, required this.data, this.categories, required this.currency});

  @override
  Widget build(BuildContext context) {
    final ids = categories;
    if (ids == null) return PBCard(child: _table(context, null));
    return PBCard(child: Column(children: [
      for (final id in ids)
        ExpansionTile(
          key: PageStorageKey("stats-table-$id"),
          shape: const Border(),
          collapsedShape: const Border(),
          initiallyExpanded: ids.length == 1,
          tilePadding: const EdgeInsets.symmetric(horizontal: 14),
          leading: CategoryTile(color: data.categories[id]!.color, icon: categoryIcon(data.categories[id]!.icon, name: data.categories[id]!.name, unassigned: id == -1)),
          title: Text(statsCategoryName(id, data.categories[id]!), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
          children: [_table(context, id)],
        ),
    ]));
  }

  Widget _table(BuildContext context, int? category) {
    final intervals = data.intervals;
    final carries = intervals.any((i) => i.carriedOverFor(category) > 0);
    final amounts = [for (final i in intervals) i.spent(category: category)];
    DataCell cell(String text) => DataCell(Text(text, style: const TextStyle(fontFeatures: tabular)));
    DataColumn column(String key, {bool numeric = true}) => DataColumn(label: Text(I18n.translate(key)), numeric: numeric);

    return LayoutBuilder(builder: (context, constraints) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: constraints.maxWidth),
        child: DataTable(
          horizontalMargin: 16,
          columnSpacing: 24,
          dataRowMaxHeight: double.infinity,
          headingTextStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.pb.mute),
          columns: [
            column("month", numeric: false), column("moneyAmount"), column("budget"),
            if (carries) column("statsCarriedOver"),
            column("prevMonth"), column("prevYear"),
          ],
          rows: [
            for (int i = intervals.length - 1; i >= 0; i--)
              DataRow(cells: [
                cell(intervalLabel(intervals[i].interval, short: true)),
                DataCell(Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
                  if (intervals[i].overspent(category: category) != null)
                    Icon(Icons.error_rounded, size: 16, color: context.pb.danger, semanticLabel: I18n.translate("overBudget")),
                  Text(formatMoney(amounts[i], currency), style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: tabular)),
                ])),
                cell(formatMoney(intervals[i].budgetFor(category), currency)),
                if (carries) cell(formatMoney(intervals[i].carriedOverFor(category), currency)),
                cell(formatChange(i == 0 ? null : amounts[i - 1], amounts[i], currency)),
                cell(formatChange(switch (data.yearBefore(i)) { final int before => amounts[before], null => null }, amounts[i], currency)),
              ]),
          ],
        ),
      ),
    ));
  }
}

/// "+12,3 % (+40,00 €)", a dash without a value to compare with.
String formatChange(double? before, double after, String currency) {
  if (before == null) return "–";
  final change = formatSigned(after - before, currency);
  final percent = percentChange(before, after);
  if (percent == null) return change;
  final number = NumberFormat.decimalPatternDigits(locale: I18n.comma() ? "de" : "en", decimalDigits: 1).format(percent.abs());
  return "${percent < 0 ? "\u2212" : "+"}$number\u00A0% ($change)";
}

/// [formatMoney] with a plus sign for increases.
String formatSigned(double value, String currency) => "${value >= 0.005 ? "+" : ""}${formatMoney(value, currency)}";
