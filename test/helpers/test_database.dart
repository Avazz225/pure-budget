/// Test helper: opens an in-memory SQLite database with the full production
/// schema and wires it into the DatabaseHelper singleton.
///
/// Usage:
///   setUp(setUpTestDatabase);
///   tearDown(tearDownTestDatabase);
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Module-level reference so tearDown can close the DB without going through
// the DatabaseHelper singleton (which might try to call _initDatabase if setUp
// failed mid-way).
Database? _currentTestDb;

// Logger.init() uses a `late final` field — call it only once per process.
bool _loggerInitialized = false;

/// Opens a fresh in-memory database with the production schema and injects it
/// into DatabaseHelper. Call at the start of every test or in setUp.
Future<Database> setUpTestDatabase() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  if (!_loggerInitialized) {
    await Logger().init(minLevel: LogLevel.error);
    _loggerInitialized = true;
  }

  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final db = await databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: DatabaseHelper.schemaVersion,
      onCreate: DatabaseHelper().createSchema,
    ),
  );

  _currentTestDb = db;
  DatabaseHelper.overrideDatabaseForTesting(db);
  return db;
}

/// Closes the database and resets the DatabaseHelper singleton.
/// Call in tearDown.
Future<void> tearDownTestDatabase() async {
  await _currentTestDb?.close();
  _currentTestDb = null;
  DatabaseHelper.resetForTesting();
}
