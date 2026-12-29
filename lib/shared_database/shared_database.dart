import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/services/remote/auth.dart' as auth;
import 'package:jne_household_app/shared_database/encryption_handler.dart';
import 'package:jne_household_app/shared_database/local_sync_store.dart';
import 'package:jne_household_app/shared_database/remote_database_file.dart';
import 'package:jne_household_app/shared_database/storage_backend.dart';
import 'package:jne_household_app/services/transfers.dart';
import 'package:jne_household_app/shared_database/sync_tables.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

const _lookupTimeout = Duration(seconds: 30);
const _downloadTimeout = Duration(seconds: 120);
const _uploadTimeout = Duration(seconds: 180);

Future<bool> checkRemoteDbExists(String sharedDbFilePath) async {
  if (sharedDbFilePath == "none") return false;
  return resolveStorageBackend(sharedDbFilePath).exists(sharedDbFilePath).timeout(_lookupTimeout);
}

class DeviceBlockedException implements Exception {
  final Map<String, dynamic> device;
  const DeviceBlockedException(this.device);
  @override
  String toString() => "This device has been blocked";
}

/// Result of a key check, see [SharedDatabase.verifyKey].
enum KeyCheck { valid, wrongKey, unreachable }

class SharedDatabase {
  static const _maxAttempts = 5;

  /// Only one operation at a time may work with the shared file.
  static Future<void> _queue = Future.value();

  final DatabaseHelper localDb;
  final StorageBackendResolver _backendFor;
  final _logger = Logger();
  Directory? _tempDir;

  /// Set when only the user can restore the access by signing in again.
  bool signInRequired = false;

  /// Pro status determined by the last successful operation.
  bool lastProStatus = false;

  /// Ids changed by the last sync: table -> old id -> new id.
  Map<String, Map<int, int>> lastIdChanges = {};

  SharedDatabase(this.localDb, {StorageBackendResolver backendFor = resolveStorageBackend, Directory? tempDir})
      : _backendFor = backendFor, _tempDir = tempDir;

  Future<void> initialize() async {
    _tempDir ??= (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
        ? await getApplicationSupportDirectory()
        : await getTemporaryDirectory();
  }

  Future<T> _exclusive<T>(Future<T> Function() action) {
    final result = _queue.then((_) async {
      await initialize();
      await RemoteDatabaseFile.cleanUp(_tempDir!);
      return action();
    });
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  void _logFailure(Object error) {
    signInRequired = error is SignInRequiredException;
    // The exceptions used here never contain keys or tokens.
    _logger.warning("Shared database: $error", tag: "sharedDatabase");
  }

  // ── Connecting ────────────────────────────────────────────────────────────

  Future<bool> initSharedDatabase(String sharedDbFilePath, bool isPro, {bool newConnection = false}) async {
    if (sharedDbFilePath == "none") return false;
    if (!newConnection && await _backendExists(sharedDbFilePath)) {
      return (await syncWithRemote(sharedDbFilePath, isPro: isPro))[0];
    }
    return _exclusive(() async {
      try {
        final backend = _backendFor(sharedDbFilePath);
        if (await backend.exists(sharedDbFilePath).timeout(_lookupTimeout)) {
          await _join(backend, sharedDbFilePath, isPro);
        } else {
          await _create(backend, sharedDbFilePath, isPro);
        }
        signInRequired = false;
        return true;
      } catch (e) {
        _logFailure(e);
        return false;
      }
    });
  }

  Future<bool> _backendExists(String path) async {
    try {
      return await _backendFor(path).exists(path).timeout(_lookupTimeout);
    } catch (_) {
      return true; // Unknown: never create a new file because of an error.
    }
  }

  Future<void> _create(StorageBackend backend, String path, bool isPro) async {
    final store = LocalSyncStore(await localDb.database);
    final data = await store.startFresh(path);
    final batchId = DateTime.now().millisecondsSinceEpoch;

    final remote = await RemoteDatabaseFile.create(_tempDir!);
    try {
      await remote.db.transaction((txn) async {
        for (final table in syncedTables) {
          final columns = await LocalSyncStore.columnsOf(txn, table);
          final batch = txn.batch();
          for (final row in data[table] ?? const <Row>[]) {
            batch.insert(table, _only(columns, row));
            batch.insert('editLog', {'affectedTable': table, 'affectedId': row['id'], 'type': 'insert', 'sharedBatchId': batchId});
          }
          await batch.commit(noResult: true);
        }
      });
      await _registerDevice(remote.db, isPro);
      lastProStatus = await _readProStatus(remote.db, isPro);
      final cursor = await _readCursor(remote.db);

      final key = EncryptionHelper.createKey();
      await EncryptionHelper.savePendingKey(key);
      final encrypted = await EncryptionHelper.encrypt(await remote.closeAndRead(), key);
      await backend.upload(path, encrypted, expectedRevision: null).timeout(_uploadTimeout);
      await EncryptionHelper.promotePendingKey(key);
      await store.markReconciled(cursor);
    } finally {
      await remote.dispose();
    }
  }

  /// Replaces the local data by the shared data, once that is known to be
  /// complete and the device is registered.
  Future<void> _join(StorageBackend backend, String path, bool isPro) => _retryOnConflict(() async {
    final file = await _open(backend, path);
    try {
      final registered = await _registerDevice(file.remote.db, isPro);
      final store = LocalSyncStore(await localDb.database);
      final data = {for (final table in syncedTables) table: await file.remote.db.query(table)};
      final cursor = await _readCursor(file.remote.db);
      lastProStatus = await _readProStatus(file.remote.db, isPro);

      await store.backup();
      if (registered) await _upload(backend, path, file);
      await store.replaceAll(path, cursor, data);
    } finally {
      await file.remote.dispose();
    }
  });

  // ── File access ───────────────────────────────────────────────────────────

  Future<_OpenFile> _open(StorageBackend backend, String path) async {
    final file = await backend.download(path).timeout(_downloadTimeout);
    final activeKey = await EncryptionHelper.loadKey();
    try {
      return _OpenFile(await _decrypt(file, activeKey), file.revision, activeKey);
    } on Exception catch (e) {
      if (e is! DecryptionException && e is! InvalidRemoteDatabaseException) rethrow;
      // A key change may have reached the storage without being confirmed.
      final pendingKey = await EncryptionHelper.loadPendingKey();
      if (pendingKey.isEmpty) rethrow;
      final RemoteDatabaseFile remote;
      try {
        remote = await _decrypt(file, pendingKey);
      } on Exception {
        throw e;
      }
      await EncryptionHelper.promotePendingKey(pendingKey);
      return _OpenFile(remote, file.revision, pendingKey);
    }
  }

  Future<RemoteDatabaseFile> _decrypt(RemoteFile file, String key) async =>
      RemoteDatabaseFile.open(_tempDir!, await EncryptionHelper.decrypt(file.bytes, key));

  Future<void> _upload(StorageBackend backend, String path, _OpenFile file, {String? key}) async {
    final encrypted = await EncryptionHelper.encrypt(await file.remote.closeAndRead(), key ?? file.key);
    await backend.upload(path, encrypted, expectedRevision: file.revision).timeout(_uploadTimeout);
  }

  Future<T> _retryOnConflict<T>(Future<T> Function() action) async {
    for (int attempt = 1; ; attempt++) {
      try {
        return await action();
      } on RemoteChangedException {
        if (attempt >= _maxAttempts) rethrow;
        _logger.debug("Shared file changed meanwhile, starting over", tag: "sharedDatabase");
        await Future.delayed(Duration(milliseconds: 100 * attempt + Random().nextInt(200)));
      }
    }
  }

  /// Checks a key against the shared file before it replaces the current one.
  Future<KeyCheck> verifyKey(String sharedDbFilePath, String key) => _exclusive(() async {
    try {
      final file = await _backendFor(sharedDbFilePath).download(sharedDbFilePath).timeout(_downloadTimeout);
      await (await _decrypt(file, key)).dispose();
      return KeyCheck.valid;
    } on DecryptionException {
      return KeyCheck.wrongKey;
    } on InvalidRemoteDatabaseException {
      return KeyCheck.wrongKey;
    } catch (e) {
      _logFailure(e);
      return KeyCheck.unreachable;
    }
  });

  // ── Devices ───────────────────────────────────────────────────────────────

  static bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  Future<bool> _readProStatus(Database remote, bool isPro) async {
    final devices = await remote.query("registeredDevices", where: "isPro = ? and blocked = ?", whereArgs: [1, 0], limit: 1);
    return devices.isNotEmpty || (_isMobile && isPro);
  }

  /// Returns whether the registration changed.
  Future<bool> _registerDevice(Database remote, bool isPro) async {
    final metadata = <String, dynamic>{
      "platform": Platform.operatingSystem,
      "version": Platform.operatingSystemVersion,
    };
    final proValue = (isPro && _isMobile) ? 1 : 0;

    String uuid = await auth.loadKey("pureBudgetDeviceId");
    if (uuid == "") {
      uuid = const Uuid().v4();
      await auth.saveKey(uuid, "pureBudgetDeviceId");
    }

    final devices = await remote.query("registeredDevices", where: "id = ?", whereArgs: [uuid]);
    if (devices.isEmpty) {
      await remote.insert("registeredDevices", {"id": uuid, "deviceMetadata": jsonEncode(metadata), "isPro": proValue});
      return true;
    }

    final device = devices.first;
    if (device['blocked'] == 1) throw DeviceBlockedException(device);

    Object? customName;
    try {
      customName = jsonDecode(device['deviceMetadata'] as String)['customname'];
    } catch (_) {
      // Unreadable metadata is replaced.
    }
    if (customName != null) metadata['customname'] = customName;
    final values = {"deviceMetadata": jsonEncode(metadata), "isPro": proValue};
    if (sameContent(values, device)) return false;
    await remote.update("registeredDevices", values, where: "id = ?", whereArgs: [uuid]);
    return true;
  }

  Future<List<Map<String, dynamic>>> getRegisteredDevices(String sharedDbFilePath) => _exclusive(() async {
    try {
      final file = await _open(_backendFor(sharedDbFilePath), sharedDbFilePath);
      try {
        await _registerDevice(file.remote.db, false);
        return await file.remote.db.query("registeredDevices");
      } finally {
        await file.remote.dispose();
      }
    } on DeviceBlockedException catch (e) {
      return [e.device];
    } catch (e) {
      _logFailure(e);
      return [];
    }
  });

  Future<void> _updateDevice(String path, String uuid, Map<String, Object?> values) => _exclusive(() => _retryOnConflict(() async {
    final backend = _backendFor(path);
    final file = await _open(backend, path);
    try {
      await file.remote.db.update("registeredDevices", values, where: "id = ?", whereArgs: [uuid]);
      await _upload(backend, path, file);
    } finally {
      await file.remote.dispose();
    }
  }));

  Future<bool> updateRegisteredDeviceMetadata(String sharedDbFilePath, String uuid, Map<String, dynamic> metadata) async {
    try {
      await _updateDevice(sharedDbFilePath, uuid, {"deviceMetadata": jsonEncode(metadata)});
      return true;
    } catch (e) {
      _logFailure(e);
      return false;
    }
  }

  Future<bool> changeBlockStatus(String sharedDbFilePath, int newStatus, String uuid) async {
    await _updateDevice(sharedDbFilePath, uuid, {"blocked": newStatus});
    return true;
  }

  // ── Synchronization ───────────────────────────────────────────────────────

  /// Whether there are local changes which are not part of the shared file yet.
  Future<bool> hasPendingChanges() async => LocalSyncStore(await localDb.database).hasPendingChanges();

  /// Date of the copy made before the first comparison, null without one.
  Future<DateTime?> get backupDate async => LocalSyncStore(await localDb.database).backupDate;

  /// Restores that copy; see [LocalSyncStore.restoreBackup].
  Future<void> restoreBackup() => _exclusive(() async => LocalSyncStore(await localDb.database).restoreBackup());

  /// Returns: successful, pro status in the shared database, locked out.
  Future<List<bool>> syncWithRemote(String sharedDbFilePath, {bool isPro = false, bool changeEncryptKey = false}) async {
    if (sharedDbFilePath == "none") return [false, false, false];

    return _exclusive(() async {
      lastIdChanges = {};
      try {
        final newKey = changeEncryptKey ? EncryptionHelper.createKey() : null;
        await _retryOnConflict(() => _sync(sharedDbFilePath, isPro, newKey));
        signInRequired = false;
        return [true, lastProStatus, false];
      } on DeviceBlockedException {
        return [false, false, true];
      } catch (e) {
        _logFailure(e);
        return [false, false, false];
      }
    });
  }

  Future<void> _sync(String path, bool isPro, String? newKey) async {
    final backend = _backendFor(path);
    final file = await _open(backend, path);
    try {
      final remote = file.remote.db;
      final registered = await _registerDevice(remote, isPro);
      final store = LocalSyncStore(await localDb.database);
      await store.prepare(path);
      await store.recoverInterrupted(remote);

      // Without a valid position in the log everything is compared once.
      final cursor = await store.cursor;
      final full = cursor == null || !await _isCursorValid(remote, cursor);
      if (cursor == null) await store.backup();

      final lost = await store.requeueLostBatches(remote);
      if (lost > 0) _logger.info("Transferring $lost overwritten changes again", tag: "sharedDatabase");

      final logged = await _LoggedIds.read(remote);
      if (full) {
        final known = {...logged.keys};
        for (final table in syncedTables) {
          known.addAll((await remote.query(table, columns: ['id'])).map((row) => (table, row['id'] as int)));
        }
        await store.queueUnknownRows(known);
      }

      final snapshot = await store.snapshot();
      final push = _Push(remote, logged, snapshot, _nextBatchId(await _maxBatchId(remote), await store.lastBatchId));
      final plan = await push.run(await localDb.database);

      final changes = await _readChanges(remote, full ? null : int.parse(cursor.split('|').first), push.touched);
      final newCursor = await _readCursor(remote);
      lastProStatus = await _readProStatus(remote, isPro);

      if (plan.hasPushes || registered || newKey != null) {
        if (plan.hasPushes) await store.rememberPending(plan);
        if (newKey != null) await EncryptionHelper.savePendingKey(newKey);
        await _upload(backend, path, file, key: newKey);
        if (newKey != null) await EncryptionHelper.promotePendingKey(newKey);
      } else {
        _logger.debug("Skipping upload, no upstream changes.", tag: "sharedDatabase");
      }
      lastIdChanges = await store.apply(plan, changes: changes, knownMaxIds: snapshot.maxIds, cursor: newCursor);
    } finally {
      await file.remote.dispose();
    }
  }

  /// Batch ids always grow, even if the clock of this device is slow. The random
  /// step keeps them distinct from those of other devices in the same situation.
  static int _nextBatchId(int remoteMax, int localMax) =>
      max(DateTime.now().millisecondsSinceEpoch, max(remoteMax, localMax) + 1 + Random().nextInt(500));

  static Future<int> _maxBatchId(Database remote) async =>
      (await remote.rawQuery('SELECT MAX(sharedBatchId) AS batchId FROM editLog')).first['batchId'] as int? ?? -1;

  // The position in the log is its last row including the content, which reveals
  // whether the file has been replaced by one with a different history.
  static String _describe(Row row) => "${row['id']}|${row['sharedBatchId']}|${row['affectedTable']}|${row['affectedId']}|${row['type']}";

  static Future<String> _readCursor(Database remote) async =>
      _describe((await remote.query('editLog', orderBy: 'id DESC', limit: 1)).first);

  static Future<bool> _isCursorValid(Database remote, String cursor) async {
    final rows = await remote.query('editLog', where: 'id = ?', whereArgs: [int.parse(cursor.split('|').first)]);
    return rows.isNotEmpty && _describe(rows.first) == cursor;
  }

  /// Collects the final state of everything that was logged after [afterId]
  /// (`null`: of the whole file) and of the rows in [touched].
  static Future<RemoteChanges> _readChanges(Database remote, int? afterId, Set<RowKey> touched) async {
    final rows = <RowKey, Row>{};
    final deleted = <RowKey>{};
    final entries = await remote.query(
      'editLog',
      distinct: true,
      columns: ['affectedTable', 'affectedId'],
      where: afterId == null ? null : 'id > ?',
      whereArgs: afterId == null ? null : [afterId],
    );
    for (final table in syncedTables) {
      final ids = {
        for (final e in entries) if (e['affectedTable'] == table && e['affectedId'] is int) e['affectedId'] as int,
        for (final key in touched) if (key.$1 == table) key.$2,
      };
      if (ids.isEmpty && afterId != null) continue;
      final found = await LocalSyncStore.readRows(remote, table, afterId == null ? null : ids);
      for (final row in found.entries) {
        rows[(table, row.key)] = row.value;
      }
      deleted.addAll(ids.where((id) => !found.containsKey(id)).map((id) => (table, id)));
    }
    return RemoteChanges(rows, deleted);
  }
}

Row _only(Set<String> columns, Row row) => {for (final e in row.entries) if (columns.contains(e.key)) e.key: e.value};

class _OpenFile {
  final RemoteDatabaseFile remote;
  final String revision;
  final String key;
  const _OpenFile(this.remote, this.revision, this.key);
}

/// All ids that ever appeared in the log of the shared file. They are never
/// used for a different row again.
class _LoggedIds {
  final Set<RowKey> keys;
  final Map<String, int> maxIds;
  const _LoggedIds(this.keys, this.maxIds);

  static Future<_LoggedIds> read(Database remote) async {
    final keys = <RowKey>{};
    final maxIds = <String, int>{};
    for (final e in await remote.query('editLog', distinct: true, columns: ['affectedTable', 'affectedId'])) {
      final table = e['affectedTable'];
      final id = e['affectedId'];
      if (id is! int || !syncedTables.contains(table)) continue;
      keys.add((table as String, id));
      maxIds[table] = max(maxIds[table] ?? 0, id);
    }
    return _LoggedIds(keys, maxIds);
  }
}

/// Writes the local changes into the opened shared database.
class _Push {
  final Database remote;
  final _LoggedIds logged;
  final LocalSnapshot snapshot;
  final int batchId;

  final Map<String, Map<int, int>> _idMap = {};
  final List<SyncOperation> _operations = [];

  /// Remote rows whose state has to be taken over regardless of the log.
  final Set<RowKey> touched = {};

  _Push(this.remote, this.logged, this.snapshot, this.batchId);

  Future<SyncPlan> run(Database local) async {
    // Reduce the log to one operation per row. What counts is whether the row
    // still exists; the log only tells whether the others know it.
    final types = <RowKey, List<String>>{};
    for (final entry in snapshot.log) {
      if (!syncedTables.contains(entry['affectedTable'])) continue;
      types.putIfAbsent((entry['affectedTable'] as String, entry['affectedId'] as int), () => []).add(entry['type'] as String);
    }
    final inserts = <String, List<Row>>{for (final table in syncedTables) table: []};
    final updates = <RowKey, Row>{};
    final deletes = <RowKey>[];
    for (final MapEntry(:key, value: entries) in types.entries) {
      final row = snapshot.rows[key];
      final isNew = entries.contains('insert');
      if (key.$2 < 0) {
        // The "unassigned" rows exist everywhere: only their content changes.
        if (row != null) updates[key] = row;
        continue;
      }
      // The id was used for a second row after the first one had been deleted.
      if (isNew ? entries.first == 'delete' : row == null) deletes.add(key);
      if (row == null) continue;
      if (isNew) {
        inserts[key.$1]!.add(row);
      } else {
        updates[key] = row;
      }
    }

    await remote.transaction((txn) async {
      for (final key in deletes) {
        if (await txn.delete(key.$1, where: 'id = ?', whereArgs: [key.$2]) == 0) continue;
        _operations.add(SyncOperation(key.$1, 'delete', key.$2, key.$2));
      }

      // Rows missing remotely: deleted by another device, or never arrived.
      final existing = <String, Set<int>>{
        for (final table in syncedTables)
          table: (await LocalSyncStore.readRows(txn, table, updates.keys.where((k) => k.$1 == table).map((k) => k.$2))).keys.toSet(),
      };
      for (final key in updates.keys.toList()) {
        if (existing[key.$1]!.contains(key.$2)) continue;
        final row = updates.remove(key)!;
        if (key.$2 < 0) continue;
        if (logged.keys.contains(key)) {
          touched.add(key);
        } else {
          inserts[key.$1]!.add(row);
        }
      }

      for (final table in syncedTables) {
        await _insertRows(txn, local, table, inserts[table]!);
      }
      for (final MapEntry(:key, value: row) in updates.entries) {
        final columns = await _columns(txn, key.$1);
        await txn.update(key.$1, _only(columns, _withNewReferences(key.$1, row)), where: 'id = ?', whereArgs: [key.$2]);
        _operations.add(SyncOperation(key.$1, 'update', key.$2, key.$2, row: row));
      }

      await _removeOrphans(txn);

      final batch = txn.batch();
      for (final op in _operations.where((op) => op.isPushed)) {
        batch.insert('editLog', {'affectedTable': op.table, 'affectedId': op.newId, 'type': op.type, 'sharedBatchId': batchId});
      }
      await batch.commit(noResult: true);
    });
    return SyncPlan(batchId, snapshot.log, _operations);
  }

  /// Options and rules of a deleted category go with it, also when an older
  /// version deleted it, which does not know them.
  Future<void> _removeOrphans(Transaction txn) async {
    if ((await txn.query('categories', limit: 1)).isEmpty) return;
    for (final table in addedTables) {
      const condition = 'categoryId NOT IN (SELECT id FROM categories)';
      for (final row in await txn.query(table, columns: ['id'], where: condition)) {
        final id = row['id'] as int;
        await txn.delete(table, where: 'id = ?', whereArgs: [id]);
        touched.add((table, id));
        _operations.add(SyncOperation(table, 'delete', id, id));
      }
    }
  }

  final Map<String, Set<String>> _columnCache = {};
  Future<Set<String>> _columns(DatabaseExecutor txn, String table) async =>
      _columnCache[table] ??= await LocalSyncStore.columnsOf(txn, table);

  Row _withNewReferences(String table, Row row) {
    final result = {...row};
    for (final MapEntry(key: column, value: parent) in (syncedReferences[table] ?? const <String, String>{}).entries) {
      result[column] = _idMap[parent]?[result[column]] ?? result[column];
    }
    return result;
  }

  Future<void> _insertRows(Transaction txn, Database local, String table, List<Row> rows) async {
    if (rows.isEmpty) return;
    rows.sort((a, b) => (a['id'] as int).compareTo(b['id'] as int));
    final map = _idMap[table] = {};
    final columns = await _columns(txn, table);
    final sameIds = await LocalSyncStore.readRows(txn, table, rows.map((r) => r['id'] as int));
    int next = [await _maxUsedId(txn, table), logged.maxIds[table] ?? 0].reduce(max) + 1;

    final added = <Row>[];
    final claimed = <int>{};
    final assigned = <int>{};
    for (final row in rows) {
      final id = row['id'] as int;
      final candidate = _withNewReferences(table, row);
      // Already transferred (e.g. the upload succeeded without confirmation).
      final same = sameIds[id];
      final alreadySent = same != null && sameContent(_only(columns, candidate), same);
      int? target = alreadySent ? id : null;
      target ??= await _findCounterpart(txn, local, table, candidate, claimed);
      if (target != null) {
        claimed.add(target);
        if (target != id) map[id] = target;
        if (lastWriteWins.contains(table) && !alreadySent) {
          await txn.update(table, {..._only(columns, candidate), 'id': target}, where: 'id = ?', whereArgs: [target]);
          _operations.add(SyncOperation(table, 'insert', id, target, row: row, replacesRemote: true));
          continue;
        }
        touched.add((table, target));
        _operations.add(SyncOperation(table, 'insert', id, target, row: row, merged: true));
        continue;
      }
      // An id the shared file has never seen is kept: another device may hold
      // the same row, if its original upload was overwritten.
      final isFree = same == null && !logged.keys.contains((table, id)) && !assigned.contains(id);
      final newId = isFree ? id : next;
      assigned.add(newId);
      next = max(next, newId + 1);
      if (newId != id) map[id] = newId;
      added.add(row);
      _operations.add(SyncOperation(table, 'insert', id, newId, row: row));
    }

    // Only now all ids are known, also for references within the table.
    final batch = txn.batch();
    for (final row in added) {
      batch.insert(table, {..._only(columns, _withNewReferences(table, row)), 'id': map[row['id']] ?? row['id']});
    }
    await batch.commit(noResult: true);
  }

  static Future<int> _maxUsedId(Transaction txn, String table) async {
    final used = (await txn.rawQuery('SELECT MAX(id) AS maxId FROM $table')).first['maxId'] as int? ?? 0;
    final sequence = await txn.query('sqlite_sequence', where: 'name = ?', whereArgs: [table]);
    return sequence.isEmpty ? used : max(used, sequence.first['seq'] as int);
  }

  /// Finds the row another device already created for the same purpose.
  Future<int?> _findCounterpart(Transaction txn, Database local, String table, Row row, Set<int> claimed) async {
    final List<Map<String, Object?>> found;
    if (naturalKeys.containsKey(table)) {
      final key = naturalKeys[table]!;
      found = await txn.query(table, columns: ['id'], where: key.map((c) => '$c = ?').join(' AND '), whereArgs: [for (final c in key) row[c]], orderBy: 'id');
    } else if (table == 'expenses' && row['auto'] == 1 && (row['autoId'] as int? ?? -1) > 0) {
      // A recurring expense both devices booked on their own. If this device
      // knows the other one, the new booking was made on purpose.
      found = [
        for (final e in await txn.query(
          table,
          columns: ['id'],
          where: 'auto = 1 AND autoId = ? AND date = ? AND accountId = ?',
          whereArgs: [row['autoId'], row['date'], row['accountId']],
          orderBy: 'id',
        ))
          if (!await _isKnownLocally(local, table, e['id'] as int)) e,
      ];
    } else if (table == 'expenses' && row['autoId'] == settlementId) {
      // Both devices settled the same credit card. Several cards may be settled
      // on one day, so the most similar entry comes first.
      found = await txn.query(
        table,
        columns: ['id'],
        where: 'autoId = ? AND date = ? AND accountId = ? AND categoryId = ?',
        whereArgs: [settlementId, row['date'], row['accountId'], row['categoryId']],
        orderBy: "description = '${(row['description'] as String? ?? '').replaceAll("'", "''")}' DESC, ABS(amount - ${(row['amount'] as num?)?.toDouble() ?? 0.0}), id",
      );
    } else {
      return null;
    }
    for (final e in found) {
      if (!claimed.contains(e['id'])) return e['id'] as int;
    }
    return null;
  }

  Future<bool> _isKnownLocally(Database local, String table, int id) async {
    final isOwnNewRow = snapshot.log.any((e) => e['affectedTable'] == table && e['affectedId'] == id && e['type'] == 'insert');
    if (isOwnNewRow) return false;
    return (await local.query(table, columns: ['id'], where: 'id = ?', whereArgs: [id])).isNotEmpty;
  }
}
