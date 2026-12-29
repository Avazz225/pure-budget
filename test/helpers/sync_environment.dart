/// Several simulated devices that share one file in memory.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/services/remote/auth.dart' as auth;
import 'package:jne_household_app/shared_database/encryption_handler.dart';
import 'package:jne_household_app/shared_database/local_sync_store.dart';
import 'package:jne_household_app/shared_database/remote_database_file.dart';
import 'package:jne_household_app/shared_database/shared_database.dart';
import 'package:jne_household_app/shared_database/storage_backend.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../fixtures/v4/database_helper.dart' as v4_helper;
import '../fixtures/v4/network_handler.dart' as v4_transport;
import '../fixtures/v4/shared_database.dart' as v4;
import 'test_database.dart';

const remotePath = "memory://shared";

class FakeBackend implements StorageBackend {
  Uint8List? content;
  int uploads = 0;
  int downloads = 0;

  /// Thrown by every access.
  Object? error;

  /// Thrown by uploads before anything is stored.
  bool failUploads = false;

  /// The upload arrives, but its confirmation does not.
  bool loseConfirmation = false;

  /// Runs once directly before the next upload is checked.
  Future<void> Function()? beforeUpload;

  /// Runs once directly after the next download.
  Future<void> Function()? afterDownload;

  String? get _revision => content == null ? null : revisionFromHeader(content!, content!.length);

  @override
  Future<bool> exists(String path) async {
    if (error != null) throw error!;
    return content != null;
  }

  @override
  Future<RemoteFile> download(String path) async {
    if (error != null) throw error!;
    if (content == null) throw const RemoteFileMissingException();
    downloads++;
    final file = RemoteFile(content!, _revision!);
    final hook = afterDownload;
    afterDownload = null;
    await hook?.call();
    return file;
  }

  @override
  Future<void> upload(String path, Uint8List data, {required String? expectedRevision}) async {
    if (error != null) throw error!;
    final hook = beforeUpload;
    beforeUpload = null;
    await hook?.call();
    if (failUploads) throw const SocketException("Connection lost");
    if (expectedRevision != _revision) throw const RemoteChangedException();
    content = data;
    uploads++;
    if (loseConfirmation) throw TimeoutException("No answer");
  }
}

class SyncEnvironment {
  final Directory dir;
  final FakeBackend backend = FakeBackend();
  Directory get temp => Directory("${dir.path}/temp");

  SyncEnvironment._(this.dir);

  static Future<SyncEnvironment> create() async {
    FlutterSecureStorage.setMockInitialValues({});
    final env = SyncEnvironment._(await Directory.systemTemp.createTemp("sync_test"));
    await env.temp.create();
    addTearDown(env._dispose);
    return env;
  }

  final List<Device> _devices = [];

  Future<Device> device(String name) async {
    final file = "${dir.path}/$name.db";
    final template = await setUpTestDatabase();
    await template.execute("VACUUM INTO '$file'");
    await tearDownTestDatabase();
    final db = await databaseFactoryFfi.openDatabase(file, options: OpenDatabaseOptions(singleInstance: false));
    // Independent of the schema of the test database; see [Device.addNewTables].
    for (final table in ['categoryOptions', 'categoryRules', 'importBatches', 'importedExpenses']) {
      await db.execute('DROP TABLE IF EXISTS $table');
    }
    final device = Device(this, name, db);
    _devices.add(device);
    return device;
  }

  /// Two devices that already share a file.
  Future<(Device, Device)> pair() async {
    final a = await device("a");
    final b = await device("b");
    expect(await a.connect(), isTrue);
    expect(await b.connect(), isTrue);
    return (a, b);
  }

  Future<T> withRemote<T>(Future<T> Function(Database db) action, {bool write = false}) async {
    final key = await EncryptionHelper.loadKey();
    final file = await RemoteDatabaseFile.open(temp, await EncryptionHelper.decrypt(backend.content!, key));
    try {
      final result = await action(file.db);
      if (write) backend.content = await EncryptionHelper.encrypt(await file.closeAndRead(), key);
      return result;
    } finally {
      await file.dispose();
    }
  }

  Future<void> writeRemote(Future<void> Function(Database db) action) => withRemote(action, write: true);

  /// Every device holds exactly the content of the shared file.
  Future<void> expectConverged(List<Device> devices) async {
    final remote = await withRemote((db) => contentOf(db));
    for (final device in devices) {
      final local = await contentOf(device.db);
      for (final table in local.keys) {
        expect(local[table], remote[table], reason: "$table on ${device.name}");
      }
      expect(await device.db.query('editLog', where: 'sharedBatchId = -1'), isEmpty, reason: "editLog on ${device.name}");
    }
  }

  List<String> get leftoverFiles => temp.listSync().map((f) => f.path).toList();

  Future<void> _dispose() async {
    DatabaseHelper.resetForTesting();
    for (final device in _devices) {
      await device.db.close();
    }
    final leftovers = leftoverFiles;
    await dir.delete(recursive: true);
    expect(leftovers, isEmpty, reason: "decrypted copies must not stay behind");
  }
}

/// All synchronized rows ordered by id, with numbers and columns normalized.
Future<Map<String, List<String>>> contentOf(Database db) async => {
  for (final table in await LocalSyncStore.tablesOf(db))
    table: [
      for (final row in await db.query(table, orderBy: 'id'))
        (row.keys.toList()..sort()).map((c) => "$c=${row[c] is num ? (row[c] as num).toDouble() : row[c]}").join(", "),
    ],
};

class Device {
  final SyncEnvironment env;
  final String name;
  final Database db;
  late final v4.SharedDatabase _old = v4.SharedDatabase(v4_helper.DatabaseHelper(db))
    ..tempRemoteDbCopyFile = File("${env.dir.path}/v4_$name.sqlite");
  SharedDatabase? _shared;

  Device(this.env, this.name, this.db);

  /// Makes this device the active one of the process-wide singletons.
  Future<DatabaseHelper> use() async {
    DatabaseHelper.overrideDatabaseForTesting(db);
    await auth.saveKey("device-$name", "pureBudgetDeviceId");
    return DatabaseHelper();
  }

  Future<SharedDatabase> get shared async =>
      (await use(), _shared ??= SharedDatabase(DatabaseHelper(), backendFor: (_) => env.backend, tempDir: env.temp)).$2;

  Future<bool> connect() async => (await shared).initSharedDatabase(remotePath, false, newConnection: true);

  Future<bool> sync({bool changeKey = false}) async => (await syncResult(changeKey: changeKey))[0];

  Future<List<bool>> syncResult({bool changeKey = false}) async =>
      (await shared).syncWithRemote(remotePath, changeEncryptKey: changeKey);

  void _prepareOld() {
    v4.v4RemoteExists = env.backend.content != null;
    v4_transport.v4Upload = (bytes) async {
      env.backend.content = Uint8List.fromList(bytes);
      env.backend.uploads++;
    };
    v4_transport.v4Download = () async => env.backend.content!;
  }

  Future<bool> oldConnect() async {
    await use();
    _prepareOld();
    return _old.initSharedDatabase(remotePath, false, newConnection: true);
  }

  Future<bool> oldSync() async {
    await use();
    _prepareOld();
    return (await _old.syncWithRemote(remotePath))[0];
  }

  // ── User actions ──────────────────────────────────────────────────────────

  /// The tables of version 5.0.
  Future<void> addNewTables() async {
    await db.execute('CREATE TABLE IF NOT EXISTS categoryOptions (id INTEGER PRIMARY KEY, categoryId INTEGER, icon TEXT, fixedOnly INTEGER DEFAULT 0, rolloverSince TEXT)');
    await db.execute('CREATE TABLE IF NOT EXISTS categoryRules (id INTEGER PRIMARY KEY, pattern TEXT, categoryId INTEGER, position INTEGER DEFAULT 0)');
    await db.execute('CREATE TABLE IF NOT EXISTS importBatches (id INTEGER PRIMARY KEY, date TEXT, name TEXT, accountId INTEGER)');
    await db.execute('CREATE TABLE IF NOT EXISTS importedExpenses (id INTEGER PRIMARY KEY, batchId INTEGER, expenseId INTEGER, hash TEXT)');
  }

  Future<void> _log(String table, int id, String type) =>
      db.insert('editLog', {'affectedTable': table, 'affectedId': id, 'type': type});

  Future<List<Map<String, Object?>>> pending(String table, int id) =>
      db.query('editLog', where: 'sharedBatchId = -1 AND affectedTable = ? AND affectedId = ?', whereArgs: [table, id], orderBy: 'id');

  Future<int> insert(String table, Map<String, Object?> values) async {
    final id = await db.insert(table, values);
    await _log(table, id, 'insert');
    return id;
  }

  Future<void> update(String table, int id, Map<String, Object?> values) async {
    await db.update(table, values, where: 'id = ?', whereArgs: [id]);
    if ((await pending(table, id)).isEmpty) await _log(table, id, 'update');
  }

  Future<void> delete(String table, int id) async {
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
    final entries = await pending(table, id);
    for (final entry in entries.where((e) => e['type'] != 'delete')) {
      await db.delete('editLog', where: 'id = ?', whereArgs: [entry['id']]);
    }
    final types = entries.map((e) => e['type']);
    if (!types.contains('insert') && !types.contains('delete')) await _log(table, id, 'delete');
  }

  Future<int> addExpense(String description, {double amount = 10, int account = -1, int category = -1, Map<String, Object?> more = const {}}) =>
      insert('expenses', {
        'date': '2026-03-05 00:00:00', 'amount': amount, 'accountId': account, 'categoryId': category, 'description': description, ...more,
      });

  Future<int> addCategory(String name) => insert('categories', {'name': name, 'color': 'ff000000', 'position': 1});

  Future<int> addAccount(String name, {int refillsFrom = -1}) => insert('bankaccounts', {
    'name': name, 'balance': 0.0, 'income': 100.0, 'budgetResetPrinciple': 'monthStart', 'budgetResetDay': 1, 'refillsFrom': refillsFrom,
  });

  Future<Map<String, Object?>> find(String table, String column, Object value) async =>
      (await db.query(table, where: '$column = ?', whereArgs: [value])).single;

  Future<int> idOf(String table, String column, Object value) async => (await find(table, column, value))['id'] as int;

  Future<List<String>> get expenses async =>
      (await db.query('expenses')).map((e) => e['description'] as String).toList()..sort();

  Future<Map<String, List<String>>> get content => contentOf(db);
}
