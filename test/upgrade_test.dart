// ignore_for_file: avoid_print
/// Upgrades copies of real databases: PB_OLD_DBS=a.db:b.db flutter test test/upgrade_test.dart
library;

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/services/background_jobs.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

void main() {
  for (final source in Platform.environment["PB_OLD_DBS"]?.split(":") ?? <String>[]) {
    test("upgrade of $source", () async {
      await setUpTestDatabase();
      await tearDownTestDatabase();
      final copy = "${Directory.systemTemp.createTempSync("pb").path}/x.db";
      File(source).copySync(copy);
      Future<Map<String, Object?>> totals(Database db) async => {
        for (final t in ["expenses", "categories", "autoexpenses", "bankaccounts", "categoryBudgets", "intervals", "realizedCategoryBudgets", "editLog"]) t: (await db.rawQuery("SELECT COUNT(*) c FROM $t")).first["c"],
        "sum": (await db.rawQuery("SELECT TOTAL(amount) s FROM expenses")).first["s"],
      };
      var db = await databaseFactoryFfi.openDatabase(copy);
      final before = await totals(db);
      await db.close();
      db = await databaseFactoryFfi.openDatabase(copy, options: OpenDatabaseOptions(version: DatabaseHelper.schemaVersion, onUpgrade: DatabaseHelper().upgradeSchema));
      expect(await totals(db), before);
      DatabaseHelper.overrideDatabaseForTesting(db);
      final watch = Stopwatch()..start();
      for (final now in [DateTime(2026, 12, 30, 9), DateTime(2026, 12, 31, 9), DateTime(2027, 1, 1, 9)]) {
        await backgroundJobs(now: now);
        final state = await buildState();
        final after = await totals(db);
        print("$now ${watch.elapsedMilliseconds} ms expenses=${after["expenses"]} intervals=${after["intervals"]} total=${state.totalBudget} spent=${state.categories.fold(0.0, (s, c) => s + c.spent).toStringAsFixed(2)}");
      }
      print(await db.rawQuery("SELECT date, description, amount FROM expenses WHERE auto = 1 ORDER BY id DESC LIMIT 12"));
      expect((await db.rawQuery("PRAGMA integrity_check")).first.values.first, "ok");
      await db.close();
      DatabaseHelper.resetForTesting();
    });
  }
}
