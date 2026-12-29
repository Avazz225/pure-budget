import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/services/expense_search.dart';

import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

void main() {
  setUp(setUpTestDatabase);
  tearDown(tearDownTestDatabase);

  Future<List<String>> find(ExpenseFilter filter, {Map<int, String> categories = const {}, Map<int, String> accounts = const {}}) async =>
      (await ExpenseSearch(filter, categoryNames: categories, accountNames: accounts).page()).map((e) => e.description).toList();

  test("finds text, names and amounts", () async {
    await addExpense(-1, DateTime(2026, 1, 1), 23.8, description: "Ärzte 100% Live");
    await addExpense(-1, DateTime(2026, 1, 2), 230, description: "Rewe_Markt", category: 4);
    await addExpense(7, DateTime(2026, 1, 3), 1234.5, description: "Sofa 23");
    await addExpense(-1, DateTime(2026, 1, 4), -23.05, description: "Erstattung");

    expect(await find(const ExpenseFilter(text: "ärzte")), ["Ärzte 100% Live"]);
    expect(await find(const ExpenseFilter(text: "ÄRZTE")), ["Ärzte 100% Live"]);
    expect(await find(const ExpenseFilter(text: "%")), ["Ärzte 100% Live"]);
    expect(await find(const ExpenseFilter(text: "_")), ["Rewe_Markt"]);
    expect(await find(const ExpenseFilter(text: r"\")), isEmpty);
    expect(await find(const ExpenseFilter(text: "'; --")), isEmpty);
    expect(await find(const ExpenseFilter(text: "23,80")), ["Ärzte 100% Live"]);
    expect(await find(const ExpenseFilter(text: "23.80")), ["Ärzte 100% Live"]);
    expect(await find(const ExpenseFilter(text: "23")), ["Erstattung", "Sofa 23", "Ärzte 100% Live"]);
    expect(await find(const ExpenseFilter(text: "1.234,5")), ["Sofa 23"]);
    expect(await find(const ExpenseFilter(text: "rewe 230")), ["Rewe_Markt"]);
    expect(await find(const ExpenseFilter(text: "möbel"), accounts: {7: "Möbelkonto"}), ["Sofa 23"]);
    expect(await find(const ExpenseFilter(text: "lebens"), categories: {4: "Lebensmittel"}), ["Rewe_Markt"]);
  });

  test("combines filters", () async {
    for (final (i, (account, category, amount)) in [(-1, 1, 5.0), (-1, 2, 10.0), (3, 1, 20.0), (3, 2, -20.0)].indexed) {
      await addExpense(account, DateTime(2026, 1, i + 1), amount, category: category, description: "$i");
    }
    await helper.genericUpdate("expenses", {"id": 1, "auto": 1});
    expect(await find(const ExpenseFilter(accounts: {3})), ["3", "2"]);
    expect(await find(const ExpenseFilter(accounts: {})), isEmpty);
    expect(await find(const ExpenseFilter(categories: {1}, accounts: {3, -1})), ["2", "0"]);
    expect(await find(const ExpenseFilter(min: 10, max: 20)), ["3", "2", "1"]);
    expect(await find(const ExpenseFilter(fixed: true)), ["0"]);
    expect(await find(ExpenseFilter(from: DateTime(2026, 1, 2), to: DateTime(2026, 1, 4))), ["2", "1"]);
  });

  test("pages do not skip or repeat bookings of the same moment", () async {
    final db = await helper.database;
    final batch = db.batch();
    for (int i = 0; i < 5000; i++) {
      batch.insert("expenses", {"date": "2026-01-0${i % 3 + 1} 00:00:00", "amount": 1.0, "accountId": -1, "categoryId": -1, "description": "$i"});
    }
    await batch.commit(noResult: true);
    final search = ExpenseSearch(const ExpenseFilter());
    final all = <Expense>[];
    while (true) {
      final page = await search.page(after: all.lastOrNull, limit: 700);
      if (page.isEmpty) break;
      all.addAll(page);
      // new bookings on top do not shift the pages
      await addExpense(-1, DateTime(2026, 2), 1);
    }
    expect(all.map((e) => e.id).toSet(), hasLength(5000));
    expect(all, hasLength(5000));
    expect([for (int i = 1; i < all.length; i++) all[i].date.isAfter(all[i - 1].date)], everyElement(isFalse));
  });

  test("sums the days and what is still ahead", () async {
    final now = DateTime.now();
    await addExpense(-1, DateTime(now.year - 1, 5, 1, 8), 1.5);
    await addExpense(-1, DateTime(now.year - 1, 5, 1, 9), 2);
    await addExpense(-1, DateTime(now.year + 1, 5, 1), 10);
    final summary = await ExpenseSearch(const ExpenseFilter()).summary();
    expect((summary.count, summary.sum, summary.planned), (3, 13.5, 10));
    expect(summary.days["${now.year - 1}-05-01"], 3.5);
    expect((await ExpenseSearch(const ExpenseFilter(text: "nichts")).summary()).count, 0);
  });

  test("an account brings the credit cards it settles", () async {
    BankAccount account(int id, {int? from}) => BankAccount(id: id, name: "", balance: 0, income: 0, description: "", budgetResetPrinciple: "", budgetResetDay: 1, lastSavingRun: "", transfers: 0, isCreditCard: from != null, refillsFrom: from ?? -1, refillPrincipleMode: "");
    final accounts = [account(-1), account(2), account(3, from: 2), account(4, from: -1)];
    expect(accountsOfFilter("*", accounts), isNull);
    expect(accountsOfFilter("2", accounts), {2, 3});
    expect(accountsOfFilter("-1", accounts), {-1, 4});
  });

  test("a deleted booking comes back under its id", () async {
    final id = await addExpense(-1, DateTime(2026, 1, 1), 5, description: "Eis");
    final state = await buildState();
    final expense = Expense((await query("SELECT * FROM expenses")).single);
    await state.deleteExpense(expense);
    await restoreExpense(state, expense);
    expect((await query("SELECT * FROM expenses")).single["id"], id);

    await state.deleteExpense(expense);
    await addExpense(-1, DateTime(2026, 1, 2), 6);
    await restoreExpense(state, expense);
    expect(await query("SELECT * FROM expenses"), hasLength(2));
  });
}
