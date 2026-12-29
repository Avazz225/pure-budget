import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/services/background_jobs.dart';

import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

void main() {
  setUp(setUpTestDatabase);
  tearDown(tearDownTestDatabase);
  final now = DateTime(2026, 12, 5);
  final november = (DateTime(2026, 11), DateTime(2026, 12));

  test("counts an expense at midnight of the first day once", () async {
    final a = await addAccount();
    await addInterval(a, november.$1, november.$2, income: 1000);
    await addExpense(a, DateTime(2026, 11), 400);
    await addExpense(a, DateTime(2026, 11, 10), 100);
    await addExpense(a, DateTime(2026, 12), 30);
    await backgroundJobs(now: now);
    expect(await query("SELECT balance FROM bankaccounts WHERE id = ?", [a]), [{"balance": 500.0}]);
  });

  test("settles credit card spending in categories without a budget", () async {
    final a = await addAccount();
    final card = await addAccount(card: 1, from: a, income: 0);
    final category = await addCategory("no budget");
    await addInterval(card, november.$1, november.$2, income: 0);
    await addExpense(card, DateTime(2026, 11, 10), 70, category: category);
    await addExpense(card, DateTime(2026, 11, 11), 30);
    await backgroundJobs(now: now);
    expect(await query("SELECT SUM(amount) AS s FROM creditCardRefills WHERE accountId = ?", [a]), [{"s": 100.0}]);
    expect(await query("SELECT SUM(amount) AS s FROM expenses WHERE accountId = ?", [a]), [{"s": 100.0}]);
  });

  test("two calls at the same time start one interval", () async {
    final a = await addAccount();
    await addInterval(a, november.$1, november.$2, income: 1000);
    await Future.wait([backgroundJobs(now: now), backgroundJobs(now: now)]);
    expect(await query("SELECT * FROM intervals WHERE accountId = ?", [a]), hasLength(2));
    expect(await query("SELECT balance FROM bankaccounts WHERE id = ?", [a]), [{"balance": 1000.0}]);
  });

  test("a failing account leaves nothing behind and does not stop the others", () async {
    final broken = await addAccount(name: "broken");
    final fine = await addAccount(name: "fine");
    for (final a in [broken, fine]) {
      await addInterval(a, november.$1, november.$2, income: 1000);
    }
    final db = await helper.database;
    await db.execute("CREATE TRIGGER fail BEFORE INSERT ON realizedBankaccounts WHEN NEW.accountId = $broken BEGIN SELECT RAISE(ABORT, 'broken'); END");

    await expectLater(backgroundJobs(now: now), throwsA(anything));
    expect(await query("SELECT * FROM intervals WHERE accountId = ?", [broken]), hasLength(1));
    expect(await query("SELECT balance FROM bankaccounts WHERE id = ?", [broken]), [{"balance": 0.0}]);
    expect(await query("SELECT * FROM intervals WHERE accountId = ?", [fine]), hasLength(2));

    await db.execute("DROP TRIGGER fail");
    expect(await backgroundJobs(now: now), isTrue);
    expect(await query("SELECT balance FROM bankaccounts WHERE id = ?", [broken]), [{"balance": 1000.0}]);
  });

  test("books the rules of the account and snapshots its budgets", () async {
    final a = await addAccount();
    await addCategory("c", budgets: {a: 80});
    await addInterval(a, november.$1, november.$2, income: 1000);
    final ae = rule("weekly", "mon", account: a);
    ae.id = await helper.genericInsert("autoexpenses", ae.toMap());
    await backgroundJobs(now: now);
    expect(await query("SELECT * FROM expenses WHERE autoId = ?", [ae.id]), hasLength(4));
    expect(await query("SELECT * FROM realizedCategoryBudgets WHERE accountId = ? AND budget = 80", [a]), hasLength(1));
  });
}
