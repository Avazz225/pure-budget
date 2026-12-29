import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/account_overview.dart';
import 'package:jne_household_app/services/background_jobs.dart';
import 'package:jne_household_app/services/bank_import.dart';
import 'package:jne_household_app/services/csv_export.dart';
import 'package:jne_household_app/services/expense_search.dart';
import 'package:jne_household_app/services/statistics_repository.dart';

import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

AutoExpense flow(int from, int to, double amount, {int day = 1}) => AutoExpense(
  categoryId: -1, amount: amount, description: "flow", bookingPrinciple: "nthDayOfMonth", bookingDay: day, principleMode: "monthly",
  accountId: from, moneyFlow: true, receiverAccountId: to, ratePayment: false,
);

Future<double> balance(int account) async => (await query("SELECT balance FROM bankaccounts WHERE id = ?", [account])).single["balance"] as double;
Future<double> total(String sql, [List<Object?>? args]) async => ((await query(sql, args)).single.values.single as num?)?.toDouble() ?? 0;
double sum(Map<int, double> spent) => spent.values.fold(0.0, (a, b) => a + b);

/// What every place in the app says was spent in [month] of 2026.
Future<Map<String, double>> spentIn(int month, {String filter = "*"}) async {
  final accounts = await helper.getBankAccounts(null);
  final range = PBInterval({"id": -5, "accountId": -1, "start": DateTime(2026, month), "end": DateTime(2026, month + 1)});
  final figures = (await StatisticsRepository().figures([range], filter, accounts, const [], includePlanned: true, now: DateTime(2027))).single;
  double days(DailySpending spending) => spending.values.fold(0.0, (a, day) => a + sum(day));
  return {
    "overview": sum(await helper.getSpentByCategory(filter, range, true, accounts)),
    "statistics": days(figures.booked),
    "report": (await helper.getExpenses(null, filter, range, accounts, withReceived: true)).fold(0.0, (a, e) => a + e.amount),
    "purchases": days(figures.purchased),
    "bookings": (await ExpenseSearch(ExpenseFilter(from: range.start, to: range.end, accounts: accountsOfFilter(filter, accounts))).summary()).sum,
  };
}

Map<String, double> all(double booked, [double? purchased]) =>
  {"overview": booked, "statistics": booked, "report": booked, "purchases": purchased ?? booked, "bookings": purchased ?? booked};

void main() {
  setUp(() async {
    await setUpTestDatabase();
    await clearIntervals();
    await (await helper.database).update("bankaccounts", {"income": 0.0, "balance": 0.0}, where: "id = -1");
  });
  tearDown(tearDownTestDatabase);

  group("months in which the app was not opened", () {
    test("get their intervals, fixed costs and balances", () async {
      final a = await addAccount(income: 1000);
      final category = await addCategory("rent", budgets: {a: 300});
      await addInterval(a, DateTime(2026, 8), DateTime(2026, 9), income: 1000);
      await addExpense(a, DateTime(2026, 8, 3), 100);
      final rent = rule("monthly", "nthDayOfMonth", day: 5, account: a, amount: 300, category: category);
      rent.id = await helper.genericInsert("autoexpenses", rent.toMap());

      expect(await backgroundJobs(now: DateTime(2026, 12, 20)), isTrue);
      expect((await query("SELECT start, end FROM intervals WHERE accountId = ? ORDER BY id", [a])).map((i) => "${i["start"]}".substring(5, 7)), ["08", "09", "10", "11", "12"]);
      expect((await query("SELECT date FROM expenses WHERE autoId = ? ORDER BY date", [rent.id])).map((e) => "${e["date"]}".substring(0, 10)), ["2026-09-05", "2026-10-05", "2026-11-05", "2026-12-05"]);
      expect(await balance(a), 900 + 3 * 700);
      expect(await query("SELECT * FROM realizedCategoryBudgets WHERE accountId = ? AND budget = 300", [a]), hasLength(4));

      expect(await backgroundJobs(now: DateTime(2026, 12, 20)), isFalse);
      expect(await query("SELECT * FROM expenses WHERE autoId = ?", [rent.id]), hasLength(4));
    });

    test("end an installment plan in time", () async {
      final a = await addAccount();
      await addInterval(a, DateTime(2026, 8), DateTime(2026, 9), income: 1000);
      final rate = rule("monthly", "nthDayOfMonth", account: a)
        ..ratePayment = true
        ..rateCount = 2;
      rate.id = await helper.genericInsert("autoexpenses", rate.toMap());
      await backgroundJobs(now: DateTime(2026, 12, 20));
      expect(await query("SELECT * FROM expenses WHERE autoId = ?", [rate.id]), hasLength(2));
    });

    test("settle a credit card once per month, on accounts with other reset days as well", () async {
      final a = await helper.insertBankAccount(accountRow(principle: "nthDayOfMonth", day: 15));
      final card = await addAccount(card: 1, from: a, income: 0);
      await addInterval(a, DateTime(2026, 8, 15), DateTime(2026, 9, 15), income: 1000);
      await addInterval(card, DateTime(2026, 8), DateTime(2026, 9), income: 0);
      await addExpense(card, DateTime(2026, 8, 20), 40);
      final subscription = rule("monthly", "nthDayOfMonth", day: 10, account: card, amount: 10);
      subscription.id = await helper.genericInsert("autoexpenses", subscription.toMap());

      await backgroundJobs(now: DateTime(2026, 11, 20));
      final settled = await query("SELECT substr(date, 1, 10) AS day, amount FROM expenses WHERE autoId = -2 ORDER BY date");
      expect(settled, [{"day": "2026-09-01", "amount": 40.0}, {"day": "2026-10-01", "amount": 10.0}, {"day": "2026-11-01", "amount": 10.0}]);
      // three closed intervals with an income of 1000 each
      expect(await balance(a), 3000 - 60);
    });

    test("start over after many years", () async {
      final a = await addAccount();
      await addInterval(a, DateTime(2010), DateTime(2010, 2), income: 1000);
      await backgroundJobs(now: DateTime(2026, 12, 20));
      expect(await query("SELECT * FROM intervals WHERE accountId = ?", [a]), hasLength(2));
    });
  });

  group("a money flow", () {
    test("is part of the receiver's balance, whatever the order of the accounts", () async {
      final receiver = await addAccount(name: "receiver", income: 0);
      final sender = await addAccount(name: "sender", income: 2000);
      for (final a in [receiver, sender]) {
        await addInterval(a, DateTime(2026, 8), DateTime(2026, 9), income: a == sender ? 2000 : 0);
      }
      final monthly = flow(sender, receiver, 500, day: 3);
      monthly.id = await helper.genericInsert("autoexpenses", monthly.toMap());
      await addExpense(receiver, DateTime(2026, 9, 9), 120);
      await backgroundJobs(now: DateTime(2026, 11, 20));
      // August had no booking; September and October moved 500 each
      expect(await balance(receiver), 1000 - 120);
      expect(await balance(sender), 3 * 2000 - 1000);
    });

    test("is no spending with all accounts, but one of its sender", () async {
      final sender = await addAccount(), receiver = await addAccount();
      final monthly = flow(sender, receiver, 500);
      monthly.id = await helper.genericInsert("autoexpenses", monthly.toMap());
      await helper.genericInsert("expenses", {"accountId": sender, "categoryId": -1, "description": "flow", "date": "2026-11-01 00:01:00", "amount": 500.0, "auto": 1, "autoId": monthly.id});
      await addExpense(receiver, DateTime(2026, 11, 7), 80);
      expect(await spentIn(11), all(80));
      expect(await spentIn(11, filter: "$sender"), all(500));
      expect(await spentIn(11, filter: "$receiver"), all(80));
    });

    for (final (name, end) in [("deleting it", 0), ("deleting its receiver", 1), ("deleting its sender", 2)]) {
      test("stays no spending after $name", () async {
        final sender = await addAccount(income: 0), receiver = await addAccount(income: 0);
        for (final a in [sender, receiver]) {
          await addInterval(a, DateTime(2026, 11), DateTime(2026, 12), income: 0);
        }
        final monthly = flow(sender, receiver, 500);
        monthly.id = await helper.genericInsert("autoexpenses", monthly.toMap());
        await helper.genericInsert("expenses", {"accountId": sender, "categoryId": -1, "description": "flow", "date": "2026-11-01 00:01:00", "amount": 500.0, "auto": 1, "autoId": monthly.id});
        await (switch (end) { 0 => monthly.delete(now: DateTime(2026, 11, 20)), 1 => helper.deleteBankAccount(receiver), _ => helper.deleteBankAccount(sender) });
        expect(await query("SELECT * FROM autoexpenses"), isEmpty);
        expect(await spentIn(11), all(0));
        await backgroundJobs(now: DateTime(2026, 12, 5));
        if (end != 1) expect(await balance(receiver), 500);
        if (end != 2) expect(await balance(sender), -500);
      });
    }

    test("goes to the new receiver from today on", () async {
      final sender = await addAccount(), old = await addAccount(), next = await addAccount();
      for (final a in [sender, old, next]) {
        await addInterval(a, DateTime(2026, 11), DateTime(2026, 12), income: 0);
      }
      final monthly = flow(sender, old, 500, day: 20);
      await monthly.save(now: DateTime(2026, 11, 2));
      monthly.receiverAccountId = next;
      await monthly.save(now: DateTime(2026, 11, 20, 12));
      expect(await total("SELECT SUM(amount) FROM expenses WHERE accountId = ?", [sender]), 500);
      expect(await total("SELECT SUM(amount) FROM expenses WHERE accountId = ?", [old]), 0);
    });
  });

  group("a credit card", () {
    late int account, card;
    setUp(() async {
      account = await addAccount(income: 1000);
      card = await addAccount(card: 1, from: account, income: 0);
      for (final a in [account, card]) {
        await addInterval(a, DateTime(2026, 11), DateTime(2026, 12), income: a == card ? 0 : 1000);
      }
      await addExpense(card, DateTime(2026, 11, 10), 70);
    });

    test("counts its purchases once, before and after the settlement", () async {
      for (final filter in ["*", "$account"]) {
        expect(await spentIn(11, filter: filter), all(70));
      }
      await backgroundJobs(now: DateTime(2026, 12, 5));
      for (final filter in ["*", "$account"]) {
        expect(await spentIn(11, filter: filter), all(0, 70));
        expect(await spentIn(12, filter: filter), all(70, 0));
      }
      final rows = await ExpenseSearch(const ExpenseFilter()).page();
      expect([for (final row in rows) row.repeated], [true, false]);
      final csv = (await CsvExportService.buildCsv()).trim().split("\n");
      expect([for (final line in csv.skip(1)) line.trim().endsWith(",x")], [true, false]);
    });

    test("counts once when it is paid by a money flow or by hand", () async {
      final monthly = flow(account, card, 50, day: 20);
      await monthly.save(now: DateTime(2026, 11, 2));
      expect((await AccountOverview.load(await buildState(), now: DateTime(2026, 11, 25))).openCardAmounts, {card: 20});
      for (final filter in ["*", "$account"]) {
        expect(await spentIn(11, filter: filter), all(70), reason: filter);
      }
      await addExpense(account, DateTime(2026, 11, 21), 15);
      await addExpense(card, DateTime(2026, 11, 21), -15);
      expect(await spentIn(11), all(70));

      await backgroundJobs(now: DateTime(2026, 12, 1, 12));
      // 50 and 15 are paid already, only the rest is left
      expect(await total("SELECT SUM(amount) FROM expenses WHERE autoId = -2"), 5);
      expect(await balance(account), 1000 - 65);
      expect(await total("SELECT SUM(amount) FROM expenses WHERE accountId = ? AND date < '2026-12-02'", [account]), 70);
    });

    test("corrects its settlement for a late booking, once", () async {
      await backgroundJobs(now: DateTime(2026, 12, 5));
      expect(await backgroundJobs(now: DateTime(2026, 12, 5)), isFalse);
      final category = await addCategory("late");
      await addExpense(card, DateTime(2026, 11, 28), 30);
      await addExpense(card, DateTime(2026, 11, 29), 8, category: category);
      expect(await backgroundJobs(now: DateTime(2026, 12, 6)), isTrue);
      expect(await query("SELECT categoryId, amount FROM expenses WHERE autoId = -2 ORDER BY id"), [{"categoryId": -1, "amount": 100.0}, {"categoryId": category, "amount": 8.0}]);
      expect(await total("SELECT SUM(amount) FROM creditCardRefills"), 108);
      expect(await backgroundJobs(now: DateTime(2026, 12, 6)), isFalse);
    });

    test("leaves a settlement of an older version alone", () async {
      await backgroundJobs(now: DateTime(2026, 12, 5));
      final db = await helper.database;
      await db.update("creditCardRefills", {"date": "2026-12-05 09:12:00"});
      await db.update("expenses", {"date": "2026-12-05 09:12:00"}, where: "autoId = -2");
      await addExpense(card, DateTime(2026, 11, 28), 30);
      expect(await backgroundJobs(now: DateTime(2026, 12, 6)), isFalse);
    });

    test("does not count twice after it was deleted", () async {
      await backgroundJobs(now: DateTime(2026, 12, 5));
      await addExpense(card, DateTime(2026, 12, 3), 9);
      await helper.deleteBankAccount(card);
      expect(await spentIn(11), all(0, 0)..["bookings"] = 70);
      final december = await spentIn(12);
      expect((december["overview"], december["statistics"], december["report"], december["bookings"]), (79, 79, 79, 9));
    });

    test("recognizes the debit in a bank statement", () async {
      final category = await addCategory("second");
      await addExpense(card, DateTime(2026, 11, 12), 30, category: category);
      await backgroundJobs(now: DateTime(2026, 12, 5));
      final known = await KnownData.load(await buildState());
      final rows = [
        BankRow(date: DateTime(2026, 12, 7), amount: 100, description: "Kreditkartenabrechnung"),
        BankRow(date: DateTime(2026, 12, 7), amount: 100, description: "Autowerkstatt"),
      ];
      markDuplicates(rows, known);
      expect([for (final row in rows) row.duplicateOf != null], [true, false]);
    });
  });
}
