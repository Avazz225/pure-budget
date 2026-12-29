import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category.dart';
import 'package:jne_household_app/models/reminder_settings.dart';
import 'package:jne_household_app/services/bank_import.dart';
import 'package:jne_household_app/shared_database/shared_database.dart';

import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

/// Records what the sync sees instead of reaching a remote.
class _FakeSharedDatabase implements SharedDatabase {
  final List<String> calls = [];

  @override
  Map<String, Map<int, int>> lastIdChanges = {};
  @override
  bool lastProStatus = false;
  @override
  Future<bool> hasPendingChanges() async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #syncWithRemote) return super.noSuchMethod(invocation);
    return _sync();
  }

  Future<List<bool>> _sync() async {
    final count = (await query("SELECT COUNT(*) AS c FROM intervals")).first["c"];
    calls.add("sync with $count intervals");
    return [true, false, false];
  }
}

void main() {
  setUp(setUpTestDatabase);
  tearDown(tearDownTestDatabase);
  final today = DateTime.now();
  final month = (DateTime(today.year, today.month), DateTime(today.year, today.month + 1));
  final previous = (DateTime(today.year, today.month - 1), DateTime(today.year, today.month));

  Category raw(BudgetState state, int id) => state.rawCategories.firstWhere((c) => c.category.id == id);

  test("upkeep syncs, runs the jobs, then syncs the result; parallel calls join", () async {
    await clearIntervals();
    await addInterval(-1, previous.$1, previous.$2, income: 0);
    final state = await buildState();
    final fake = _FakeSharedDatabase();
    state.sharedDb = fake;
    state.settings.sharedDbUrl = "somewhere";
    await Future.wait([state.syncAndRunJobs(), state.syncAndRunJobs()]);
    expect(fake.calls, ["sync with 1 intervals", "sync with 2 intervals"]);
    expect(state.budgetRanges.first.start, month.$1);
    // nothing due any more: only a sync
    await state.syncAndRunJobs();
    expect(fake.calls, hasLength(3));
  });

  test("upkeep without sharing only runs the jobs", () async {
    await clearIntervals();
    await addInterval(-1, previous.$1, previous.$2, income: 0);
    final state = await buildState();
    final fake = _FakeSharedDatabase();
    state.sharedDb = fake;
    await state.syncAndRunJobs();
    expect(fake.calls, isEmpty);
    expect(state.budgetRanges, hasLength(2));
  });

  test("the total budget follows the filter", () async {
    final a = await addAccount(income: 3000);
    final b = await addAccount(income: 500);
    for (final (id, income) in [(a, 3000.0), (b, 500.0)]) {
      await addInterval(id, month.$1, month.$2, income: income);
    }
    expect((await buildState("$a")).totalBudget, 3000);
    expect((await buildState()).totalBudget, 3500);
  });

  test("a new budget reaches the running interval, not the ones before", () async {
    final a = await addAccount();
    await addInterval(a, previous.$1, previous.$2, income: 1000);
    final current = await addInterval(a, month.$1, month.$2, income: 1000);
    final category = await addCategory("c", budgets: {a: 100, -1: 0});
    final state = await buildState("$a");
    final c = raw(state, category)..setBudget("$a", 250, null);
    await state.updateRawCategory(c);
    expect(await query("SELECT intervalId, budget FROM realizedCategoryBudgets WHERE categoryId = ? AND accountId = ?", [category, a]), [{"intervalId": current, "budget": 250.0}]);
  });

  test("under all accounts only the default account is edited", () async {
    final a = await addAccount();
    final category = await addCategory("c", budgets: {a: 100, -1: 20});
    final state = await buildState();
    final c = raw(state, category);
    expect(c.budgetFor("*")!.budget, 20);
    c.setBudget("*", 30, a);
    await state.updateRawCategory(c);
    expect(await query("SELECT budget FROM categoryBudgets WHERE categoryId = ? ORDER BY accountId", [category]), [{"budget": 30.0}, {"budget": 100.0}]);

    // the override can be removed again
    c.setBudget("*", 30, null);
    await state.updateRawCategory(c);
    expect(await query("SELECT * FROM categoryBudgets WHERE overrideBankAccount IS NOT NULL"), isEmpty);
  });

  test("deleting a category: one account keeps the others, all accounts removes it", () async {
    final a = await addAccount();
    final category = await addCategory("c", budgets: {a: 100, -1: 20});
    var state = await buildState("$a");
    await state.updateRawCategory(raw(state, category)..clearBudget("$a"));
    state = await buildState();
    expect(raw(state, category).budget, 20);
    await state.updateRawCategory(raw(state, category)..clearBudget("*"));
    await state.reloadData();
    expect(state.rawCategories.any((c) => c.category.id == category), isFalse);
  });

  test("editing an account starts from its current values, not the shown period", () async {
    final a = await addAccount(income: 2000);
    await addInterval(a, previous.$1, previous.$2, income: 700);
    await addInterval(a, month.$1, month.$2, income: 2000);
    final state = await buildState("$a");
    state.range = 1;
    await state.loadBankAccounts();
    expect(state.bankAccounts.firstWhere((acc) => acc.id == a).income, 700);
    expect((await state.getCurrentBankAccount(a)).income, 2000);
  });

  test("an account can be added and edited with bool and int flags", () async {
    final state = await buildState();
    for (final flag in [true, 1]) {
      await state.addBankAccount({...accountRow(name: "card $flag"), "isCreditCard": flag});
      final id = (await query("SELECT id FROM bankaccounts WHERE name = ?", ["card $flag"])).single["id"] as int;
      expect((await state.getCurrentBankAccount(id)).isCreditCard, isTrue);
      expect(await query("SELECT * FROM intervals WHERE accountId = ?", [id]), hasLength(1));
      await state.updateOrDeleteBankAccount({...accountRow(name: "card $flag"), "isCreditCard": flag}, id, false);
      expect((await state.getCurrentBankAccount(id)).isCreditCard, isTrue);
    }
  });

  test("a stale settings copy does not undo other changes", () async {
    final stale = await helper.getSettings();
    final other = await helper.getSettings()..currency = "\$";
    await other.save();
    await helper.saveReminder(ReminderSettings(enabled: false, time: const TimeOfDay(hour: 8, minute: 0), days: {}));
    stale.includePlanned = true;
    await stale.save();
    final result = await helper.getSettings();
    expect(result.currency, "\$");
    expect(result.includePlanned, isTrue);
    expect((await helper.loadReminder()).enabled, isFalse);
  });

  test("spending is grouped per category", () async {
    final category = await addCategory("c", budgets: {-1: 50});
    await addExpense(-1, month.$1, 5, category: category);
    await addExpense(-1, month.$1, 7, category: category);
    await addExpense(-1, month.$2, 100, category: category); // next interval
    await addExpense(-1, month.$1, 3);
    final state = await buildState();
    expect({for (final c in state.categories) c.categoryId: c.spent}, {category: 12.0, -1: 3.0});
  });

  test("an expense counts in the second it was saved", () async {
    final state = await buildState();
    state.settings.includePlanned = false;
    // both within one second, as on a fast phone
    while (DateTime.now().millisecond > 700) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
    await state.saveExpense(Expense({"accountId": -1, "categoryId": -1, "description": "", "date": formatForSqlite(DateTime.now()), "amount": 12.5, "auto": 0, "autoId": -1}));
    expect(state.categories.fold(0.0, (sum, c) => sum + c.spent), 12.5);
  });

  test("an import on a connected device starts a sync", () async {
    final state = await buildState();
    final fake = _FakeSharedDatabase();
    state.sharedDb = fake;
    state.settings
      ..sharedDbUrl = "somewhere"
      ..syncMode = "instant";
    state.sharedDbConnected = true;
    await BankImport().run(state, [BankRow(date: today, amount: 5, description: "a")], accountId: -1, name: "a.csv");
    // the sync runs in the background
    await Future.delayed(const Duration(milliseconds: 200));
    expect(fake.calls, hasLength(1));
  });
}
