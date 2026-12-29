import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

const _tables = {
  "autoexpenses": "autoexpenses", "categories": "categories", "expenses": "expenses", "settings": "settings",
  "bankaccounts": "bankaccounts", "categoryBudgets": "categoryBudgets", "creditCardRefills": "creditCardRefills",
  "editLog": "editLog", "intervals": "intervals", "realized_bankaccounts": "realizedBankaccounts",
  "realized_categorybudgets": "realizedCategoryBudgets", "realized_autoexpenses": "realizedAutoexpenses",
};

Future<Map<String, dynamic>> _backup() async => jsonDecode(jsonEncode({
  for (final t in _tables.entries) t.key: await helper.exportTable(t.value),
}));

Future<List> _log() async => (await query("SELECT affectedTable, affectedId, type FROM editLog ORDER BY id")).map((e) => e.values.join(" ")).toList();

void main() {
  setUp(setUpTestDatabase);
  tearDown(tearDownTestDatabase);

  group("import", () {
    test("restores a backup completely, drops the log", () async {
      await addExpense(-1, DateTime(2026, 5, 5), 12);
      await helper.insertRefill({"accountId": -1, "creditAccountId": 1, "amount": 5.0, "categoryId": -1, "date": "2026-12-01 00:00:00"});
      final backup = await _backup();
      await addExpense(-1, DateTime(2026, 5, 6), 13);
      await helper.importData(backup);
      final restored = await _backup();
      for (final key in _tables.keys.where((k) => k != "editLog")) {
        expect(restored[key], backup[key], reason: key);
      }
      expect(restored["editLog"], isEmpty);
    });

    test("accepts old backups without the newer tables", () async {
      await addExpense(-1, DateTime(2026, 5, 5), 12);
      final backup = await _backup();
      for (final key in ["creditCardRefills", "intervals", "editLog", "realized_bankaccounts", "realized_categorybudgets", "realized_autoexpenses"]) {
        backup.remove(key);
      }
      (backup["expenses"] as List).first["columnOfAnotherVersion"] = 1;
      await helper.importData(backup);
      expect(await query("SELECT amount FROM expenses"), [{"amount": 12.0}]);
      // the state starts the missing interval
      final state = await buildState();
      await state.reloadAfterImport();
      expect(state.budgetRanges, hasLength(1));
    });

    test("keeps what belongs to the device", () async {
      final backup = await _backup();
      final foreign = (backup["settings"] as List).first as Map<String, dynamic>;
      foreign.addAll({"currency": "\$", "isDesktopPro": 1, "sharedDbUrl": "other", "lastProcessedBatchId": 99, "lastSync": "2020-01-01 00:00:00", "syncMode": "manual", "syncFrequency": 9});
      foreign.remove("isPro");
      final db = await helper.database;
      await db.update("settings", {"isPro": 1, "sharedDbUrl": "mine", "lastProcessedBatchId": 7});
      await helper.importData(backup);
      final settings = await helper.getSettings();
      expect(settings.currency, "\$");
      expect([settings.isPro, settings.isDesktopPro, settings.sharedDbUrl, settings.lastProcessedBatchId, settings.lastSync, settings.syncMode, settings.syncFrequency],
          [true, false, "mine", 7, "none", "instant", 1]);
    });

    test("an unusable backup changes nothing", () async {
      await addExpense(-1, DateTime(2026, 5, 5), 12);
      final before = await _backup();
      await expectLater(helper.importData({"foo": 1}), throwsA(anything));
      final broken = await _backup();
      (broken["expenses"] as List).add(Map.of((broken["expenses"] as List).first as Map)); // duplicate id
      await expectLater(helper.importData(broken), throwsA(anything));
      expect(await _backup(), before);
    });

    test("falls back to all accounts when the filtered one is gone", () async {
      final state = await buildState();
      final db = await helper.database;
      await db.update("settings", {"filterBudget": "42"});
      await state.reloadAfterImport();
      expect(state.settings.filterBudget, "*");
    });
  });

  group("edit log", () {
    Future<void> markPushed() async => (await helper.database).update("editLog", {"sharedBatchId": 5});

    test("deleting a synced row after an update logs only the deletion", () async {
      final id = await addExpense(-1, DateTime(2026, 5, 5), 1);
      await (await helper.database).delete("editLog");
      await helper.genericUpdate("expenses", {"id": id, "amount": 6.0});
      await helper.genericDelete("expenses", id);
      expect(await _log(), ["expenses $id delete"]);
    });

    test("a pushed insert does not swallow later changes", () async {
      final id = await addExpense(-1, DateTime(2026, 5, 5), 1);
      await markPushed();
      await helper.genericUpdate("expenses", {"id": id, "amount": 6.0});
      expect(await _log(), ["expenses $id insert", "expenses $id update"]);
      await helper.genericDelete("expenses", id);
      expect(await _log(), ["expenses $id insert", "expenses $id delete"]);
    });

    test("a row the remote never saw leaves no trace", () async {
      final id = await addExpense(-1, DateTime(2026, 5, 5), 1);
      await helper.genericDelete("expenses", id);
      expect(await _log(), isEmpty);
    });

    test("deleting an account logs one deletion and reassigns its rows", () async {
      final a = await addAccount();
      final state = await buildState();
      final expense = await addExpense(a, DateTime(2026, 5, 5), 1);
      await helper.insertRefill({"accountId": a, "creditAccountId": 9, "amount": 5.0, "categoryId": -1, "date": "2026-12-01 00:00:00"});
      final db = await helper.database;
      await db.delete("editLog");
      await state.updateOrDeleteBankAccount(accountRow(), a, true);
      final log = await _log();
      expect(log.where((e) => e == "bankaccounts $a delete"), hasLength(1));
      expect(log, contains("expenses $expense update"));
      expect(log.where((e) => "$e".startsWith("creditCardRefills")).single, endsWith("update"));
      expect(await query("SELECT accountId FROM creditCardRefills"), [{"accountId": -1}]);
    });
  });
}
