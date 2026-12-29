import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/test_database.dart';

/// The schema as version 43 created it. Frozen: never adapt it.
const _schema43 = [
  'CREATE TABLE expenses(id INTEGER PRIMARY KEY, date TEXT, amount REAL, accountId INTEGER DEFAULT -1, categoryId INTEGER, description TEXT, auto INTEGER DEFAULT 0, autoId INTEGER DEFAULT -1)',
  'CREATE TABLE categories(id INTEGER PRIMARY KEY, name TEXT, color TEXT, position INTEGER)',
  "CREATE TABLE settings (id INTEGER PRIMARY KEY, currency TEXT, language TEXT DEFAULT 'auto', includePlanned INTEGER DEFAULT 0, lastAutoExpenseRun TEXT DEFAULT 'none', showAvailableBudget INTEGER DEFAULT 0, isPro INTEGER DEFAULT 0, useBalance INTEGER DEFAULT 0, filterBudget TEXT DEFAULT '*', lastAdFail TEXT DEFAULT 'none', lastAdSuccess TEXT DEFAULT 'none', lastSavingRun TEXT DEFAULT 'none', lastProcessedBatchId INTEGER DEFAULT -1, sharedDbUrl TEXT DEFAULT 'none', syncMode TEXT DEFAULT 'instant', syncFrequency INTEGER DEFAULT 1, lastSync TEXT DEFAULT 'none', lockApp INTEGER DEFAULT 0, isDesktopPro INTEGER DEFAULT 0, selectedScanCategory INTEGER DEFAULT -1, reminder TEXT DEFAULT '{}', lastCreditCardRefillRun TEXT DEFAULT 'none', tourCompleted INTEGER DEFAULT 0)",
  "CREATE TABLE autoexpenses (id INTEGER PRIMARY KEY, amount REAL, accountId INTEGER DEFAULT -1, categoryId INTEGER, description TEXT, bookingPrinciple TEXT, bookingDay INTEGER, principleMode TEXT DEFAULT 'monthly', receiverAccountId DEFAULT -1, moneyFlow INTEGER DEFAULT 0, ratePayment INTEGER DEFAULT 0, rateCount INTEGER, firstRateAmount REAL, lastRateAmount REAL)",
  "CREATE TABLE bankaccounts (id INTEGER PRIMARY KEY, name TEXT, balance REAL, income REAL, description TEXT, budgetResetPrinciple TEXT, budgetResetDay INTEGER, lastSavingRun TEXT DEFAULT 'none', isCreditCard INTEGER DEFAULT 0, refillsFrom INTEGER DEFAULT -1, refillPrincipleMode TEXT DEFAULT 'monthly')",
  'CREATE TABLE categoryBudgets(id INTEGER PRIMARY KEY, categoryId INTEGER, accountId INTEGER, budget REAL, overrideBankAccount INTEGER DEFAULT null)',
  "CREATE TABLE editLog (id INTEGER PRIMARY KEY, affectedTable TEXT, affectedId INTEGER, type TEXT, sharedBatchId INTEGER DEFAULT -1)",
  "CREATE TABLE design (id INTEGER PRIMARY KEY, layoutMainVertical INTEGER DEFAULT 1, categoryMainStyle INTEGER DEFAULT 0, addExpenseStyle INTEGER DEFAULT 1, arcStyle INTEGER DEFAULT 0, arcPercent REAL DEFAULT 50.0, arcWidth REAL DEFAULT 0.8, arcSegmentsRounded INTEGER DEFAULT 1, dialogSolidBackground INTEGER DEFAULT 1, appBackgroundSolid INTEGER DEFAULT 1, appBackground INTEGER DEFAULT 0, customBackgroundBlur INTEGER DEFAULT 0, customBackgroundPath TEXT DEFAULT 'none', mainMenuStyle INTEGER DEFAULT 0, blurIntensity REAL DEFAULT 0.1, customGradient TEXT DEFAULT '{}', intervalStyle INTEGER DEFAULT 0, goMobileBannerDismissed INTEGER DEFAULT 0, liquidGlassMode INTEGER DEFAULT 0, navBarStyle INTEGER DEFAULT 0)",
  'CREATE TABLE creditCardRefills (id INTEGER PRIMARY KEY, accountId INTEGER, creditAccountId INTEGER, amount REAL, date TEXT, categoryId INTEGER)',
  'CREATE TABLE intervals (id INTEGER PRIMARY KEY, start TEXT, end TEXT, accountId INTEGER)',
  'CREATE TABLE realizedCategoryBudgets (id INTEGER PRIMARY KEY, intervalId INTEGER, accountId INTEGER, categoryId INTEGER, budget REAL, overrideBankAccount INTEGER DEFAULT null)',
  'CREATE TABLE realizedBankaccounts (id INTEGER PRIMARY KEY, intervalId INTEGER, accountId INTEGER, balance REAL, income REAL)',
  'CREATE TABLE realizedAutoexpenses (id INTEGER PRIMARY KEY, intervalId INTEGER, autoexpenseId INTEGER, expenseId INTEGER)',
];

Future<Map<String, Object>> _describe(Database db) async {
  final objects = await db.query("sqlite_master", where: "name NOT LIKE 'sqlite_%'", orderBy: "name");
  return {
    for (final o in objects)
      if (o["type"] == "table")
        "table ${o["name"]}": (await db.rawQuery("PRAGMA table_info(${o["name"]})"))
            .map((c) => "${c["name"]} ${c["type"]} ${c["pk"]} ${"${c["dflt_value"]}".replaceAll('"', "'")}")
            .toList()
      else
        "index ${o["name"]}": "${o["sql"]}",
  };
}

void main() {
  setUp(setUpTestDatabase);
  tearDown(tearDownTestDatabase);

  test("migrated version 43 equals a fresh installation and keeps its data", () async {
    final old = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath, options: OpenDatabaseOptions(singleInstance: false));
    for (final statement in _schema43) {
      await old.execute(statement);
    }
    await old.insert("expenses", {"date": "2026-01-01 00:00:00", "amount": 5.0, "categoryId": -1, "description": "x"});

    await DatabaseHelper().upgradeSchema(old, 43, DatabaseHelper.schemaVersion);

    expect(await _describe(old), await _describe(await DatabaseHelper().database));
    expect(await old.query("expenses"), hasLength(1));
    // running it again must not fail
    await DatabaseHelper().upgradeSchema(old, 43, DatabaseHelper.schemaVersion);
    await old.close();
  });

  test("a fresh database is complete and quotes the unassigned account safely", () async {
    final db = await DatabaseHelper().database;
    for (final table in ["settings", "design", "categories", "bankaccounts", "categoryBudgets", "intervals"]) {
      expect(await db.query(table), hasLength(1), reason: table);
    }
  });
}
