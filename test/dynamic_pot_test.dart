import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_budget.dart';
import 'package:jne_household_app/services/dynamic_pots.dart';
import 'package:jne_household_app/services/followed_ids.dart';
import 'package:jne_household_app/services/forecast.dart';

import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

void main() {
  final now = DateTime.now();
  final month = (DateTime(now.year, now.month), DateTime(now.year, now.month + 1));
  late int id;

  setUp(() async {
    await setUpTestDatabase();
    await clearIntervals();
    await addInterval(-1, month.$1, month.$2, income: 1000);
    id = await addCategory("Subs", budgets: {-1: 50});
  });
  tearDown(tearDownTestDatabase);

  CategoryBudget pot(BudgetState state) => state.categories.firstWhere((c) => c.categoryId == id);
  Future<Object?> stored([int account = -1]) async =>
    (await query("SELECT budget FROM categoryBudgets WHERE categoryId = ? AND accountId = ?", [id, account])).single["budget"];
  // books exactly once: today
  AutoExpense today(double amount, {int account = -1}) => rule("yearly", now.toIso8601String(), amount: amount, category: id, account: account);

  test("the budget follows added, edited, moved and deleted fixed costs at once", () async {
    final state = await buildState();
    await state.updateCategoryOptions(id, fixedOnly: true);
    expect(pot(state).budget, 0);
    expect(await stored(), 0.01, reason: "4.x would treat 0 as deleted");

    final first = today(10);
    await state.addAutoExpense(first);
    final second = today(15.5);
    await state.addAutoExpense(second);
    expect(pot(state).budget, 25.5);
    expect(await stored(), 25.5);
    expect(await query("SELECT budget FROM realizedCategoryBudgets WHERE categoryId = ?", [id]), [{"budget": 25.5}]);
    expect(state.notAssignedBudget, state.totalBudget - 25.5);

    await state.moveItem(second.id!, -1, -1, true);
    expect(pot(state).budget, 10);
    expect(await stored(), 10.0);

    await state.updateOrDeleteAutoExpense(first..amount = 0);
    expect(await query("SELECT * FROM autoexpenses WHERE id = ?", [first.id]), isEmpty);
  });

  test("editing an upcoming fixed cost changes the pot", () async {
    // a day that is still ahead only exists before the last day of the month
    final ahead = DateTime(now.year, now.month, now.day + 1);
    if (!ahead.isBefore(month.$2)) return;
    final state = await buildState();
    await state.updateCategoryOptions(id, fixedOnly: true);
    final cost = rule("yearly", ahead.toIso8601String(), amount: 20, category: id);
    await state.addAutoExpense(cost);
    expect(pot(state).budget, 20);
    await state.updateOrDeleteAutoExpense(cost..amount = 32);
    expect(pot(state).budget, 32);
    expect(await stored(), 32.0);
    await state.updateOrDeleteAutoExpense(cost..amount = 0);
    expect(pot(state).budget, 0);
    expect(await stored(), 0.01);
  });

  test("a reload without changes writes nothing, so nothing is synced", () async {
    final state = await buildState();
    await state.updateCategoryOptions(id, fixedOnly: true);
    await state.addAutoExpense(today(10));
    final before = await query("SELECT COUNT(*) AS n FROM editLog");
    await state.reloadData();
    expect(await query("SELECT COUNT(*) AS n FROM editLog"), before);
  });

  test("a pot under one account shows that account, the default account stores all", () async {
    final other = await addAccount();
    await addInterval(other, month.$1, month.$2, income: 500);
    final state = await buildState("$other");
    await state.updateCategoryOptions(id, fixedOnly: true);
    await state.addAutoExpense(today(10));
    await state.addAutoExpense(today(7, account: other));
    expect(pot(state).budget, 7);
    expect(await stored(), 17.0);
  });

  test("a settled credit card counts for the pot", () async {
    await helper.genericInsert("expenses", {"accountId": -1, "categoryId": id, "description": "card", "date": "${month.$1.toIso8601String().split("T").first} 08:00:00", "amount": 12.0, "auto": 0, "autoId": -2});
    final state = await buildState();
    await state.updateCategoryOptions(id, fixedOnly: true);
    expect((pot(state).budget, pot(state).spent), (12.0, 12.0));
    expect(await manualBookings(id), isEmpty);
  });

  test("pots can never be booked by hand", () async {
    final state = await buildState();
    expect(state.bookableCategories.map((c) => c.categoryId), contains(id));
    await state.updateCategoryOptions(id, fixedOnly: true);
    expect(state.bookableCategories.map((c) => c.categoryId), [-1]);
    await state.reloadData();
    expect(state.bookableCategories.map((c) => c.categoryId), [-1]);
    await state.updateCategoryOptions(id, fixedOnly: false);
    expect(state.bookableCategories.map((c) => c.categoryId), contains(id));
  });

  test("manual bookings are only moved when asked to", () async {
    final booking = await addExpense(-1, month.$1, 5, category: id);
    final old = await addExpense(-1, DateTime(now.year, now.month - 1, 5), 9, category: id);
    final state = await buildState();
    await state.addAutoExpense(today(10));
    expect((await manualBookings(id)).map((b) => b.id), [booking]);

    Future<Object?> categoryOfExpense(int e) async => (await query("SELECT categoryId FROM expenses WHERE id = ?", [e])).single["categoryId"];
    final raw = (await helper.getCategories("*")).firstWhere((c) => c.category.id == id);
    await saveCategory(state, raw, fixedOnly: true, rollover: false);
    expect(await categoryOfExpense(booking), id);

    await saveCategory(state, raw, fixedOnly: true, rollover: false, moveManualTo: -1);
    expect(await categoryOfExpense(booking), -1);
    expect(await categoryOfExpense(old), id, reason: "earlier periods stay as they are");
    expect((pot(state).budget, pot(state).spent), (10.0, 10.0));
  });

  test("rollover can be switched on and off, never for a pot", () async {
    final state = await buildState();
    await state.updateCategoryOptions(id, rollover: true);
    expect(state.categoryOptions[id]!.rolloverSince, month.$1);
    await state.updateCategoryOptions(id, rollover: false);
    await state.reloadData();
    expect(state.categoryOptions[id]!.rolloverSince, isNull);
    await state.updateCategoryOptions(id, rollover: true);
    await state.updateCategoryOptions(id, fixedOnly: true);
    await state.reloadData();
    expect(state.categoryOptions[id]!.rolloverSince, isNull);
  });

  test("a backup keeps icon, pot and rollover", () async {
    final rolling = await addCategory("Food", budgets: {-1: 100});
    final state = await buildState();
    await state.updateCategoryOptions(id, icon: "tv", fixedOnly: true);
    await state.updateCategoryOptions(rolling, icon: "basket", rollover: true);
    final backup = {
      for (final (key, table) in const [("categories", "categories"), ("categoryBudgets", "categoryBudgets"), ("autoexpenses", "autoexpenses"), ("expenses", "expenses"), ("settings", "settings"), ("bankaccounts", "bankaccounts"), ("intervals", "intervals"), ("category_options", "categoryOptions")])
        key: (await helper.exportTable(table)).map((row) => {...row}).toList(),
    };
    await state.updateCategoryOptions(id, icon: "car", fixedOnly: false);
    await state.updateCategoryOptions(rolling, rollover: false);

    await helper.importData(backup);
    await state.reloadAfterImport();
    expect((state.categoryOptions[id]!.icon, state.categoryOptions[id]!.fixedOnly), ("tv", true));
    expect((state.categoryOptions[rolling]!.icon, state.categoryOptions[rolling]!.rolloverSince), ("basket", month.$1));
    expect(state.bookableCategories.map((c) => c.categoryId), isNot(contains(id)));
  });

  test("the rules of a pot are its fixed costs", () async {
    final state = await buildState();
    await state.updateCategoryOptions(id, fixedOnly: true);
    await state.addAutoExpense(today(10));
    final booked = await bookingsIn(state.budgetRanges.first, "*", state.bankAccounts);
    expect(booked.where((b) => b.categoryId == id && b.auto).fold(0.0, (sum, b) => sum + b.amount), pot(state).budget);
  });

  test("saving a category leaves the budgets of other accounts alone", () async {
    final other = await addAccount();
    // adding the account has created its row
    await (await helper.database).update("categoryBudgets", {"budget": 70.0}, where: "accountId = ?", whereArgs: [other]);
    final state = await buildState();
    final opened = (await helper.getCategories("*")).firstWhere((c) => c.category.id == id);
    // another device changes it while the editor is open
    await (await helper.database).update("categoryBudgets", {"budget": 90.0}, where: "accountId = ?", whereArgs: [other]);
    opened.setBudget("*", 55, null);
    await saveCategory(state, opened, fixedOnly: false, rollover: false);
    expect((await stored(), await stored(other)), (55.0, 90.0));
  });

  test("an open editor follows ids that a sync changes", () async {
    final state = await buildState();
    final ids = FollowedIds(state);
    state.sharedDb.lastIdChanges = {"categories": {5: 9}};
    await state.reloadData();
    await state.reloadData(); // the same change again
    state.sharedDb.lastIdChanges = {"categories": {9: 12, 5: 1}};
    await state.reloadData();
    expect((ids.current("categories", 5), ids.current("categories", 7), ids.current("bankaccounts", 5)), (12, 7, 5));
    ids.dispose();
  });
}
