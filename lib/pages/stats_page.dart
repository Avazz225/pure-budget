import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/design/category_icons.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/pages/shell.dart';
import 'package:jne_household_app/services/statistics.dart';
import 'package:jne_household_app/services/statistics_repository.dart';
import 'package:jne_household_app/widgets_shared/dialogs/interval_picker.dart';
import 'package:jne_household_app/widgets_shared/statistics/statistics_graph.dart';
import 'package:jne_household_app/widgets_shared/statistics/statistics_legend.dart';
import 'package:jne_household_app/widgets_shared/statistics/statistics_table.dart';
import 'package:provider/provider.dart';

/// Spending of the selected period day by day, or of all periods, together or
/// by category.
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  late BudgetState _state;
  StatisticsData? _data;
  int _request = 0;

  /// Which account and period [_data] belongs to.
  Object? _shown;

  late bool _history;
  late bool _byCategory;
  bool _table = false;
  int? _category;
  int? _bar;

  @override
  void initState() {
    super.initState();
    // 0 month, 1 history, 2 month by category, 3 history by category
    final mode = context.read<BudgetState>().selectedStatisticIndex;
    _history = mode.isOdd;
    _byCategory = mode >= 2;
  }

  /// Runs again whenever the budget state changes, also for a new account filter
  /// or period.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _state = Provider.of<BudgetState>(context);
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    final shown = (_state.settings.filterBudget, _state.budgetRanges.elementAtOrNull(_state.range)?.id, _state.budgetRanges.length);
    try {
      final data = await StatisticsData.load(_state);
      if (!mounted || request != _request) return;
      setState(() {
        if (shown != _shown) _bar = null;
        _shown = shown;
        _data = data;
        if (_category != null && !_spentCategories(data).contains(_category)) _category = null;
      });
    } catch (e, stack) {
      if (!mounted || request != _request) return;
      Logger().error("Could not load the statistics: $e\n$stack", tag: "statistics");
    }
  }

  void _setMode({bool? history, bool? byCategory}) => setState(() {
    if (history != null && history != _history) _bar = null;
    _history = history ?? _history;
    _byCategory = byCategory ?? _byCategory;
    if (!_byCategory) _category = null;
    _state.selectedStatisticIndex = (_byCategory ? 2 : 0) + (_history ? 1 : 0);
  });

  /// Categories with bookings in the shown time, the biggest first.
  List<int> _spentCategories(StatisticsData data) {
    final sums = <int, double>{};
    for (final interval in _history ? data.intervals : [data.month].nonNulls) {
      interval.spentByCategory().forEach((id, value) => sums[id] = (sums[id] ?? 0.0) + value);
    }
    return sums.keys.where(data.categories.containsKey).toList()..sort((a, b) => sums[b]!.compareTo(sums[a]!));
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final month = data?.month;
    final empty = data != null && (month == null || _spentCategories(data).isEmpty);
    final pane = context.hasDetailPane && data != null && month != null && !empty;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PageHeader(title: I18n.translate("statistics")),
      Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: ListView(
          key: const PageStorageKey("stats"),
          padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: PBSegments<bool>(items: {false: I18n.translate("month"), true: I18n.translate("history")}, value: _history, onChanged: (value) => _setMode(history: value)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: PBSegments<bool>(items: {false: I18n.translate("total"), true: I18n.translate("byCategory")}, value: _byCategory, onChanged: (value) => _setMode(byCategory: value)),
            ),
            if (!_history) Padding(padding: const EdgeInsets.only(top: 8), child: PeriodSwitcher(state: _state)),
            if (data == null)
              const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
            else if (month == null || empty)
              EmptyHint(icon: Icons.bar_chart_rounded, text: I18n.translate("noExpenses"))
            else ...[
              _headline(data, month),
              if (_history && _table)
                StatisticsTable(data: data, currency: _state.settings.currency, categories: !_byCategory ? null : _category != null ? [_category!] : _spentCategories(data))
              else
                _chart(data, month),
              if (!pane) ..._side(data, month),
            ],
          ],
        )),
        if (pane)
          Container(
            width: 360,
            decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(color: context.pb.line))),
            child: ListView(padding: const EdgeInsets.only(bottom: 24), children: _side(data, month)),
          ),
      ])),
    ]);
  }

  String _money(double value, {bool cents = true}) => formatMoney(value, _state.settings.currency, cents: cents);

  Widget _headline(StatisticsData data, IntervalStats month) {
    final average = _history ? data.average(category: _category) : null;
    final spent = month.spent(category: _category);
    final over = month.overspent(category: _category);
    final budget = month.budgetFor(_category);
    final carried = month.carriedOverFor(_category);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 8, 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: average != null
          ? BigAmount(
              label: average.first == average.last
                ? intervalLabel(average.first.interval)
                : I18n.translate("averageFromTo", placeholders: {"from": intervalLabel(average.first.interval), "to": intervalLabel(average.last.interval)}),
              amount: _money(average.value, cents: false),
            )
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              BigAmount(
                label: _history ? intervalLabel(month.interval) : I18n.translate("labelSpent"),
                amount: _money(spent),
                hint: budget <= 0 ? null : [
                  "${I18n.translate("from")} ${_money(budget)}",
                  if (carried > 0) "${I18n.translate("statsCarriedOver")} ${_money(carried)}",
                ].join(" · "),
              ),
              if (over != null) Row(spacing: 4, children: [
                Icon(Icons.error_rounded, size: 16, color: context.pb.danger),
                Flexible(child: Text(I18n.translate("amountOver", placeholders: {"value": _money(over)}), style: TextStyle(fontWeight: FontWeight.w600, color: context.pb.danger, fontFeatures: tabular))),
              ]),
            ]),
        ),
        if (_history) IconButton(
          tooltip: I18n.translate(_table ? "showChart" : "showTable"),
          onPressed: () => setState(() => _table = !_table),
          icon: Icon(_table ? Icons.bar_chart_rounded : Icons.table_rows_rounded),
        ),
      ]),
    );
  }

  Widget _chart(StatisticsData data, IntervalStats month) {
    final c = context.pb;
    final category = _category;
    final bars = _history ? _historyBars(data) : _dayBars(data, month);
    final mean = _history && (!_byCategory || category != null) && data.intervals.length > 1
      ? floatingMean([for (final interval in data.intervals) interval.spent(category: category)])
      : const <double>[];
    final budgets = {for (final b in bars) if ((b.budget ?? 0) > 0) b.budget!};
    final from = _history ? intervalLabel(data.intervals.first.interval) : _date(month.interval.start);
    final to = _history ? intervalLabel(data.intervals.last.interval) : _date(month.interval.end, -1);
    final bar = _bar != null && _bar! < bars.length ? _bar : null;

    return PBCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
        if (category != null)
          InputChip(
            materialTapTargetSize: MaterialTapTargetSize.padded,
            avatar: Icon(Icons.circle, size: 14, color: data.categories[category]!.color),
            label: Text(statsCategoryName(category, data.categories[category]!)),
            deleteButtonTooltipMessage: I18n.translate("close"),
            onDeleted: () => setState(() => _category = null),
          ),
        StatisticsGraph(
          bars: bars, mean: mean, selected: bar, currency: _state.settings.currency,
          semanticsLabel: I18n.translate("spendingChart", placeholders: {"from": from, "to": to}),
          onSelect: (index) => setState(() => _bar = index),
        ),
        StatisticsLegend(budget: budgets.isEmpty ? null : "${I18n.translate("budget")}${budgets.length == 1 ? " ${_money(budgets.single)}" : ""}", mean: mean.isNotEmpty, over: bars.any((b) => b.flagged)),
        Divider(color: c.line),
        // announces the values of a bar that was tapped
        Semantics(liveRegion: true, child: bar == null
          ? Text(I18n.translate("tapBarHint"), style: TextStyle(fontSize: 14, color: c.mute))
          : _history ? _intervalValues(data.intervals[bar], mean.elementAtOrNull(bar)) : _dayValues(month, bar)),
      ]),
    );
  }

  List<ChartBar> _historyBars(StatisticsData data) {
    final c = context.pb;
    final locale = I18n.getLocaleString();
    final now = DateTime.now();
    final category = _category;
    final categories = _spentCategories(data);
    int? year;
    return [
      for (final interval in data.intervals) () {
        final sums = interval.spentByCategory();
        final over = interval.overspent(category: category);
        final current = interval.today(now) != null;
        final color = category == null ? c.accent : data.categories[category]!.color;
        // most of an interval that starts on the 25th is in the next month
        final range = interval.interval;
        final middle = range.start.add(range.end.difference(range.start) ~/ 2);
        final newYear = year != middle.year;
        year = middle.year;
        return ChartBar(
          label: DateFormat.MMM(locale).format(middle),
          sublabel: newYear && data.intervals.length > 1 ? "${middle.year}" : null,
          parts: _byCategory && category == null
            ? [for (final id in categories) if ((sums[id] ?? 0) != 0) (value: sums[id]!, color: data.categories[id]!.color)]
            : [(value: interval.spent(category: category), color: over != null ? c.danger : current ? color : Color.lerp(c.surface, color, .42)!)],
          budget: interval.budgetFor(category),
          flagged: over != null,
          current: current,
          semantics: [
            intervalLabel(range),
            _money(interval.spent(category: category)),
            if (over != null) I18n.translate("amountOver", placeholders: {"value": _money(over)}),
          ].join(", "),
        );
      }(),
    ];
  }

  /// Every bar is what was spent up to that day; the strong part is the day itself.
  List<ChartBar> _dayBars(StatisticsData data, IntervalStats month) {
    final c = context.pb;
    final category = _category;
    final categories = _spentCategories(data);
    final today = month.today(DateTime.now());
    final lastBooked = month.booked.keys.fold(0, (last, day) => day > last ? day : last);
    // nothing has happened yet on the days ahead
    final until = today == null ? daysIn(month.interval) - 1 : today > lastBooked ? today : lastBooked;
    final color = category == null ? c.accent : data.categories[category]!.color;
    bool flagged = false;
    double before = 0;
    return [
      for (int day = 0; day < daysIn(month.interval); day++) () {
        final date = _dayOf(month.interval, day);
        final total = month.spent(category: category, day: day);
        final over = day <= until ? month.overspent(category: category, day: day) : null;
        final first = over != null && !flagged;
        if (over != null) flagged = true;
        final strong = over != null ? c.danger : color;
        final weak = Color.lerp(c.surface, strong, .42)!;
        final sums = _byCategory && category == null ? month.spentByCategory(day: day) : const <int, double>{};
        final bar = ChartBar(
          label: "${date.day}",
          parts: day > until ? [] : _byCategory && category == null
            ? [for (final id in categories) if ((sums[id] ?? 0) != 0) (value: sums[id]!, color: data.categories[id]!.color)]
            : before >= 0 && total > before
              ? [(value: before, color: weak), (value: total - before, color: strong)]
              : [(value: total, color: weak)],
          budget: month.budgetFor(category),
          flagged: first,
          current: day == today,
          semantics: "${I18n.translate("untilDate", placeholders: {"date": _date(date)})}: ${_money(total)}",
        );
        before = total;
        return bar;
      }(),
    ];
  }

  Widget _intervalValues(IntervalStats interval, double? mean) {
    final budget = interval.budgetFor(_category);
    final over = interval.overspent(category: _category);
    final carried = interval.carriedOverFor(_category);
    final spent = interval.spent(category: _category);
    return _values(intervalLabel(interval.interval), {
      "labelSpent": _money(spent),
      if (budget > 0) "budget": _money(budget),
      if (carried > 0) "statsCarriedOver": _money(carried),
      if (budget + carried > 0 && over == null) "remaining": _money(budget + carried - spent),
      if (mean != null) "floatingMean": _money(mean),
    }, over);
  }

  Widget _dayValues(IntervalStats month, int day) {
    final date = _dayOf(month.interval, day);
    final spent = month.spent(category: _category, day: day);
    final before = day == 0 ? 0.0 : month.spent(category: _category, day: day - 1);
    final budget = month.budgetFor(_category);
    final carried = month.carriedOverFor(_category);
    final over = month.overspent(category: _category, day: day);
    return _values(DateFormat.MMMMd(I18n.getLocaleString()).format(date), {
      "onThisDay": _money(spent - before),
      "total": _money(spent),
      if (budget > 0) "budget": _money(budget),
      if (carried > 0) "statsCarriedOver": _money(carried),
      if (budget + carried > 0 && over == null) "remaining": _money(budget + carried - spent),
    }, over);
  }

  Widget _values(String title, Map<String, String> values, double? over) {
    final c = context.pb;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
      Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      Wrap(spacing: 24, runSpacing: 8, children: [
        for (final entry in values.entries)
          MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(I18n.translate(entry.key), style: TextStyle(fontSize: 13, color: c.mute)),
            Text(entry.value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: tabular)),
          ])),
      ]),
      if (over != null) Row(spacing: 4, children: [
        Icon(Icons.error_rounded, size: 16, color: c.danger),
        Flexible(child: Text(I18n.translate("amountOver", placeholders: {"value": _money(over)}), style: TextStyle(fontWeight: FontWeight.w600, color: c.danger, fontFeatures: tabular))),
      ]),
    ]);
  }

  /// Category legend and biggest changes, next to the chart on wide windows.
  List<Widget> _side(StatisticsData data, IntervalStats month) {
    final bar = _bar;
    final index = _history && bar != null && bar < data.intervals.length ? bar : _history ? data.intervals.length - 1 : data.selected;
    final changes = data.changes(index);
    final running = data.intervals[index].today(DateTime.now());
    final start = data.intervals[index].interval.start;
    final days = running == null
      ? I18n.translate("wholePeriod")
      : start.day == 1
        ? I18n.translate("upToDay", placeholders: {"day": "${running + 1}"})
        : I18n.translate("inFirstDays", placeholders: {"days": "${running + 1}"});
    return [
      if (_byCategory) ...[
        SectionTitle(_legendTitle(data, month)),
        CategoryLegend(entries: _legendEntries(data, month), selected: _category, currency: _state.settings.currency, onSelect: (id) => setState(() => _category = id)),
      ],
      if (changes.isNotEmpty) ...[
        SectionTitle(I18n.translate("biggestChange")),
        PBCard(child: Column(children: [
          for (final change in changes) _changeRow(data, change, _history ? "${intervalLabel(data.intervals[index].interval)}, $days" : days),
        ])),
      ],
    ];
  }

  Widget _changeRow(StatisticsData data, CategoryChange change, String days) {
    final category = data.categories[change.categoryId] ?? data.categories[-1];
    if (category == null) return const SizedBox.shrink();
    final amount = Text(formatSigned(change.after - change.before, _state.settings.currency), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: tabular));
    // large text needs the width for the name
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    return MergeSemantics(child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(spacing: 12, children: [
        CategoryTile(color: category.color, icon: categoryIcon(category.icon, name: category.name, unassigned: change.categoryId == -1)),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(statsCategoryName(change.categoryId, category), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
          Text(days, style: TextStyle(fontSize: 13, color: context.pb.mute)),
          if (stacked) amount,
        ])),
        if (!stacked) amount,
      ]),
    ));
  }

  String _legendTitle(StatisticsData data, IntervalStats month) {
    final bar = _bar;
    if (_history && bar != null && bar < data.intervals.length) return intervalLabel(data.intervals[bar].interval);
    if (_history && data.average() != null) return I18n.translate("averagePerMonth");
    return _history || bar == null ? intervalLabel(month.interval) : I18n.translate("untilDate", placeholders: {"date": _date(_dayOf(month.interval, bar))});
  }

  List<CategoryLegendEntry> _legendEntries(StatisticsData data, IntervalStats month) {
    final bar = _bar;
    final average = _history && (bar == null || bar >= data.intervals.length) && data.average() != null;
    final interval = _history && !average && bar != null ? data.intervals[bar] : month;
    final day = _history ? null : bar;
    return [
      for (final id in _spentCategories(data))
        (
          id: id,
          category: data.categories[id]!,
          amount: average ? data.average(category: id)!.value : interval.spent(category: id, day: day),
          budget: average ? 0.0 : interval.budgetFor(id),
          carriedOver: average ? 0.0 : interval.carriedOverFor(id),
          overspent: average ? null : interval.overspent(category: id, day: day),
        ),
    ];
  }

  static DateTime _dayOf(PBInterval interval, int day) => DateTime(interval.start.year, interval.start.month, interval.start.day + day);

  String _date(DateTime date, [int shift = 0]) => DateFormat.MMMd(I18n.getLocaleString()).format(DateTime(date.year, date.month, date.day + shift));
}
