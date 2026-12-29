import 'dart:ui';

import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/statistics_repository.dart';

/// Name and look of a category, also of one that was deleted meanwhile.
typedef StatsCategory = ({String name, Color color, String? icon, bool fixedOnly});

/// Spending of one category up to the same day of two intervals.
typedef CategoryChange = ({int categoryId, double before, double after});

/// Budgets and spending of one interval.
class IntervalStats {
  final PBInterval interval;

  /// Budget of the whole interval.
  final double budget;
  final IntervalBudgets budgets;
  final DailySpending booked;
  final DailySpending purchased;

  const IntervalStats({required this.interval, required this.budget, required this.budgets, this.booked = const {}, this.purchased = const {}});

  /// Money spent per category until [day], for the whole interval without it.
  Map<int, double> spentByCategory({int? day}) => _sum(booked, day);

  double spent({int? category, int? day}) {
    final sums = spentByCategory(day: day);
    return category == null ? sums.values.fold(0.0, (sum, value) => sum + value) : sums[category] ?? 0.0;
  }

  double budgetFor(int? category) => switch (category) {
    null => budget,
    -1 => unassignedBudget(budget, budgets.base),
    _ => budgets.base[category] ?? 0.0,
  };

  /// Zero for all categories together: like on the overview, their budget is the
  /// income alone.
  double carriedOverFor(int? category) => budgets.carriedOver[category] ?? 0.0;

  /// How much more was spent than there was, null while nothing was exceeded. An
  /// interval without any budget has none to exceed.
  double? overspent({int? category, int? day}) {
    final available = budgetFor(category) + carriedOverFor(category);
    final over = spent(category: category, day: day) - available;
    return available > 0 && over > 0.004 ? over : null;
  }

  /// The day of the interval [now] is on, null if it is over or ahead.
  int? today(DateTime now) {
    final day = daysBetween(interval.start, now);
    return day < 0 || day >= daysIn(interval) ? null : day;
  }

  static Map<int, double> _sum(DailySpending days, int? until) {
    final result = <int, double>{};
    for (final day in days.entries) {
      if (until != null && day.key > until) continue;
      for (final entry in day.value.entries) {
        result[entry.key] = (result[entry.key] ?? 0.0) + entry.value;
      }
    }
    return result;
  }
}

/// Everything the statistics show for the account filter and period of a
/// [BudgetState].
class StatisticsData {
  /// Oldest first.
  final List<IntervalStats> intervals;

  /// Position of the selected period in [intervals].
  final int selected;

  /// The selected period with the budget of the overview, which includes the
  /// savings if the user wants that. Null while there is no interval.
  final IntervalStats? month;
  final Map<int, StatsCategory> categories;

  const StatisticsData({required this.intervals, required this.selected, required this.month, required this.categories});

  static Future<StatisticsData> load(BudgetState state, {DateTime? now}) async {
    final repository = StatisticsRepository();
    final ranges = state.budgetRanges.reversed.toList();
    final filter = state.settings.filterBudget;
    final accounts = state.bankAccounts.toList();
    final options = Map.of(state.categoryOptions);
    final range = state.range;
    final totalBudget = state.totalBudget;
    final transfers = filter == "*" ? 0.0 : state.getTransfers(int.parse(filter));

    final incomes = await repository.incomes(ranges, filter);
    final figures = await repository.figures(ranges, filter, accounts, options.values, includePlanned: state.settings.includePlanned, now: now);
    IntervalStats stats(int i, double budget) =>
      IntervalStats(interval: ranges[i], budget: budget, budgets: figures[i].budgets, booked: figures[i].booked, purchased: figures[i].purchased);

    final selected = ranges.length - 1 - range;
    final categories = await DatabaseHelper().getCategoriesPlain();
    return StatisticsData(
      intervals: [for (final (i, income) in incomes.indexed) stats(i, income + transfers)],
      selected: selected,
      month: ranges.isEmpty ? null : stats(selected, totalBudget),
      categories: {
        for (final category in categories)
          category.id!: (
            name: category.name,
            color: hexToColor(category.color),
            icon: options[category.id]?.icon,
            fixedOnly: options[category.id]?.fixedOnly ?? false,
          ),
      },
    );
  }

  /// The categories that changed most against the interval before [index],
  /// biggest change first. A running interval is compared up to today.
  List<CategoryChange> changes(int index, {DateTime? now, int count = 3}) {
    if (index < 1) return [];
    final day = intervals[index].today(now ?? DateTime.now());
    final after = IntervalStats._sum(intervals[index].purchased, day);
    final before = IntervalStats._sum(intervals[index - 1].purchased, day);
    final result = [
      for (final id in {...after.keys, ...before.keys})
        (categoryId: id, before: before[id] ?? 0.0, after: after[id] ?? 0.0),
    ];
    result.removeWhere((c) => (c.after - c.before).abs() < 0.005);
    result.sort((a, b) => (b.after - b.before).abs().compareTo((a.after - a.before).abs()));
    return result.take(count).toList();
  }

  /// Position of the interval one year before the one at [index].
  int? yearBefore(int index) {
    final start = intervals[index].interval.start;
    // starts move by some days, for example with the first business day
    final match = intervals.indexWhere((i) => daysBetween(DateTime(start.year - 1, start.month, start.day), i.interval.start).abs() < 15);
    return match == -1 ? null : match;
  }

  /// Average of the intervals that are over, with the first and last of them.
  /// The running interval would pull it down.
  ({double value, IntervalStats first, IntervalStats last})? average({int? category, DateTime? now}) {
    final over = intervals.where((i) => i.today(now ?? DateTime.now()) == null).toList();
    if (over.isEmpty) return null;
    final sum = over.fold(0.0, (sum, i) => sum + i.spent(category: category));
    return (value: sum / over.length, first: over.first, last: over.last);
  }
}

/// Average of each value and up to two before it.
List<double> floatingMean(List<double> values) => [
  for (int i = 0; i < values.length; i++)
    values.sublist(i < 2 ? 0 : i - 2, i + 1).reduce((a, b) => a + b) / (i < 2 ? i + 1 : 3),
];

/// Change against [before] in percent, null if there was nothing before.
double? percentChange(double before, double after) => before == 0 ? null : (after - before) / before.abs() * 100;
