import 'dart:io';
import 'dart:typed_data';

import 'package:jne_household_app/shared_database/sync_tables.dart';
// ignore: unnecessary_import
import 'package:sqflite/sqflite.dart';  // mobile specific
import 'package:sqflite_common_ffi/sqflite_ffi.dart'; // desktop specific

class InvalidRemoteDatabaseException implements Exception {
  final String reason;
  const InvalidRemoteDatabaseException(this.reason);
  @override
  String toString() => "The shared database is not usable: $reason";
}

/// Schema version of the shared file. Older app versions reset a higher number
/// back to theirs, so a future increase needs migrations that can run twice.
const int remoteDbVersion = 9;

/// The decrypted shared database, opened from a private temporary file.
class RemoteDatabaseFile {
  static const _tempPrefix = "temp_remote_db";
  static int _counter = 0;

  final File _file;
  final Database db;

  RemoteDatabaseFile._(this._file, this.db);

  static File _newTempFile(Directory dir) =>
      File("${dir.path}/${_tempPrefix}_${DateTime.now().microsecondsSinceEpoch}_${_counter++}.sqlite");

  /// Removes decrypted copies left behind by a crash or an older version.
  static Future<void> cleanUp(Directory dir) async {
    if (!await dir.exists()) return;
    await for (final entry in dir.list()) {
      if (entry is File && entry.uri.pathSegments.last.startsWith(_tempPrefix)) {
        try {
          await entry.delete();
        } catch (_) {
          // In use or already gone; the next run tries again.
        }
      }
    }
  }

  static Future<RemoteDatabaseFile> create(Directory dir) async {
    final file = _newTempFile(dir);
    final db = await openDatabase(
      file.absolute.path,
      version: remoteDbVersion,
      singleInstance: false,
      onCreate: (db, version) async {
        await _createTables(db);
        await _createAddedTables(db);
      },
    );
    return RemoteDatabaseFile._(file, db);
  }

  /// Opens decrypted content and makes sure that it is an intact, filled shared
  /// database. Nothing may ever be derived from a file that fails this check.
  static Future<RemoteDatabaseFile> open(Directory dir, Uint8List content) async {
    final file = _newTempFile(dir);
    await file.writeAsBytes(content, flush: true);
    Database? db;
    try {
      db = await openDatabase(file.absolute.path, singleInstance: false);
      final check = await db.rawQuery("PRAGMA quick_check");
      if (check.length != 1 || check.first.values.first != "ok") {
        throw const InvalidRemoteDatabaseException("damaged content");
      }
      await _upgrade(db);
      await _createAddedTables(db);

      final tables = (await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'")).map((row) => row['name']).toSet();
      if (!tables.containsAll([...syncedTables, 'editLog', 'registeredDevices'])) {
        throw const InvalidRemoteDatabaseException("missing tables");
      }
      for (final table in ['editLog', 'bankaccounts']) {
        if ((await db.query(table, limit: 1)).isEmpty) {
          throw InvalidRemoteDatabaseException("$table is empty");
        }
      }
      return RemoteDatabaseFile._(file, db);
    } catch (e) {
      await db?.close();
      await _delete(file);
      if (e is InvalidRemoteDatabaseException) rethrow;
      throw InvalidRemoteDatabaseException(e.toString());
    }
  }

  /// Closes the database and returns the content of the file.
  Future<Uint8List> closeAndRead() async {
    await db.close();
    return _file.readAsBytes();
  }

  Future<void> dispose() async {
    try {
      if (db.isOpen) await db.close();
    } finally {
      await _delete(_file);
    }
  }

  static Future<void> _delete(File file) async {
    for (final suffix in ["", "-journal", "-wal", "-shm"]) {
      final part = File(file.path + suffix);
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {
        // Removed by cleanUp() later.
      }
    }
  }

  static Future<void> _createTables(Database db) async {
    await db.execute('CREATE TABLE expenses(id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT, amount REAL, accountId INTEGER DEFAULT -1, categoryId INTEGER, description TEXT, auto INTEGER DEFAULT 0, autoId INTEGER DEFAULT -1)');
    await db.execute('CREATE TABLE categories(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, color TEXT, position INTEGER)');
    await db.execute("CREATE TABLE autoexpenses (id INTEGER PRIMARY KEY AUTOINCREMENT, amount REAL, accountId INTEGER DEFAULT -1, categoryId INTEGER, description TEXT, bookingPrinciple TEXT, bookingDay INTEGER, principleMode TEXT DEFAULT 'monthly', receiverAccountId DEFAULT -1, moneyFlow INTEGER DEFAULT 0, ratePayment INTEGER DEFAULT 0, rateCount INTEGER, firstRateAmount REAL, lastRateAmount REAL)");
    await db.execute("CREATE TABLE bankaccounts (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, balance REAL, income REAL, description TEXT, budgetResetPrinciple TEXT, budgetResetDay INTEGER, lastSavingRun TEXT DEFAULT 'none', isCreditCard INTEGER DEFAULT 0, refillsFrom INTEGER DEFAULT -1, refillPrincipleMode TEXT DEFAULT 'monthly')");
    await db.execute('CREATE TABLE categoryBudgets(id INTEGER PRIMARY KEY AUTOINCREMENT, categoryId INTEGER, accountId INTEGER, budget REAL, overrideBankAccount INTEGER DEFAULT null)');
    await db.execute('CREATE TABLE editLog (id INTEGER PRIMARY KEY AUTOINCREMENT, affectedTable TEXT, affectedId INTEGER, type TEXT, sharedBatchId INTEGER DEFAULT -1)');
    await db.execute('CREATE TABLE registeredDevices (id TEXT PRIMARY KEY, deviceMetadata TEXT, isPro INTEGER DEFAULT 0, blocked INTEGER DEFAULT 0)');
    await db.execute('CREATE TABLE creditCardRefills (id INTEGER PRIMARY KEY AUTOINCREMENT, accountId INTEGER, creditAccountId INTEGER, amount REAL, date TEXT, categoryId INTEGER)');
    await db.execute('CREATE TABLE intervals (id INTEGER PRIMARY KEY, start TEXT, end TEXT, accountId INTEGER)');
    await db.execute('CREATE TABLE realizedCategoryBudgets (id INTEGER PRIMARY KEY, intervalId INTEGER, accountId INTEGER, categoryId INTEGER, budget REAL, overrideBankAccount INTEGER DEFAULT null)');
    await db.execute('CREATE TABLE realizedBankaccounts (id INTEGER PRIMARY KEY, intervalId INTEGER, accountId INTEGER, balance REAL, income REAL)');
    await db.execute('CREATE TABLE realizedAutoexpenses (id INTEGER PRIMARY KEY, intervalId INTEGER, autoexpenseId INTEGER, expenseId INTEGER)');
  }

  // Independent of the schema version, because older app versions would set a
  // higher number back.
  static Future<void> _createAddedTables(Database db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS categoryOptions (id INTEGER PRIMARY KEY AUTOINCREMENT, categoryId INTEGER, icon TEXT, fixedOnly INTEGER DEFAULT 0, rolloverSince TEXT)');
    await db.execute('CREATE TABLE IF NOT EXISTS categoryRules (id INTEGER PRIMARY KEY AUTOINCREMENT, pattern TEXT, categoryId INTEGER, position INTEGER DEFAULT 0)');
  }

  /// Brings files of older versions up to date. Every step can run repeatedly.
  /// A file with a higher version is used as it is.
  static Future<void> _upgrade(Database db) async {
    final oldVersion = await db.getVersion();
    if (oldVersion >= remoteDbVersion) return;
    if (oldVersion < 1) throw const InvalidRemoteDatabaseException("unknown version");

    await db.transaction((txn) async {
      Future<void> addColumn(String table, String column, String definition) async {
        final columns = await txn.rawQuery("PRAGMA table_info($table)");
        if (columns.any((c) => c['name'] == column)) return;
        await txn.execute("ALTER TABLE $table ADD COLUMN $column $definition");
      }

      if (oldVersion < 3) {
        await txn.execute('DROP TABLE IF EXISTS registeredDevices');
        await txn.execute('CREATE TABLE registeredDevices (id TEXT PRIMARY KEY, deviceMetadata TEXT, isPro INTEGER DEFAULT 0, blocked INTEGER DEFAULT 0)');
      }
      await addColumn('autoexpenses', 'ratePayment', 'INTEGER DEFAULT 0');
      await addColumn('autoexpenses', 'rateCount', 'INTEGER');
      await addColumn('autoexpenses', 'firstRateAmount', 'REAL');
      await addColumn('autoexpenses', 'lastRateAmount', 'REAL');
      await addColumn('bankaccounts', 'isCreditCard', 'INTEGER DEFAULT 0');
      await addColumn('bankaccounts', 'refillsFrom', 'INTEGER DEFAULT -1');
      await addColumn('bankaccounts', 'refillPrincipleMode', "TEXT DEFAULT 'monthly'");
      await txn.execute('CREATE TABLE IF NOT EXISTS creditCardRefills (id INTEGER PRIMARY KEY AUTOINCREMENT, accountId INTEGER, creditAccountId INTEGER, amount REAL, date TEXT, categoryId INTEGER)');
      await addColumn('creditCardRefills', 'categoryId', 'INTEGER');
      await addColumn('categoryBudgets', 'overrideBankAccount', 'INTEGER DEFAULT null');
      await txn.execute('CREATE TABLE IF NOT EXISTS intervals (id INTEGER PRIMARY KEY, start TEXT, end TEXT, accountId INTEGER)');
      await txn.execute('CREATE TABLE IF NOT EXISTS realizedCategoryBudgets (id INTEGER PRIMARY KEY, intervalId INTEGER, accountId INTEGER, categoryId INTEGER, budget REAL, overrideBankAccount INTEGER DEFAULT null)');
      await txn.execute('CREATE TABLE IF NOT EXISTS realizedBankaccounts (id INTEGER PRIMARY KEY, intervalId INTEGER, accountId INTEGER, balance REAL, income REAL)');
      await txn.execute('CREATE TABLE IF NOT EXISTS realizedAutoexpenses (id INTEGER PRIMARY KEY, intervalId INTEGER, autoexpenseId INTEGER, expenseId INTEGER)');
      await txn.execute('PRAGMA user_version = $remoteDbVersion');
    });
  }
}
