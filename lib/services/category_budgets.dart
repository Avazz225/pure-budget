import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/category_options.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/transfers.dart';

/// Budgets of dynamic pots and carried over leftovers. Both are calculated from
/// the bookings whenever they are shown, so a late correction is never missed.
class CategoryBudgets {
  final DatabaseHelper _db = DatabaseHelper();

  Future<Map<int, CategoryOptions>> loadOptions() async {
    final List rows = await _db.genericSelect("categoryOptions", order: "id");
    // two devices may have created options for the same category
    return {for (final row in rows) row["categoryId"] as int: CategoryOptions.fromMap(row)};
  }

  /// Sum of the fixed costs per dynamic pot in the whole [range], bookings that
  /// are still ahead included.
  Future<Map<int, double>> fixedTotals(String filter, PBInterval range, List<BankAccount> accounts, Iterable<CategoryOptions> options) async {
    final pots = options.where((o) => o.fixedOnly).map((o) => o.categoryId).toSet();
    if (pots.isEmpty) return {};
    final totals = await _db.getSpentByCategory(filter, range, true, accounts, autoOnly: true);
    return {for (final id in pots) id: totals[id] ?? 0.0};
  }

  /// What is left over from the intervals before [range]. A category that was
  /// overspent starts the next interval at zero, never with a debt.
  Future<Map<int, double>> carriedOver(String filter, PBInterval range, List<BankAccount> accounts, Iterable<CategoryOptions> options) async {
    final rolling = options.where((o) => o.rolloverSince != null && !o.fixedOnly).toList();
    if (rolling.isEmpty) return {};

    final accountId = filter == "*" ? -1 : int.parse(filter);
    final since = rolling.map((o) => o.rolloverSince!).reduce((a, b) => a.isBefore(b) ? a : b);
    final List<PBInterval> earlier = await _db.getIntervals(
      filter: "accountId = ? AND start >= ? AND start < ?",
      filterArgs: [accountId, formatForSqlite(since), formatForSqlite(range.start)],
      order: "start",
    );

    // credit cards show up through their settlement, counting both would double them
    final sources = accounts.where((a) => !a.isCreditCard && (filter == "*" || a.id == accountId)).map((a) => a.id).toList();
    final db = await _db.database;
    final result = <int, double>{};
    for (final interval in earlier) {
      final budgets = await _db.getBudgetsForInterval(interval.id!, filter);
      final rows = await db.rawQuery(
        "SELECT categoryId, SUM(amount) AS spent FROM expenses WHERE date >= ? AND date < ? AND accountId IN (${List.filled(sources.length, "?").join(",")})${filter == "*" ? " AND NOT ${isInternal("expenses")}" : ""} GROUP BY categoryId",
        [formatForSqlite(interval.start), formatForSqlite(interval.end), ...sources],
      );
      final spent = {for (final row in rows) row["categoryId"] as int?: (row["spent"] as num?)?.toDouble() ?? 0.0};
      for (final option in rolling) {
        if (interval.start.isBefore(option.rolloverSince!)) continue;
        final id = option.categoryId;
        final left = (result[id] ?? 0.0) + (budgets[id] ?? 0.0) - (spent[id] ?? 0.0);
        result[id] = left > 0 ? left : 0.0;
      }
    }
    return result;
  }
}
