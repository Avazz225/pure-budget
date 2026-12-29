import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/helper/receipt_helper.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/category_options.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/category_budgets.dart';
import 'package:jne_household_app/services/csv_export.dart';
import 'package:jne_household_app/services/pdf_export.dart';
import 'package:jne_household_app/services/statistics.dart';
import 'package:jne_household_app/services/statistics_repository.dart';
import 'package:jne_household_app/widgets_shared/statistics/statistics_table.dart';

import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

void main() {
  setUp(setUpTestDatabase);
  tearDown(tearDownTestDatabase);

  List<BankAccount> accounts(List<(int, bool)> list) => [
    for (final (id, card) in list)
      BankAccount(id: id, name: "$id", balance: 0, income: 0, description: "", budgetResetPrinciple: "monthStart", budgetResetDay: 1, lastSavingRun: "none", transfers: 0, isCreditCard: card, refillsFrom: -1, refillPrincipleMode: "monthly"),
  ];

  IntervalStats stats(DateTime start, DateTime end, DailySpending days, {double budget = 100, IntervalBudgets budgets = (base: const {}, carriedOver: const {})}) => IntervalStats(
    interval: PBInterval({"start": start, "end": end, "accountId": -1}), budget: budget, budgets: budgets, booked: days, purchased: days);

  StatisticsData data(List<IntervalStats> intervals) => StatisticsData(intervals: intervals, selected: intervals.length - 1, month: intervals.last, categories: const {});

  test("the year before is found by date and changes from zero have no percentage", () {
    final all = data([
      stats(DateTime(2025, 12, 2), DateTime(2026, 1, 2), {}),
      stats(DateTime(2026, 11), DateTime(2026, 12), {}),
      stats(DateTime(2026, 12), DateTime(2027), {}),
    ]);
    expect(all.yearBefore(2), 0);
    expect(all.yearBefore(1), isNull);
    expect(formatChange(null, 5, "€"), "–");
    expect(formatChange(0, 5, "€"), isNot(contains("%")));
    expect(formatChange(50, 75, "€"), startsWith("+50.0"));
    expect(formatChange(-50, -75, "€"), startsWith("\u221250.0"));
  });

  test("changes compare up to the same day, a finished month as a whole", () {
    final all = data([
      stats(DateTime(2026, 10), DateTime(2026, 11), {0: {1: 10.0}}),
      stats(DateTime(2026, 11), DateTime(2026, 12), {3: {1: 40.0, 2: 5.0}, 20: {1: 500.0, 3: 9.0}}),
      stats(DateTime(2026, 12), DateTime(2027), {2: {1: 60.0, 2: 5.0}, 25: {1: 900.0}}),
    ]);
    final now = DateTime(2026, 12, 12, 8);
    expect(all.changes(2, now: now), [(categoryId: 1, before: 40.0, after: 60.0)]);
    expect(all.changes(1, now: now).first, (categoryId: 1, before: 10.0, after: 540.0));
    expect(all.changes(0, now: now), isEmpty);
    expect(all.average(now: now)!.value, (10 + 554) / 2);
  });

  test("overspending counts carried over money but never lacks a budget", () {
    final interval = stats(DateTime(2026, 11), DateTime(2026, 12), {0: {1: 60.0}, 4: {1: 20.0, 2: 7.0}}, budgets: (base: {1: 50.0}, carriedOver: {1: 20.0}));
    expect(interval.budgetFor(1), 50);
    expect(interval.overspent(category: 1, day: 3), isNull);
    expect(interval.overspent(category: 1), 10);
    expect(interval.overspent(category: 2), isNull);
    expect(interval.overspent(), isNull);
  });

  test("the floating mean and days across a clock change", () {
    expect(floatingMean([3, 6, 9, 12]), [3, 4.5, 6, 9]);
    expect(daysIn(PBInterval({"start": DateTime(2026, 3), "end": DateTime(2026, 4), "accountId": -1})), 31);
  });

  test("an expense at midnight belongs to one interval", () async {
    await addExpense(-1, DateTime(2026, 11), 40);
    final now = DateTime(2027);
    for (final (month, amount) in [(10, null), (11, 40.0)]) {
      final range = PBInterval({"id": month, "start": DateTime(2026, month), "end": DateTime(2026, month + 1), "accountId": -1});
      for (final filter in ["*", "-1"]) {
        final spending = (await StatisticsRepository().figures([range], filter, accounts([(-1, false)]), const [], includePlanned: true, now: now)).single;
        expect(spending.booked[0]?[-1], amount, reason: "$month $filter");
      }
    }
  });

  test("spending equals the overview, purchases ignore the settlement", () async {
    await clearIntervals();
    final card = await addAccount(card: 1);
    await addInterval(card, DateTime(2026, 11), DateTime(2026, 12));
    await addInterval(card, DateTime(2026, 12), DateTime(2027));
    await addExpense(card, DateTime(2026, 11, 5), 30);
    await addExpense(card, DateTime(2026, 12, 6), 50);
    final settlement = await addExpense(-1, DateTime(2026, 12), 30);
    await helper.genericUpdate("expenses", {"id": settlement, "autoId": -2});
    final all = accounts([(-1, false), (card, true)]);
    double sum(DailySpending days) => days.values.expand((day) => day.values).fold(0.0, (a, b) => a + b);

    for (final (month, booked, purchased) in [(11, 0.0, 30.0), (12, 80.0, 50.0)]) {
      final range = PBInterval({"id": month, "start": DateTime(2026, month), "end": DateTime(2026, month + 1), "accountId": -1});
      final spending = (await StatisticsRepository().figures([range], "*", all, const [], includePlanned: true)).single;
      expect((sum(spending.booked), sum(spending.purchased)), (booked, purchased), reason: "$month");
      final overview = await helper.getSpentByCategory("*", range, true, all);
      expect(overview.values.fold(0.0, (a, b) => a + b), booked);
    }
  });

  test("a dynamic pot has its fixed costs as budget, in the PDF as well", () async {
    await clearIntervals();
    final id = await addInterval(-1, DateTime(2026, 11), DateTime(2026, 12), income: 1000);
    final pot = await addCategory("Pot", budgets: {-1: 5});
    final normal = await addCategory("Food", budgets: {-1: 200});
    await helper.genericInsert("realizedCategoryBudgets", {"intervalId": id, "accountId": -1, "categoryId": normal, "budget": 200.0});
    final options = [CategoryOptions(categoryId: pot, fixedOnly: true)];
    await options.single.save();
    final fixed = await addExpense(-1, DateTime(2026, 11, 4), 70, category: pot);
    await helper.genericUpdate("expenses", {"id": fixed, "auto": 1});
    final range = PBInterval({"id": id, "start": DateTime(2026, 11), "end": DateTime(2026, 12), "accountId": -1});
    final budgets = await StatisticsRepository().budgets(range, "*", 1000, accounts([(-1, false)]), options);
    expect(budgets.base, {normal: 200.0, pot: 70.0, -1: 730.0});
    expect(budgets.carriedOver, isEmpty);

    final bytes = await PdfExportService.buildReport(interval: range, currency: "€", filterBudget: "*");
    expect(String.fromCharCodes(bytes.take(4)), "%PDF");
  });

  test("money carried over stays apart from the budget", () async {
    await clearIntervals();
    final category = await addCategory("Food", budgets: {-1: 100});
    final ranges = <PBInterval>[];
    for (final month in [10, 11]) {
      final id = await addInterval(-1, DateTime(2026, month), DateTime(2026, month + 1), income: 1000);
      await helper.genericInsert("realizedCategoryBudgets", {"intervalId": id, "accountId": -1, "categoryId": category, "budget": 100.0});
      ranges.add(PBInterval({"id": id, "start": DateTime(2026, month), "end": DateTime(2026, month + 1), "accountId": -1}));
    }
    await addExpense(-1, DateTime(2026, 10, 3), 60, category: category);
    await addExpense(-1, DateTime(2026, 11, 3), 120, category: category);
    final options = [CategoryOptions(categoryId: category, rolloverSince: DateTime(2026, 10))];
    await options.single.save();
    final budgets = await StatisticsRepository().budgets(ranges.last, "*", 1000, accounts([(-1, false)]), options);
    expect((budgets.base[category], budgets.carriedOver[category]), (100.0, 40.0));
    expect(await PdfExportService.buildReport(interval: ranges.last, currency: "€", filterBudget: "*"), isNotEmpty);
  });

  test("all intervals at once equal each one alone, also with 10,000 expenses", () async {
    await clearIntervals();
    final a = await addAccount();
    final card = await addAccount(card: 1);
    final rolling = await addCategory("Food", budgets: {-1: 100});
    final pot = await addCategory("Pot", budgets: {-1: 100});
    final ranges = <PBInterval>[];
    for (int month = 0; month < 24; month++) {
      for (final account in [-1, a, card]) {
        final start = DateTime(2024, month + 1);
        final end = DateTime(2024, month + 2);
        final id = await addInterval(account, start, end, income: 1000);
        await helper.genericInsert("realizedCategoryBudgets", {"intervalId": id, "accountId": account, "categoryId": rolling, "budget": 9000.0 + month * 700});
        if (account == -1) ranges.add(PBInterval({"id": id, "start": start, "end": end, "accountId": -1}));
      }
    }
    final db = await helper.database;
    final batch = db.batch();
    for (int i = 0; i < 10000; i++) {
      batch.insert("expenses", {
        "accountId": [-1, a, card][i % 3], "categoryId": [rolling, pot, -1, null][i % 4], "description": "x", "amount": (i * 37 % 9000) / 100,
        "date": formatForSqlite(DateTime(2024, 1, i * 730 ~/ 10000 + 1, i % 24)), "auto": i % 5 == 0 ? 1 : 0, "autoId": i % 5 == 0 ? 1 : i % 97 == 0 ? -2 : -1,
      });
    }
    await batch.commit(noResult: true);
    final options = [CategoryOptions(categoryId: rolling, rolloverSince: DateTime(2024, 3)), CategoryOptions(categoryId: pot, fixedOnly: true)];
    final all = accounts([(-1, false), (a, false), (card, true)]);

    final figures = await StatisticsRepository().figures(ranges, "*", all, options, includePlanned: true);
    for (final (i, range) in ranges.indexed) {
      Matcher near(Map<int, double> values) => equals({for (final entry in values.entries) entry.key: closeTo(entry.value, 0.001)});
      final stats = IntervalStats(interval: range, budget: 0, budgets: figures[i].budgets, booked: figures[i].booked);
      expect(stats.spentByCategory(), near(await helper.getSpentByCategory("*", range, true, all)), reason: "spent $i");
      expect(figures[i].budgets.carriedOver, near(await CategoryBudgets().carriedOver("*", range, all, options)), reason: "carried $i");
      expect(figures[i].budgets.base[pot], closeTo((await CategoryBudgets().fixedTotals("*", range, all, options))[pot]!, 0.001), reason: "pot $i");
    }
    expect(figures.last.budgets.carriedOver[rolling], greaterThan(0));
  });

  test("all accounts add up although their intervals differ", () async {
    await clearIntervals();
    final a = await addAccount(income: 1);
    await addInterval(-1, DateTime(2026, 11), DateTime(2026, 12), income: 100);
    await addInterval(a, DateTime(2026, 10, 25), DateTime(2026, 11, 25), income: 10);
    await addInterval(a, DateTime(2026, 11, 25), DateTime(2026, 12, 25), income: 20);
    final november = PBInterval({"id": 1, "start": DateTime(2026, 11), "end": DateTime(2026, 12), "accountId": -1});
    expect((await StatisticsRepository().incomes([november], "*")).single, 110);
  });

  test("the CSV follows interval and account", () async {
    final a = await addAccount(name: "Giro, main");
    await addExpense(a, DateTime(2026, 11), 1.5, description: "first");
    await addExpense(-1, DateTime(2026, 11, 3), 2, description: "other account");
    await addExpense(a, DateTime(2026, 12), 3, description: "next month");
    final interval = PBInterval({"start": DateTime(2026, 11), "end": DateTime(2026, 12), "accountId": a});
    final csv = await CsvExportService.buildCsv(interval: interval, filterBudget: "$a");
    expect(csv, contains("first"));
    expect(csv, contains('"Giro, main"'));
    expect(csv, isNot(contains("other account")));
    expect(csv, isNot(contains("next month")));
    expect((await CsvExportService.buildCsv()).trim().split("\n"), hasLength(4));
  });

  test("receipt amounts with thousands separators", () {
    double read(String text) => parseReceiptAmount(amountRegex.firstMatch(text)!.group(1)!);
    expect(read("Summe 1.234,56 €"), 1234.56);
    expect(read("Total 1,234.56 USD"), 1234.56);
    expect(read("12,50 €"), 12.5);
    expect(read("1234.56 EUR"), 1234.56);
    expect(normalizeCurrency("zł"), "PLN");
  });
}
