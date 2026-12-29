import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:jne_household_app/models/category_budget_plain.dart';
import 'package:jne_household_app/models/category_plain.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/models/realized_autoexpenses.dart';
import 'package:jne_household_app/models/realized_bankaccounts.dart';
import 'package:jne_household_app/models/realized_category_budgets.dart';
import 'package:jne_household_app/models/reminder_settings.dart';
import 'package:jne_household_app/models/reset_principles.dart';
import 'package:jne_household_app/models/settings.dart';
import 'package:jne_household_app/services/format_date.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:flutter/material.dart';
import 'package:jne_household_app/services/remote/auth.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:jne_household_app/models/category.dart';
import 'package:jne_household_app/services/transfers.dart';
// ignore: unnecessary_import
import 'package:sqflite/sqflite.dart';  // mobile specific
import 'package:sqflite_common_ffi/sqflite_ffi.dart'; // desktop specific

class DatabaseHelper {
  static final DatabaseHelper _instance = DatabaseHelper._internal();
  static Database? _database;
  static Future<Database>? _opening;

  /// Local schema version. Bump it together with a new block in [upgradeSchema].
  static const int schemaVersion = 45;

  final _logger = Logger();

  factory DatabaseHelper() => _instance;

  DatabaseHelper._internal();

  Future<Database> get database async {
    if (_database != null) return _database!;
    try {
      // parallel first callers must not open the file twice
      _database = await (_opening ??= _initDatabase());
    } finally {
      _opening = null;
    }
    return _database!;
  }

  /// Runs [action] in one transaction. Everything inside has to use the passed
  /// executor: a call that falls back to [database] waits forever.
  Future<T> transaction<T>(Future<T> Function(DatabaseExecutor txn) action, {DatabaseExecutor? dbObj}) async {
    if (dbObj is Transaction) return action(dbObj);
    return (await database).transaction((txn) => action(txn));
  }

  /// Injects a pre-opened database. Only for use in tests.
  @visibleForTesting
  static void overrideDatabaseForTesting(Database db) => _database = db;

  /// Resets the database singleton. Call in tearDown to ensure test isolation.
  @visibleForTesting
  static void resetForTesting() => _database = null;

  Future<Database> _initDatabase() async {
    String dbPath;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      if (!Platform.isMacOS) {
        // IMPORTANT:
        // Do NOT call sqfliteFfiInit() on macOS.
        // It forces sqlite3 FFI which bundles sqlite3arm64macos.framework
        // -> rejected by Mac App Store.
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
      }

      final dir = await getApplicationSupportDirectory();
      dbPath = dir.path;
      _logger.debug("DB path: $dbPath", tag: "db");
    } else {
      dbPath = await getDatabasesPath();
    }
    
    return openDatabase(
      join(dbPath, (kDebugMode) ? 'debug_budget.db' : 'budget.db'),
      version: schemaVersion,
      onCreate: createSchema,
      onUpgrade: upgradeSchema,
    );
  }

  @visibleForTesting
  Future<void> createSchema(Database db, int version) async {
    await db.execute('CREATE TABLE expenses(id INTEGER PRIMARY KEY, date TEXT, amount REAL, accountId INTEGER DEFAULT -1, categoryId INTEGER, description TEXT, auto INTEGER DEFAULT 0, autoId INTEGER DEFAULT -1)');
    await db.execute('CREATE TABLE categories(id INTEGER PRIMARY KEY, name TEXT, color TEXT, position INTEGER)');
    await db.execute('CREATE TABLE settings (id INTEGER PRIMARY KEY, currency TEXT, language TEXT DEFAULT "auto", includePlanned INTEGER DEFAULT 0, lastAutoExpenseRun TEXT DEFAULT "none", showAvailableBudget INTEGER DEFAULT 0, isPro INTEGER DEFAULT 0, useBalance INTEGER DEFAULT 0, filterBudget TEXT DEFAULT "*", lastAdFail TEXT DEFAULT "none", lastAdSuccess TEXT DEFAULT "none", lastSavingRun TEXT DEFAULT "none", lastProcessedBatchId INTEGER DEFAULT -1, sharedDbUrl TEXT DEFAULT "none", syncMode TEXT DEFAULT "instant", syncFrequency INTEGER DEFAULT 1, lastSync TEXT DEFAULT "none", lockApp INTEGER DEFAULT 0, isDesktopPro INTEGER DEFAULT 0, selectedScanCategory INTEGER DEFAULT -1, reminder TEXT DEFAULT "{}", lastCreditCardRefillRun TEXT DEFAULT "none", tourCompleted INTEGER DEFAULT 0)');
    await db.execute('CREATE TABLE autoexpenses (id INTEGER PRIMARY KEY, amount REAL, accountId INTEGER DEFAULT -1, categoryId INTEGER, description TEXT, bookingPrinciple TEXT, bookingDay INTEGER, principleMode TEXT DEFAULT "monthly", receiverAccountId DEFAULT -1, moneyFlow INTEGER DEFAULT 0, ratePayment INTEGER DEFAULT 0, rateCount INTEGER, firstRateAmount REAL, lastRateAmount REAL)');
    await db.execute('CREATE TABLE bankaccounts (id INTEGER PRIMARY KEY, name TEXT, balance REAL, income REAL, description TEXT, budgetResetPrinciple TEXT, budgetResetDay INTEGER, lastSavingRun TEXT DEFAULT "none", isCreditCard INTEGER DEFAULT 0, refillsFrom INTEGER DEFAULT -1, refillPrincipleMode TEXT DEFAULT "monthly")');
    await db.execute('CREATE TABLE categoryBudgets(id INTEGER PRIMARY KEY, categoryId INTEGER, accountId INTEGER, budget REAL, overrideBankAccount INTEGER DEFAULT null)');
    await db.execute('CREATE TABLE editLog (id INTEGER PRIMARY KEY, affectedTable TEXT, affectedId INTEGER, type TEXT, sharedBatchId INTEGER DEFAULT -1)');
    await db.execute('CREATE TABLE design (id INTEGER PRIMARY KEY, layoutMainVertical INTEGER DEFAULT 1, categoryMainStyle INTEGER DEFAULT 0, addExpenseStyle INTEGER DEFAULT 1, arcStyle INTEGER DEFAULT 0, arcPercent REAL DEFAULT 50.0, arcWidth REAL DEFAULT 0.8, arcSegmentsRounded INTEGER DEFAULT 1, dialogSolidBackground INTEGER DEFAULT 1, appBackgroundSolid INTEGER DEFAULT 1, appBackground INTEGER DEFAULT 0, customBackgroundBlur INTEGER DEFAULT 0, customBackgroundPath TEXT DEFAULT "none", mainMenuStyle INTEGER DEFAULT 0, blurIntensity REAL DEFAULT 0.1, customGradient TEXT DEFAULT "{}", intervalStyle INTEGER DEFAULT 0, goMobileBannerDismissed INTEGER DEFAULT 0, liquidGlassMode INTEGER DEFAULT 0, navBarStyle INTEGER DEFAULT 0, themeMode INTEGER DEFAULT 0)');
    await db.execute('CREATE TABLE creditCardRefills (id INTEGER PRIMARY KEY, accountId INTEGER, creditAccountId INTEGER, amount REAL, date TEXT, categoryId INTEGER)');
    await db.execute('CREATE TABLE intervals (id INTEGER PRIMARY KEY, start TEXT, end TEXT, accountId INTEGER)');
    await db.execute('CREATE TABLE realizedCategoryBudgets (id INTEGER PRIMARY KEY, intervalId INTEGER, accountId INTEGER, categoryId INTEGER, budget REAL, overrideBankAccount INTEGER DEFAULT null)');
    await db.execute('CREATE TABLE realizedBankaccounts (id INTEGER PRIMARY KEY, intervalId INTEGER, accountId INTEGER, balance REAL, income REAL)');
    await db.execute('CREATE TABLE realizedAutoexpenses (id INTEGER PRIMARY KEY, intervalId INTEGER, autoexpenseId INTEGER, expenseId INTEGER)');

    int arcStyle = (Platform.isWindows || Platform.isMacOS || Platform.isLinux) ? 1 : 0;
    DateTime tdy = DateTime.now();
    String start = formatForSqlite(DateTime(tdy.year, tdy.month));
    String end = formatForSqlite(DateTime(tdy.year, tdy.month + 1));

    final defaultColor = colorToHex(Colors.grey[700]!);
    final unassignedName = I18n.translate("unassignedAccount");
    await db.insert("design", {"id": 1, "arcStyle": arcStyle});
    await db.insert("settings", {"currency": "€", "showAvailableBudget": 1});
    await db.insert("categories", {"id": -1, "name": "__undefined_category_name__", "color": defaultColor, "position": 0});
    await db.insert("bankaccounts", {"id": -1, "name": unassignedName, "balance": 0, "income": 0, "budgetResetPrinciple": "monthStart", "budgetResetDay": 1});
    await db.insert("categoryBudgets", {"categoryId": -1, "accountId": -1, "budget": 0});
    await db.insert("intervals", {"start": start, "end": end, "accountId": -1});
    await _createIndexes(db);
    await _createTables45(db);
  }

  @visibleForTesting
  Future<void> upgradeSchema(Database db, int oldVersion, int newVersion) async {
    _logger.debug("Upgrading database from version $oldVersion to $newVersion", tag: "database");
    if (oldVersion < 30) {
      await db.execute("ALTER TABLE design ADD COLUMN blurIntensity REAL DEFAULT 0.1");
    }

    if (oldVersion < 31) {
      await db.execute('ALTER TABLE design ADD COLUMN customGradient TEXT DEFAULT "{}"');
    }

    if (oldVersion < 32) {
      await db.execute('ALTER TABLE settings ADD COLUMN reminder TEXT DEFAULT "{}"');
    }

    if (oldVersion < 33) {
      await db.execute('ALTER TABLE bankaccounts ADD COLUMN isCreditCard INTEGER DEFAULT 0');
      await db.execute('ALTER TABLE bankaccounts ADD COLUMN refillsFrom INTEGER DEFAULT -1');
      await db.execute('ALTER TABLE bankaccounts ADD COLUMN refillPrincipleMode TEXT DEFAULT "monthly"');
    }

    if (oldVersion < 34) {
      await db.execute('ALTER TABLE settings ADD COLUMN lastCreditCardRefillRun TEXT DEFAULT "none"');
      await db.execute('CREATE TABLE creditCardRefills (id INTEGER PRIMARY KEY, accountId INTEGER, creditAccountId INTEGER, amount REAL, date TEXT)');
    }

    if (oldVersion < 35) {
      await db.execute('ALTER TABLE creditCardRefills ADD COLUMN categoryId INTEGER');
    }

    if (oldVersion < 36) {
      await db.execute('ALTER TABLE categoryBudgets ADD COLUMN overrideBankAccount INTEGER DEFAULT null');
    }

    if (oldVersion < 37) {
      await db.execute('CREATE TABLE intervals (id INTEGER PRIMARY KEY, start TEXT, end TEXT, accountId INTEGER)');
      await db.execute('CREATE TABLE realizedCategoryBudgets (id INTEGER PRIMARY KEY, intervalId INTEGER, accountId INTEGER, categoryId INTEGER, budget REAL, overrideBankAccount INTEGER DEFAULT null)');
      await db.execute('CREATE TABLE realizedBankaccounts (id INTEGER PRIMARY KEY, intervalId INTEGER, accountId INTEGER, balance REAL, income REAL)');
      await db.execute('CREATE TABLE realizedAutoexpenses (id INTEGER PRIMARY KEY, intervalId INTEGER, autoexpenseId INTEGER, expenseId INTEGER)');
      await migrateTo37(db);
    }

    if (oldVersion < 38) {
      await db.execute('ALTER TABLE design ADD COLUMN intervalStyle INTEGER DEFAULT 0');
    }

    if (oldVersion < 39) {
      await cleanupData(db);
    }

    if (oldVersion < 40) {
      await db.execute('ALTER TABLE settings ADD COLUMN tourCompleted INTEGER DEFAULT 0');
    }

    if (oldVersion < 41) {
      await db.execute('ALTER TABLE design ADD COLUMN goMobileBannerDismissed INTEGER DEFAULT 0');
    }

    if (oldVersion < 42) {
      await db.execute('ALTER TABLE design ADD COLUMN liquidGlassMode INTEGER DEFAULT 0');
    }

    if (oldVersion < 43) {
      await db.execute('ALTER TABLE design ADD COLUMN navBarStyle INTEGER DEFAULT 0');
    }

    if (oldVersion < 44) {
      await _createIndexes(db);
    }

    if (oldVersion < 45) {
      await _createTables45(db);
      if (!await _hasColumn(db, 'design', 'themeMode')) {
        await db.execute('ALTER TABLE design ADD COLUMN themeMode INTEGER DEFAULT 0');
      }
    }

    if (oldVersion < newVersion) {
      _logger.debug("Database upgraded to version $newVersion", tag: "database");
    }
  }

  static Future<bool> _hasColumn(DatabaseExecutor db, String table, String column) async =>
    (await db.rawQuery("PRAGMA table_info($table)")).any((c) => c["name"] == column);

  /// Tables of version 5.0. `categoryOptions` and `categoryRules` are synced,
  /// the import tables stay on the device.
  static Future<void> _createTables45(DatabaseExecutor db) async {
    await db.execute("CREATE TABLE IF NOT EXISTS categoryOptions (id INTEGER PRIMARY KEY, categoryId INTEGER, icon TEXT, fixedOnly INTEGER DEFAULT 0, rolloverSince TEXT)");
    await db.execute("CREATE TABLE IF NOT EXISTS categoryRules (id INTEGER PRIMARY KEY, pattern TEXT, categoryId INTEGER, position INTEGER DEFAULT 0)");
    await db.execute("CREATE TABLE IF NOT EXISTS importBatches (id INTEGER PRIMARY KEY, date TEXT, name TEXT, accountId INTEGER)");
    await db.execute("CREATE TABLE IF NOT EXISTS importedExpenses (id INTEGER PRIMARY KEY, batchId INTEGER, expenseId INTEGER, hash TEXT)");
    await db.execute("CREATE INDEX IF NOT EXISTS idx_categoryOptions ON categoryOptions(categoryId)");
    await db.execute("CREATE INDEX IF NOT EXISTS idx_importedExpenses_hash ON importedExpenses(hash)");
  }

  static Future<void> _createIndexes(DatabaseExecutor db) async {
    const indexes = {
      "idx_expenses_date": "expenses(date)",
      "idx_expenses_account_date": "expenses(accountId, date)",
      "idx_expenses_category_date": "expenses(categoryId, date)",
      "idx_expenses_autoId": "expenses(autoId)",
      "idx_editLog_affected": "editLog(affectedId, affectedTable)",
      "idx_intervals_accountId": "intervals(accountId)",
      "idx_realizedCategoryBudgets": "realizedCategoryBudgets(intervalId, accountId, categoryId)",
      "idx_realizedBankaccounts": "realizedBankaccounts(intervalId, accountId)",
      "idx_realizedAutoexpenses": "realizedAutoexpenses(autoexpenseId, intervalId)",
    };
    for (final index in indexes.entries) {
      await db.execute("CREATE INDEX IF NOT EXISTS ${index.key} ON ${index.value}");
    }
  }

  /// The next free id for [table] that no row in [references] (table -> column)
  /// uses. SQLite hands out the id of a deleted last row again, which would tie
  /// a new row to the history of the deleted one.
  Future<int> nextFreeId(String table, Map<String, String> references, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    int highest = -1;
    for (final source in {table: "id", ...references}.entries) {
      final max = (await db.rawQuery("SELECT MAX(${source.value}) AS maxId FROM ${source.key}")).first["maxId"] as int?;
      if (max != null && max > highest) highest = max;
      // SQLite starts an empty table at 1
      if (max == null && source.value == "id") highest = 0;
    }
    return highest + 1;
  }

  Future<void> cleanupData(DatabaseExecutor db) async {
    List<Expense> expenses = (await db.query("expenses")).map((e) => Expense(e)).toList();
    final Map<String, List<Expense>> groups = {};

    for (final exp in expenses) {
      final key = [
        exp.date,
        exp.amount,
        exp.accountId,
        exp.categoryId,
        exp.description,
        exp.auto,
        exp.autoId
      ].join("|");

      groups.putIfAbsent(key, () => []).add(exp);
    }

    for (final group in groups.values) {
      if (group.length <= 1) continue;
      group.sort((a, b) => a.id!.compareTo(b.id!));
      for (int i = 1; i < group.length; i++) {
        await group[i].delete(dbObj: db);
      }
    }
  }

  Future<void> migrateTo37(DatabaseExecutor db) async {
    _logger.debug("Starting database migration", tag: "dbMigration");
    // read all necessary data
    final List<BankAccount> bankAccounts = await getBankAccounts(null, dbObj: db);
    final List<CategoryBudgetPlain> catgoryBudgets = await getCategoryBudgets(dbObj: db);
    final List<dynamic> allBookedAutoExepenses = (await genericSelect("expenses", filter: "autoId != ?", filterArgs: [-1], dbObj: db)).map((exp) => Expense(exp)).toList();
    final List<AutoExpense> autoExpenses = await getAutoExpenses(dbObj: db);
    _logger.debug("Fetched data ${bankAccounts.length} bankAccounts, ${catgoryBudgets.length} catgoryBudgets, ${autoExpenses.length} autoExpenses, ${allBookedAutoExepenses.length} boooked autoExpenses", tag: "dbMigration");

    List<PBInterval> intervals = [];
    // create all intervals
    _logger.debug("Starting interval migration", tag: "dbMigration");
    for (BankAccount ba in bankAccounts) {
      // read first expense
      final firstExpense = await genericSelect("expenses", onlyFirst: true, dbObj: db);
      DateTime firstDate;
      if (firstExpense != null) {
        firstDate = DateTime.parse(firstExpense['date']);
      } else {
        firstDate = DateTime.now();
      }
      
      final resetInfo = {
        "principle": ba.budgetResetPrinciple,
        "day": ba.budgetResetDay
      };
      List<PBInterval> rawIntervals = getMultipleRanges(resetInfo, 1000, firstDate, ba.id!).reversed.map((i) => PBInterval({'accountId': ba.id, 'start': i.start, 'end': i.end})).toList();
      for (PBInterval r in rawIntervals) {
        await r.save(dbObj: db);
      }
      intervals.addAll(rawIntervals);
    }
    _logger.debug("Finished interval migration", tag: "dbMigration");

    _logger.debug("Starting bankaccount migration", tag: "dbMigration");
    // create all realizedBankaccounts
    for (PBInterval i in intervals) {
      for (BankAccount ba in bankAccounts) {
        if (i.accountId != ba.id) {
          continue;
        }
        final n = RealizedBankaccounts({
          "intervalId": i.id,
          "accountId": ba.id,
          "balance": ba.balance,
          "income": ba.income
        });
        await n.save(dbObj: db);
      }
    }
    _logger.debug("Finished bankaccount migration", tag: "dbMigration");

    _logger.debug("Starting categoryBudget migration", tag: "dbMigration");
    // create all realizedCategoryBudgets
    for (PBInterval i in intervals) {
      for (CategoryBudgetPlain cb in catgoryBudgets) {
        if (i.accountId != cb.accountId) {
          continue;
        }
        final n = RealizedCategoryBudgets({
          "intervalId": i.id,
          "accountId": cb.accountId,
          "categoryId": cb.categoryId,
          "budget": cb.budget,
          "overrideBankAccount": cb.overrideBankAccount
        });
        await n.save(dbObj: db);
      }
    }
    _logger.debug("Finished categoryBudget migration", tag: "dbMigration");
    _logger.debug("Starting autoexpense migration", tag: "dbMigration");
    // create all realizedAutoexpenses
    for (Expense exp in allBookedAutoExepenses) {
      final intervalID = intervals.firstWhere((i) => (i.accountId == exp.accountId && exp.date.isAfter(i.start) && exp.date.isBefore(i.end)), orElse: () => PBInterval({"id": -1, "start": DateTime.now(), "end": DateTime.now(), "accountId": -1}),).id;
      if (intervalID == -1) {
        logger.debug("Deleting expense with id ${exp.id}");
        await exp.delete(dbObj: db);
      } else {
        final ae = autoExpenses.where((ae) => ae.id == exp.autoId).toList();
        final RealizedAutoexpenses e = RealizedAutoexpenses({
          'intervalId': intervalID,
          'autoexpenseId': ae.isEmpty ? -1 : ae.first.id,
          'expenseId': exp.id
        });
        await e.save(dbObj: db);
      }
    }

    _logger.debug("Finished autoexpense migration", tag: "dbMigration");
  }

  Map<String, dynamic> cleanupMap(Map<String, dynamic> values) {
    for (final key in values.keys) {
      if (values[key] == true) {
        values[key] = 1;
      } else if (values[key] == false) {
        values[key] = 0;
      }
    }
    return values;
  }

  Future<int> genericInsert(String table, Map<String, dynamic> values, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    values = cleanupMap(values);
    int id = (await db.insert(table, values));
    await genericInsertLog(table, id, "insert", dbObj: db);
    return id;
  }

  Future<void> genericUpdate(String table, Map<String, dynamic> values, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    values = cleanupMap(values);
    await db.update(table, values, where: "id = ?", whereArgs: [values['id']]);
    await genericInsertLog(table, values['id'],"update", dbObj: db);
  }

  Future<void> genericDelete(String table, int id, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    await db.delete(table, where: "id = ?", whereArgs: [id]);
    await genericInsertLog(table, id, "delete", dbObj: db);
  }

  Future<dynamic> genericSelect(String table, {bool onlyFirst = false, String? filter, List? filterArgs, String? order, DatabaseExecutor? dbObj, int? limit}) async {
    final db = dbObj ?? await database;
    List res = await db.query(table, where: filter, whereArgs: filterArgs, orderBy: order, limit: onlyFirst ? 1 : limit);
    if (onlyFirst) {
      try {
        return res.first;
      } catch (e) {
        return null;
      }
    } else {
      return res;
    }
  }

  Future<void> genericInsertLog(table, id, method, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    if (["settings", "design", "editLog", "importBatches", "importedExpenses"].contains(table)) {
      return;
    }
    await insertEditLog(table, id, method, dbObj: db);
  }

  Future<void> insertEditLog(String table, int affectedId, String type, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    Map<String, dynamic> change = {
      "affectedTable": table,
      "affectedId": affectedId,
      "type": type
    };

    if (type == "insert") {
      await db.insert("editLog", change);
      return;
    }

    // Only entries that were not pushed yet can be merged with this change
    final pending = await db.query(
      "editLog",
      where: "affectedId = ? AND affectedTable = ? AND sharedBatchId = -1",
      whereArgs: [affectedId, table],
      orderBy: "id",
    );
    final types = pending.map((entry) => entry["type"]);

    if (type == "update") {
      if (types.contains("insert") || types.contains("update")) return;
      await db.insert("editLog", change);
    } else if (type == "delete") {
      for (final entry in pending.where((entry) => entry["type"] != "delete")) {
        await db.delete("editLog", where: "id = ?", whereArgs: [entry["id"]]);
      }
      // a row the remote has never seen needs no deletion there
      if (types.contains("insert") || types.contains("delete")) return;
      await db.insert("editLog", change);
    }
  }

  Future<void> updateDesign(String key, dynamic value) async {
    final db = await database;
    Map<String, dynamic> values = {
      "id": 1,
      key: value
    };
    await genericUpdate("design", values, dbObj: db);
  }

  Future<void> processSavings(int accountId, Map<String, DateTime> range, logger) async {
    final db = await database;
    double income = (await getTotalBudget(accountId.toString()))['totalIncome'];
    String query  = '''SELECT SUM(amount) as totalSpent
      FROM expenses
      WHERE accountID = ?
        AND date >= ?
        AND date < ?''';
    List params = [accountId, formatForSqlite(range['start']!), formatForSqlite(range['end']!)];

    dynamic spent = (await db.rawQuery(query, params))[0]['totalSpent'];
    spent ??= 0.0;

    logger.debug("Spent $spent", tag: "balance clac");

    dynamic balance = (await db.query("bankaccounts", columns: ['balance'], where: 'id = ?', whereArgs: [accountId]))[0]['balance'] as double;
    balance ??= 0.0;

    double newBalance = double.parse((balance + (income - spent)).toStringAsFixed(2));

    await db.update("bankaccounts", {"balance": newBalance}, where: 'id = ?', whereArgs: [accountId]);
    await insertEditLog("bankaccounts", accountId, "update", dbObj: db);
  }

  Future<Settings> getSettings() async {
    final db = await database;
    return Settings((await db.query('settings'))[0]);
  }

  Future<Map<String, dynamic>> getTotalBudget(dynamic filterBudget) async {
    final db = await database;
    String query;
    List<dynamic> params = [];

    if (filterBudget == "*") {
      query = "SELECT SUM(income) AS totalIncome, SUM(balance) AS totalBalance FROM bankaccounts";
      return (await db.rawQuery(query, params))[0];
    } else {
      query = "SELECT SUM(income) AS totalIncome, SUM(balance) AS totalBalance FROM bankaccounts WHERE id = ?";
      filterBudget = int.parse(filterBudget);
      params = [filterBudget];
      Map<String, dynamic> result = (await db.rawQuery(query, params))[0];

      dynamic extra = (await db.rawQuery("SELECT SUM(amount) AS addition FROM autoexpenses WHERE moneyFlow = ? AND receiverAccountId = ?", [1, filterBudget]))[0]["addition"];
      extra ??= 0.0;
      return {"totalIncome": (result['totalIncome'] ?? 0.0) + extra, "totalBalance": result['totalBalance']};
    }
  }

  Future<ReminderSettings> loadReminder() async {
    Map<String, dynamic> res = json.decode((await getSettings()).reminder);
    return ReminderSettings.fromJson(res);
  }

  Future<void> saveReminder(ReminderSettings reminder) async {
    final db = await database;
    await db.update("settings", {"reminder": reminder.toString()});
  }

  Future<void> updatePositions(List<Map<String, int>> positions) async {
    await transaction((db) async {
      for (Map<String, int> pos in positions) {
        await db.update('categories', {"position": pos['pos']}, where: 'id = ?', whereArgs: [pos['id']]);
        await insertEditLog("categories", pos['id']!, "update", dbObj: db);
      }
    });
  }

  /// The accounts that count for the filter [accountId], each with the interval
  /// that belongs to [range]. A credit card counts with its running interval,
  /// everything before is part of its settlement.
  Future<List<({BankAccount account, PBInterval interval})>> _countedAccounts(String accountId, PBInterval range, List<BankAccount> bankAccounts) async {
    final result = <({BankAccount account, PBInterval interval})>[];
    for (final account in bankAccounts.where((acc) => accountId == "*" || (acc.isCreditCard ? acc.refillsFrom : acc.id).toString() == accountId)) {
      if (!account.isCreditCard) {
        result.add((account: account, interval: range));
        continue;
      }
      final List<PBInterval> latest = await getIntervals(limit: 1, filter: "accountId = ?", filterArgs: [account.id], order: "id DESC");
      if (latest.isEmpty || dateAfterRange(range, latest.first.end)) continue;
      result.add((account: account, interval: latest.first));
    }
    return result;
  }

  /// Money spent per category id in [range] for all accounts that belong to
  /// the filter [accountId].
  Future<Map<int, double>> getSpentByCategory(String accountId, PBInterval range, bool includePlanned, List<BankAccount> bankAccounts, {bool autoOnly = false}) async {
    final db = await database;
    final now = DateTime.now();
    final wholeRange = includePlanned || range.end.isBefore(now);
    final Map<int, double> result = {};
    void add(int categoryId, double amount) => result[categoryId] = (result[categoryId] ?? 0.0) + amount;

    for (final (:account, :interval) in await _countedAccounts(accountId, range, bankAccounts)) {
      // Dates are stored in whole seconds. What was booked in this one counts too,
      // otherwise an expense would be missing right after it was saved.
      final until = wholeRange ? interval.end : now.add(const Duration(seconds: 1));
      final rows = await db.rawQuery(
        "SELECT categoryId, SUM(amount) AS totalSpent FROM expenses WHERE accountId = ? AND date >= ? AND date < ? AND categoryId IS NOT NULL"
        "${accountId == "*" ? " AND NOT ${isInternal("expenses")}" : ""}${autoOnly ? " AND (auto = 1 OR autoId = $settlementId)" : ""} GROUP BY categoryId",
        [account.id, formatForSqlite(interval.start), formatForSqlite(until)],
      );
      for (final row in rows) {
        add(row["categoryId"] as int, (row["totalSpent"] as num?)?.toDouble() ?? 0.0);
      }
      if (!account.isCreditCard || autoOnly) continue;
      for (final flow in await receivedFlows(db, account.id!, interval.start, until)) {
        add(flow["categoryId"] as int? ?? -1, -(flow["amount"] as num).toDouble());
      }
    }
    return result;
  }

  /// Budget per category id for one interval. "*" uses the default account.
  Future<Map<int, double>> getBudgetsForInterval(int intervalId, String accountId) async {
    final List rows = await genericSelect(
      "realizedCategoryBudgets",
      filter: "intervalId = ? AND accountId = ?",
      filterArgs: [intervalId, accountId == "*" ? -1 : accountId],
      order: "id",
    );
    final Map<int, double> result = {};
    for (final row in rows) {
      result.putIfAbsent(row["categoryId"] as int, () => (row["budget"] as num?)?.toDouble() ?? 0.0);
    }
    return result;
  }

  /// Total income of all existing accounts in each of [ranges].
  ///
  /// Every account has its own intervals and reset day, so for each account the
  /// interval that shares the most time with the range counts.
  Future<List<double>> getTotalIncomes(List<PBInterval> ranges) async {
    final db = await database;
    final rows = await db.rawQuery("""
      SELECT i.accountId, i.start, i.end, COALESCE(r.income, b.income) AS income
      FROM intervals i
      JOIN bankaccounts b ON b.id = i.accountId
      LEFT JOIN realizedBankaccounts r ON r.intervalId = i.id AND r.accountId = i.accountId
    """);
    final snapshots = rows.map((row) => (interval: PBInterval(row), income: (row["income"] as num?)?.toDouble() ?? 0.0)).toList();

    return ranges.map((range) {
      final Map<int, (Duration, double)> best = {};
      for (final snapshot in snapshots) {
        final i = snapshot.interval;
        final start = i.start.isAfter(range.start) ? i.start : range.start;
        final end = i.end.isBefore(range.end) ? i.end : range.end;
        final overlap = end.difference(start);
        if (overlap <= Duration.zero || overlap <= (best[i.accountId]?.$1 ?? Duration.zero)) continue;
        best[i.accountId] = (overlap, snapshot.income);
      }
      return best.values.fold(0.0, (sum, entry) => sum + entry.$2);
    }).toList();
  }

  Future<void> insertCategoryBudget(Map<String, dynamic> catBudget, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    int id = await db.insert('categoryBudgets', catBudget);
    await insertEditLog("categoryBudgets", id, "insert", dbObj: db);
  }

  Future<int> insertCategory(Map<String, dynamic> category, String filter, int newPos) async {
    final db = await database;

    final cat = {
      "name": category['name'],
      "color": category['color'],
      "position": newPos
    };

    int id = await db.insert('categories', cat);
    await insertEditLog("categories", id, "insert", dbObj: db);
    List<BankAccount> bankAccounts = await getBankAccounts(await getMoneyFlows());
    if (filter == "*") {
      filter = "-1";
    }

    for (BankAccount acc in bankAccounts) {
      int budId = await db.insert("categoryBudgets", {"categoryId": id, "accountId": acc.id, "budget": (filter == acc.id.toString()) ? category['budget'] : 0, "overrideBankAccount": category["overrideBankAccount"]});
      await insertEditLog("categoryBudgets", budId, "insert", dbObj: db);
    }

    return id;
  }

  Future<void> insertSettings(Map<String, dynamic> settings, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    await db.insert('settings', settings);
  }

  Future<void> insertCategoryFlat(Map<String, dynamic> category, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    int id = await db.insert('categories', category);
    await insertEditLog("categories", id, "insert", dbObj: db);
  }

  Future<void> insertEditLogFlat(Map<String, dynamic> category, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    await db.insert('editLog', category);
  }

  Future<int> insertAutoExpense(Map<String, dynamic> autoExpense, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    int id = await db.insert('autoexpenses', autoExpense);
    await insertEditLog("autoexpenses", id, "insert", dbObj: db);
    return id;
  }

  Future<void> deleteAutoExpense(int id) async {
    final db = await database;

    await db.delete('autoexpenses', where: "id = ?", whereArgs: [id]);
    await insertEditLog("autoexpenses", id, "delete", dbObj: db);
  }

  Future<int> insertBankAccount(Map<String, dynamic> bankAccount, {DatabaseExecutor? dbObj}) {
    // isCreditCard may arrive as int (0/1) from a backup file — convert safely
    bankAccount['isCreditCard'] = dbBool(bankAccount['isCreditCard']) ? 1 : 0;

    return transaction((db) async {
      final values = {
        ...bankAccount,
        "id": bankAccount["id"] ?? await nextFreeId("bankaccounts", {"intervals": "accountId", "realizedBankaccounts": "accountId"}, dbObj: db),
      };
      int id = await db.insert('bankaccounts', values);
      await insertEditLog("bankaccounts", id, "insert", dbObj: db);
      // every category gets a row, also those without a budget
      for (final cat in await db.query("categories", columns: ["id"])) {
        int cbId = await db.insert("categoryBudgets", {"accountId": id, "categoryId": cat["id"], "budget": 0});
        await insertEditLog("categoryBudgets", cbId, "insert", dbObj: db);
      }

      return id;
    }, dbObj: dbObj);
  }

  Future<void> deleteBankAccount(int id) => transaction((db) async {
    // Runs [change] on all matching rows and logs each of them
    Future<void> forRows(String table, String where, List args, String logType, Future<void> Function() change) async {
      final affected = await db.query(table, columns: ["id"], where: where, whereArgs: args);
      if (affected.isEmpty) return;
      await change();
      for (final entry in affected) {
        await insertEditLog(table, entry["id"] as int, logType, dbObj: db);
      }
    }
    Future<void> reassign(String table, String column, {String extra = "", List extraArgs = const []}) {
      final where = "$column = ?$extra";
      final args = [id, ...extraArgs];
      return forRows(table, where, args, "update", () => db.update(table, {column: -1}, where: where, whereArgs: args));
    }
    Future<void> remove(String table, String where, List args) =>
      forRows(table, where, args, "delete", () => db.delete(table, where: where, whereArgs: args));

    // what money flows of this account have moved stays moved
    final flows = await db.query("autoexpenses", columns: ["id", "receiverAccountId"], where: "moneyFlow = 1 AND (receiverAccountId = ? OR accountId = ?)", whereArgs: [id, id]);
    for (final flow in flows) {
      await releaseFlowBookings(db, flow["id"] as int, flow["receiverAccountId"] as int, upcoming: DateTime.now());
    }
    // Purchases of a credit card that were settled count through the settlement.
    // They keep their account, with another one they would count again.
    final card = (await db.query("bankaccounts", where: "id = ? AND isCreditCard = 1", whereArgs: [id])).isNotEmpty;
    final running = !card ? const [] : await db.query("intervals", columns: ["start"], where: "accountId = ?", whereArgs: [id], orderBy: "id DESC", limit: 1);

    await remove("bankaccounts", "id = ?", [id]);
    await reassign("bankaccounts", "refillsFrom");
    await reassign("creditCardRefills", "accountId");
    await remove("categoryBudgets", "accountId = ?", [id]);
    await reassign("expenses", "accountId", extra: running.isEmpty ? "" : " AND date >= ?", extraArgs: [for (final interval in running) interval["start"]]);
    await reassign("autoexpenses", "accountId", extra: " AND moneyFlow = ?", extraArgs: [0]);
    await remove("autoexpenses", "(receiverAccountId = ? OR accountId = ?) AND moneyFlow = ?", [id, id, 1]);
  });

  Future<List<CategoryPlain>> getCategoriesPlain({DatabaseExecutor? dbObj}) async {
    final List<Map<String, dynamic>> result = await genericSelect("categories", order: 'position DESC', dbObj: dbObj);
    return result.map((exp) => CategoryPlain(exp)).toList();
  }

  Future<List<CategoryBudgetPlain>> getCategoryBudgets({DatabaseExecutor? dbObj}) async {
    final List<Map<String, dynamic>> result = await genericSelect("categoryBudgets", dbObj: dbObj);
    return result.map((exp) => CategoryBudgetPlain(exp)).toList();
  }

  Future<List<Category>> getCategories(String filter) async {
    final categoriesPlain = await getCategoriesPlain();
    final categoryBudgets = await getCategoryBudgets();
    // a dynamic pot exists even while it has no fixed costs
    final List pots = await genericSelect("categoryOptions", filter: "fixedOnly = 1");
    final potIds = pots.map((pot) => pot["categoryId"]).toSet();

    return categoriesPlain.map((data) {
      double budget;
      List<CategoryBudgetPlain> selectedCategoryBudgets;
      if (filter == "*") {
        budget = categoryBudgets
          .where((cb) => cb.categoryId == data.id)
          .fold(0.0, (sum, cb) => sum + (cb.budget));
        selectedCategoryBudgets = categoryBudgets.where((cb) => cb.categoryId == data.id).toList();
      } else {
        selectedCategoryBudgets = [categoryBudgets.firstWhere(
          (cb) => cb.categoryId == data.id && cb.accountId.toString() == filter,
          // accounts created while the category had no budget have no row for it
          orElse: () => CategoryBudgetPlain({"categoryId": data.id, "accountId": filter, "budget": 0.0}),
        )];
        budget = selectedCategoryBudgets.first.budget;
      }
      return Category(
        budget: budget,
        categoryBudgetsPlain: selectedCategoryBudgets,
        category: data
      );
    }).where((c) => (c.budget != 0.0 || c.category.id == -1 || potIds.contains(c.category.id))).toList();
  }

  Future<List<BankAccount>> getBankAccounts(List<AutoExpense>? moneyFlows, {DatabaseExecutor? dbObj, int? intervalId}) async {
    final db = dbObj ?? await database;
    final List<Map<String, dynamic>> bankaccountdata = List.from(await db.query('bankaccounts'));
    List<BankAccount> result = [];

    for (Map<String, dynamic> data in bankaccountdata) {
      double income = data['income'] as double;
      double balance = data['balance'] as double;
      if (intervalId != null) {
        final result = (await genericSelect(
          "realizedBankaccounts",
          filter: "intervalId = ? AND accountId = ?",
          filterArgs: [intervalId, data['id']],
          dbObj: db
        ));
        if (result.isNotEmpty) {
          income = result.first['income'] as double;
          balance = result.first['balance'] as double;
        }
      }
      result.add(BankAccount(
        id: data['id'] as int,
        name: data['name'] as String,
        income: income,
        balance: balance,
        description: data['description'] != null ? data['description'] as String : "",
        budgetResetPrinciple: data['budgetResetPrinciple'] as String,
        budgetResetDay: data['budgetResetDay'] as int,
        lastSavingRun: data['lastSavingRun'] as String,
        transfers: moneyFlows != null ? moneyFlows.where((mf) => mf.receiverAccountId == data['id']).fold(0, (sum, mf) => sum + mf.amount) : 0.0,
        isCreditCard: data['isCreditCard'] == 1,
        refillsFrom: data['refillsFrom'] as int,
        refillPrincipleMode: data['refillPrincipleMode'] as String
      ));
    }
    return result;
  }

  Future<List<AutoExpense>> getAutoExpenses({bool noMoneyFlow = true, DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    final List<Map<String, dynamic>> autoExpenseList = (noMoneyFlow) ?
      List.from(await db.query('autoexpenses', where: 'moneyFlow = ?', whereArgs: [0]))
      :
      List.from(await db.query('autoexpenses'));
    return autoExpenseList.map((data) {
      return AutoExpense(
        id: data['id'] as int,
        amount: data['amount'] as double,
        categoryId: data['categoryId'] as int,
        description:  data['description'] as String,
        bookingPrinciple: data['bookingPrinciple'] as String,
        bookingDay: data['bookingDay'] as int,
        principleMode: data['principleMode'] as String,
        accountId: data['accountId'] as int,
        receiverAccountId: data['receiverAccountId'] as int,
        moneyFlow: data['moneyFlow'] == 1,
        ratePayment: data['ratePayment'] == 1,
        rateCount: data['rateCount'] is num ? (data['rateCount'] as num).toInt() : null,
        firstRateAmount: data['firstRateAmount'] is num ? (data['firstRateAmount'] as num).toDouble() : null,
        lastRateAmount: data['lastRateAmount'] is num ? (data['lastRateAmount'] as num).toDouble() : null,
      );
    }).toList();
  }

  Future<List<AutoExpense>> getMoneyFlows() async {
    final db = await database;
    final List<Map<String, dynamic>> autoExpenseList = List.from(await db.query('autoexpenses', where: 'moneyFlow = ?', whereArgs: [1]));

    return autoExpenseList.map((data) {
      return AutoExpense(
        id: data['id'] as int,
        amount: data['amount'] as double,
        categoryId: data['categoryId'] as int,
        description:  data['description'] as String,
        bookingPrinciple: data['bookingPrinciple'] as String,
        bookingDay: data['bookingDay'] as int,
        principleMode: data['principleMode'] as String,
        accountId: data['accountId'] as int,
        receiverAccountId: data['receiverAccountId'] as int,
        moneyFlow: data['moneyFlow'] == 1,
        ratePayment: data['ratePayment'] == 1
      );
    }).toList();
  }

  Future<Map<String, dynamic>> getFirstExpense() async {
    final db = await database;
    return (await db.query('expenses', limit: 1, orderBy: "date ASC"))[0];
  }

  Future<dynamic> getIntervals({DatabaseExecutor? dbObj, int? limit, String? filter, List<dynamic>? filterArgs, String? order, bool onlyFirst = false}) async {
    final db = dbObj ?? await database;
    final List<Map<String, dynamic>> result = await genericSelect("intervals", limit: limit, filter: filter, filterArgs: filterArgs, order: order, dbObj: db);
    if (onlyFirst){
      return PBInterval(result.first);
    } else {
      return result.map((res) => PBInterval(res)).toList();
    }
  }

  Future<dynamic> getRealizedBankAccounts({DatabaseExecutor? dbObj, int? limit, String? filter, List<dynamic>? filterArgs, String? order, bool onlyFirst = false}) async {
    final db = dbObj ?? await database;
    final dynamic result = await genericSelect("realizedBankaccounts", limit: limit, filter: filter, filterArgs: filterArgs, order: order, onlyFirst: onlyFirst, dbObj: db);
    if (onlyFirst){
      return RealizedBankaccounts(result);
    } else {
      return result.map((res) => RealizedBankaccounts(res)).toList();
    }
  }

  /// The bookings that make up the spending of [range] in [getSpentByCategory],
  /// of all categories unless [categoryId] is given. [withReceived] adds an
  /// entry without id for every money flow that already paid for a credit card.
  Future<List<Expense>> getExpenses(int? categoryId, String accountId, PBInterval range, List<BankAccount> bankAccounts, {bool withReceived = false}) async {
    final db = await database;
    final result = <Expense>[];
    for (final (:account, :interval) in await _countedAccounts(accountId, range, bankAccounts)) {
      final rows = await db.query(
        "expenses",
        where: "accountId = ? AND date >= ? AND date < ?${categoryId == null ? "" : " AND categoryId = ?"}${accountId == "*" ? " AND NOT ${isInternal("expenses")}" : ""}",
        whereArgs: [account.id, formatForSqlite(interval.start), formatForSqlite(interval.end), ?categoryId],
      );
      result.addAll(rows.map(Expense.new));
      if (!withReceived || !account.isCreditCard) continue;
      for (final flow in await receivedFlows(db, account.id!, interval.start, interval.end)) {
        if (categoryId != null && flow["categoryId"] != categoryId) continue;
        result.add(Expense({...flow, "accountId": account.id, "amount": -(flow["amount"] as num).toDouble()}..remove("id")));
      }
    }
    return result..sort((a, b) => a.date.compareTo(b.date));
  }

  Future<List<Map<String, dynamic>>> exportTable(String table) async {
    final db = await database;
    return await db.query(table);
  }

  Future<void> resetDatabase([bool keepSettings = false]) async {
    final db = await database;
    List<String> tables;

    if (keepSettings) {
      tables = ['expenses', 'categories', 'autoexpenses', 'bankaccounts', 'categoryBudgets', 'creditCardRefills', 'editLog', 'intervals', 'realizedCategoryBudgets', 'realizedBankaccounts', 'realizedAutoexpenses', 'categoryOptions', 'categoryRules', 'importBatches', 'importedExpenses'];
    } else {
      tables = ['expenses', 'categories', 'settings', 'autoexpenses', 'bankaccounts', 'categoryBudgets', 'creditCardRefills', 'editLog', 'intervals', 'realizedCategoryBudgets', 'realizedBankaccounts', 'realizedAutoexpenses', 'categoryOptions', 'categoryRules', 'importBatches', 'importedExpenses'];
    }

    for (final table in tables) {
      await db.delete(table);
    }
  }

  /// Settings that belong to this device and never come from a backup.
  static const _deviceSettings = [
    'isPro', 'isDesktopPro', 'sharedDbUrl', 'lastProcessedBatchId', 'lastSync', 'syncMode', 'syncFrequency',
  ];

  /// Replaces all data with the content of a backup. Throws if the backup is
  /// unusable, in which case nothing has changed.
  Future<void> importData(Map<String, dynamic> data) async {
    // table -> key in the backup file
    const tables = {
      'expenses': 'expenses',
      'autoexpenses': 'autoexpenses',
      'bankaccounts': 'bankaccounts',
      'categoryBudgets': 'categoryBudgets',
      'categories': 'categories',
      'creditCardRefills': 'creditCardRefills',
      'intervals': 'intervals',
      'realizedBankaccounts': 'realized_bankaccounts',
      'realizedCategoryBudgets': 'realized_categorybudgets',
      'realizedAutoexpenses': 'realized_autoexpenses',
      'categoryOptions': 'category_options',
      'categoryRules': 'category_rules',
      'importBatches': 'import_batches',
      'importedExpenses': 'imported_expenses',
    };
    _logger.debug("Loading data from keys: ${data.keys}", tag: "import");

    // Older backups lack the tables that were added later, but never these
    for (final key in ['expenses', 'bankaccounts', 'categories', 'categoryBudgets']) {
      if (data[key] is! List) throw FormatException("Backup has no $key");
    }
    if ((data['bankaccounts'] as List).isEmpty) throw const FormatException("Backup has no bank accounts");

    // One transaction, so a failing import leaves the old data untouched.
    await transaction((txn) async {
      final Map<String, Set> columnsOf = {};
      Future<Map<String, dynamic>> knownColumns(String table, dynamic row) async {
        final columns = columnsOf[table] ??= (await txn.rawQuery("PRAGMA table_info($table)")).map((c) => c["name"]).toSet();
        return {
          for (final entry in (row as Map).entries)
            if (columns.contains(entry.key)) entry.key as String: entry.value is bool ? (entry.value ? 1 : 0) : entry.value,
        };
      }

      for (final table in tables.entries) {
        await txn.delete(table.key);
        for (final row in (data[table.value] as List? ?? const [])) {
          await txn.insert(table.key, await knownColumns(table.key, row));
        }
      }

      // The log describes changes to the replaced data
      await txn.delete('editLog');

      final importedSettings = data['settings'] as List? ?? const [];
      if (importedSettings.isNotEmpty) {
        final current = (await txn.query('settings', limit: 1)).firstOrNull;
        final settings = await knownColumns('settings', importedSettings.first);
        _deviceSettings.forEach(settings.remove);
        await txn.delete('settings');
        await txn.insert('settings', {
          ...settings,
          'id': 1,
          for (final key in _deviceSettings)
            if (current != null) key: current[key],
        });
      }
    });
    _logger.debug("Finished import", tag: "import");
  }

  Future<void> insertRefill(Map<String, dynamic> refill, {DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    int id = await db.insert('creditCardRefills', cleanupMap(refill));
    await insertEditLog("creditCardRefills", id, "insert", dbObj: db);
  }


  Future<void> moveExpense(int id, int newCatid, int newAccountId) async {
    await transaction((db) async {
      await db.update("expenses", {"categoryId": newCatid, "accountId": newAccountId}, where: "id = ?", whereArgs: [id]);
      await insertEditLog("expenses", id, "update", dbObj: db);
    });
  }

  Future<void> moveAutoExpense(int id, int newCatid, int newAccountId) => transaction((db) async {
    await db.update("autoexpenses", {"categoryId": newCatid, "accountId": newAccountId}, where: "id = ?", whereArgs: [id]);
    await insertEditLog("autoexpenses", id, "update", dbObj: db);

    List<Map<String, dynamic>> exp = await db.query("expenses", columns: ["id", "date"], where: "autoId = ? AND DATE(date) >= DATE(?)", whereArgs: [id, formatForSqlite(DateTime.now())]);
    for (Map<String, dynamic> entry in exp) {
      await db.update("expenses", {"categoryId": newCatid, "accountId": newAccountId}, where: "id = ?", whereArgs: [entry['id']]);
      await insertEditLog("expenses", entry['id'], "update", dbObj: db);
    }
  });

  Future<DateTime> getLastSync({DatabaseExecutor? dbObj}) async {
    final db = dbObj ?? await database;
    String result = (await db.query("settings"))[0]['lastSync'].toString();
    if (result == "none") {
      return DateTime.fromMicrosecondsSinceEpoch(0);
    }
    return DateTime.parse(result);
  }
}

/// Flags arrive as bool from the UI and as 0/1 from SQLite and backups.
bool dbBool(dynamic value) => value == true || value == 1 || value == "1";

String createLabel(PBInterval range) {
  if (range.start.day == 1 && range.end.day == 1) {
    return shortMonthYr(range.start);
  } else {
    return "${shortMonthYr(range.start)} / ${shortMonthYr(range.end)}";
  }
}

String colorToHex(Color color) {
  return color.toARGB32().toRadixString(16).padLeft(8, '0');
}

Color hexToColor(String hex) {
  return Color(int.parse(hex, radix: 16));
}

String formatForSqlite(DateTime dt) {
  return dt.toIso8601String().replaceFirst("T", " ").split(".").first;
}
