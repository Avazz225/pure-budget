import 'dart:math';

import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category.dart';
import 'package:jne_household_app/models/category_budget_plain.dart';
import 'package:jne_household_app/models/category_options.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/category_budgets.dart';
import 'package:sqflite/sqflite.dart';

/// Writes the size of every dynamic pot into its budget of the default account.
///
/// Versions 4.x that share the database treat a category with budget 0 as
/// deleted, so a pot always stores its fixed total, at least 0.01.
Future<void> storePotBudgets(List<BankAccount> accounts, Iterable<CategoryOptions> options) async {
  if (!options.any((o) => o.fixedOnly)) return;
  final helper = DatabaseHelper();
  final List<PBInterval> latest = await helper.getIntervals(limit: 1, filter: "accountId = ?", filterArgs: [-1], order: "id DESC");
  if (latest.isEmpty) return;
  final totals = await CategoryBudgets().fixedTotals("*", latest.first, accounts, options);

  await helper.transaction((db) async {
    final rows = await helper.getCategoryBudgets(dbObj: db);
    for (final MapEntry(key: id, value: total) in totals.entries) {
      final budget = max(total, 0.01);
      final row = rows.where((r) => r.categoryId == id && r.accountId == -1).firstOrNull
        ?? CategoryBudgetPlain({"categoryId": id, "accountId": -1, "budget": 0.0});
      // only real changes, every write is synced
      if ((row.budget - budget).abs() < 0.005) continue;
      row.budget = budget;
      await row.save(dbObj: db);
    }
  });
}

/// Bookings of [categoryId] in the running interval of their account that no
/// rule has made. The settlement of a credit card is not one of them.
Future<List<({int id, double amount})>> manualBookings(int categoryId, {DatabaseExecutor? dbObj}) async {
  final db = dbObj ?? await DatabaseHelper().database;
  final rows = await db.rawQuery("""
    SELECT e.id, e.amount FROM expenses e
    WHERE e.categoryId = ? AND COALESCE(e.auto, 0) = 0 AND COALESCE(e.autoId, -1) != -2
      AND e.date >= COALESCE((SELECT i.start FROM intervals i WHERE i.accountId = e.accountId ORDER BY i.id DESC LIMIT 1), '')
  """, [categoryId]);
  return [for (final row in rows) (id: row["id"] as int, amount: (row["amount"] as num).toDouble())];
}

/// Saves a new or changed category with its options. [moveManualTo] is where
/// the manual bookings of the running period go, null leaves them alone.
Future<void> saveCategory(BudgetState state, Category category, {String? icon, required bool fixedOnly, required bool rollover, int? moveManualTo}) async {
  if (category.category.id == -1) return state.updateRawCategory(category);

  final helper = DatabaseHelper();
  await helper.transaction((db) async {
    await category.category.save(dbObj: db);
    // the rows of other accounts did not change, writing them would sync them over newer ones
    final account = int.tryParse(state.settings.filterBudget) ?? -1;
    for (final row in category.categoryBudgetsPlain.where((r) => r.id == null || r.accountId == account)) {
      row.categoryId = category.category.id!;
      await row.save(dbObj: db);
    }
    if (moveManualTo == null) return;
    for (final booking in await manualBookings(category.category.id!, dbObj: db)) {
      await helper.genericUpdate("expenses", {"id": booking.id, "categoryId": moveManualTo}, dbObj: db);
    }
  });
  // reloads the budgets, notifies and syncs
  await state.updateCategoryOptions(category.category.id!, icon: icon, fixedOnly: fixedOnly, rollover: rollover);
  state.rawCategories = await helper.getCategories(state.settings.filterBudget);
}
