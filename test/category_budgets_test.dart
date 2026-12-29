import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/models/category_options.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/category_budgets.dart';

import 'helpers/test_database.dart';

void main() {
  setUp(setUpTestDatabase);
  tearDown(tearDownTestDatabase);

  Future<PBInterval> interval(int id, int month, double budget) async {
    final db = await DatabaseHelper().database;
    await db.insert("intervals", {"id": id, "start": "2026-0$month-01 00:00:00", "end": "2026-0${month + 1}-01 00:00:00", "accountId": -1});
    await db.insert("realizedCategoryBudgets", {"intervalId": id, "accountId": -1, "categoryId": 5, "budget": budget});
    return (await DatabaseHelper().getIntervals(filter: "id = ?", filterArgs: [id])).first;
  }

  Future<void> expense(String date, double amount, {int auto = 0}) async => (await DatabaseHelper().database)
    .insert("expenses", {"date": date, "amount": amount, "accountId": -1, "categoryId": 5, "description": "x", "auto": auto});

  setUp(() async {
    final db = await DatabaseHelper().database;
    await db.delete("intervals");
    await db.insert("categories", {"id": 5, "name": "Subs", "color": "#ff0000", "position": 1});
  });

  test("a dynamic pot is as large as its fixed costs, planned ones included", () async {
    final range = await interval(11, 3, 0);
    await expense("2026-03-01 00:01:00", 10, auto: 1);
    await expense("2026-03-31 00:01:00", 15.5, auto: 1);
    await expense("2026-03-05 12:00:00", 99);
    final accounts = await DatabaseHelper().getBankAccounts(null);
    final totals = await CategoryBudgets().fixedTotals("*", range, accounts, [CategoryOptions(categoryId: 5, fixedOnly: true)]);
    expect(totals, {5: 25.5});
  });

  test("a dynamic pot exists without a budget, other categories do not", () async {
    expect((await DatabaseHelper().getCategories("*")).any((c) => c.category.id == 5), isFalse);
    await CategoryOptions(categoryId: 5, fixedOnly: true).save();
    expect((await DatabaseHelper().getCategories("*")).any((c) => c.category.id == 5), isTrue);
  });

  test("leftovers add up since the start, overspending resets them to zero", () async {
    await interval(9, 1, 100); // before rollover was switched on
    await interval(10, 2, 100);
    await interval(11, 3, 100);
    final april = await interval(12, 4, 100);
    final may = await interval(13, 5, 100);
    await expense("2026-02-10 00:00:00", 70);
    await expense("2026-03-10 00:00:00", 60);
    await expense("2026-04-10 00:00:00", 500);
    final accounts = await DatabaseHelper().getBankAccounts(null);
    final options = [CategoryOptions(categoryId: 5, rolloverSince: DateTime(2026, 2, 1))];
    expect(await CategoryBudgets().carriedOver("*", april, accounts, options), {5: 70.0});
    expect(await CategoryBudgets().carriedOver("*", may, accounts, options), {5: 0.0});
  });

  test("money keeps two digits and a real minus", () {
    expect(formatMoney(-1234.5, "€"), "\u22121,234.50\u00A0€");
    expect(formatMoney(-0.001, "€"), "0.00\u00A0€");
  });
}
