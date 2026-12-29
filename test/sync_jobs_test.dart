import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/services/background_jobs.dart';
import 'package:jne_household_app/services/bank_import.dart';

import 'helpers/fixtures.dart';
import 'helpers/sync_environment.dart';

void main() {
  late SyncEnvironment env;
  setUp(() async => env = await SyncEnvironment.create());

  /// Two connected devices with an account and its credit card, last opened in August.
  Future<(Device, Device, int, int)> devices() async {
    final a = await env.device("a"), b = await env.device("b");
    await a.addNewTables();
    await b.addNewTables();
    await a.use();
    await clearIntervals();
    final account = await addAccount(income: 1000);
    final card = await addAccount(name: "card", card: 1, from: account, income: 0);
    for (final id in [account, card]) {
      await addInterval(id, DateTime(2026, 8), DateTime(2026, 9), income: id == card ? 0 : 1000);
    }
    await addExpense(card, DateTime(2026, 8, 10), 70);
    final rent = rule("monthly", "nthDayOfMonth", day: 5, account: account, amount: 300);
    await helper.genericInsert("autoexpenses", rent.toMap());
    expect(await a.connect(), isTrue);
    expect(await b.connect(), isTrue);
    return (a, b, account, card);
  }

  Future<void> catchUp(Device device) async {
    await device.use();
    await backgroundJobs(now: DateTime(2026, 11, 20));
  }

  test("two devices that both catch up offline book everything once", () async {
    final (a, b, account, card) = await devices();
    // each device has a purchase the other one does not know yet
    await a.use();
    await addExpense(card, DateTime(2026, 10, 4), 20);
    await catchUp(a);
    await b.use();
    await addExpense(card, DateTime(2026, 10, 5), 5);
    await catchUp(b);

    for (final device in [a, b, a]) {
      expect(await device.sync(), isTrue);
    }
    for (final device in [a, b]) {
      await catchUp(device);
      expect(await device.sync(), isTrue);
    }
    await a.sync();
    await env.expectConverged([a, b]);
    for (final device in [a, b]) {
      await device.use();
      expect(await query("SELECT * FROM intervals WHERE accountId = ?", [account]), hasLength(4));
      expect(await query("SELECT * FROM expenses WHERE auto = 1"), hasLength(3));
      expect(await query("SELECT substr(date, 1, 10) AS day, amount FROM expenses WHERE autoId = -2 ORDER BY date"), [
        {"day": "2026-09-01", "amount": 70.0}, {"day": "2026-11-01", "amount": 25.0},
      ]);
      expect((await query("SELECT SUM(amount) AS s FROM creditCardRefills")).single["s"], 95.0);
    }
  });

  test("an imported bank statement reaches the other device, undoing it as well", () async {
    final (a, b, account, _) = await devices();
    await a.use();
    final state = await buildState();
    final rows = [for (int i = 0; i < 300; i++) BankRow(date: DateTime(2026, 8, 1 + i % 28), amount: 1.0 + i, description: "import $i")];
    await BankImport().run(state, rows, accountId: account, name: "bank.csv");
    expect(await a.sync(), isTrue);
    expect(await b.sync(), isTrue);
    await env.expectConverged([a, b]);
    expect((await b.expenses).where((e) => e.startsWith("import")), hasLength(300));

    await a.use();
    final batch = (await BankImport().batches()).single;
    await BankImport().undo(state, batch, (await BankImport().content(batch)).untouched);
    await a.sync();
    await b.sync();
    expect((await b.expenses).where((e) => e.startsWith("import")), isEmpty);
    await env.expectConverged([a, b]);
  });
}
