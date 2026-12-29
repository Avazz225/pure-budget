import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:jne_household_app/shared_database/sync_tables.dart';
import 'package:sqflite/sqflite.dart';

/// One change that is transferred to the shared file.
class SyncOperation {
  final String table;
  final String type;
  final int oldId;
  final int newId;

  /// The local row the change was based on (inserts and updates).
  final Row? row;

  /// The row already existed remotely; the local duplicate is replaced by it.
  final bool merged;

  /// The remote row [newId] existed and now has the content of the local one.
  final bool replacesRemote;

  const SyncOperation(this.table, this.type, this.oldId, this.newId, {this.row, this.merged = false, this.replacesRemote = false});

  /// Whether the change was written to the shared file.
  bool get isPushed => !merged;

  factory SyncOperation.fromJson(Map<String, dynamic> json) => SyncOperation(
    json['table'], json['type'], json['oldId'], json['newId'], row: json['row'], merged: json['merged'] ?? false, replacesRemote: json['replaces'] ?? false,
  );

  Map<String, dynamic> toJson({bool withRow = true}) => {
    'table': table,
    'type': type,
    'oldId': oldId,
    'newId': newId,
    if (withRow && row != null) 'row': row,
    if (merged) 'merged': true,
    if (replacesRemote) 'replaces': true,
  };
}

/// Everything that has to happen locally once the upload succeeded.
class SyncPlan {
  final int batchId;

  /// The editLog entries covered by this plan. Their ids alone are not enough:
  /// SQLite gives the id of a removed entry to the next one.
  final List<Row> consumed;
  final List<SyncOperation> operations;

  const SyncPlan(this.batchId, this.consumed, this.operations);

  bool get hasPushes => operations.any((op) => op.isPushed);

  factory SyncPlan.fromJson(Map<String, dynamic> json) => SyncPlan(
    json['batchId'],
    (json['consumed'] as List).cast<Row>(),
    (json['operations'] as List).map((op) => SyncOperation.fromJson(op)).toList(),
  );

  Map<String, dynamic> toJson({bool withRows = true}) => {
    'batchId': batchId,
    'consumed': withRows ? consumed : const [],
    'operations': [for (final op in operations) if (withRows || op.isPushed) op.toJson(withRow: withRows)],
  };
}

/// Changes of other devices.
class RemoteChanges {
  final Map<RowKey, Row> rows;
  final Set<RowKey> deleted;
  const RemoteChanges(this.rows, this.deleted);
  static const none = RemoteChanges({}, {});
}

/// A consistent view of the local changes that still have to be transferred.
class LocalSnapshot {
  final List<Row> log;
  final Map<RowKey, Row> rows;
  final Map<String, int> maxIds;
  const LocalSnapshot(this.log, this.rows, this.maxIds);
}

/// Local side of the synchronization: change log, journal and the single
/// transaction that applies the result of a sync.
///
/// The bookkeeping tables are local only and independent of the schema version.
class LocalSyncStore {
  static const _pending = 'pending';
  static const _committed = 'committed';
  static const _journalAge = Duration(days: 30);
  // Far outside of every real id, used while ids are being exchanged.
  static const _parkingOffset = 1000000000000;
  // Marks a position in the change log; belongs to no change.
  static const _markerBatchId = -2;

  final Database db;
  LocalSyncStore(this.db);

  static Future<void> _ensureTables(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS syncState (name TEXT PRIMARY KEY, value TEXT)');
    await db.execute('CREATE TABLE IF NOT EXISTS syncJournal (batchId INTEGER PRIMARY KEY, state TEXT, data TEXT)');
    await db.execute('CREATE TABLE IF NOT EXISTS syncIdMap (tableName TEXT, oldId INTEGER, newId INTEGER, PRIMARY KEY (tableName, oldId))');
  }

  /// Prepares the bookkeeping for [url]; it is worthless for any other file.
  Future<void> prepare(String url) => db.transaction((txn) async {
    await _ensureTables(txn);
    if (await _state(txn, 'url') != url) await _reset(txn, url);
  });

  static Future<void> _reset(DatabaseExecutor txn, String url) async {
    await txn.delete('syncState');
    await txn.delete('syncJournal');
    await _setState(txn, 'url', url);
  }

  static Future<String?> _state(DatabaseExecutor db, String name) async {
    final rows = await db.query('syncState', where: 'name = ?', whereArgs: [name]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  static Future<void> _setState(DatabaseExecutor db, String name, String value) =>
      db.insert('syncState', {'name': name, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<String?> get cursor => _state(db, 'cursor');

  Future<bool> hasPendingChanges() async =>
      (await db.query('editLog', where: 'sharedBatchId = -1', limit: 1)).isNotEmpty;

  File get _backupFile => File('${db.path}.before_sync.bak');

  /// Copies the database file next to the original, replacing an older copy.
  Future<File?> backup() async {
    if (db.path == inMemoryDatabasePath) return null;
    return (await _copyTo('${_backupFile.path}.tmp')).rename(_backupFile.path);
  }

  Future<File> _copyTo(String path) async {
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    // No other write can run while the transaction is open.
    return db.transaction((_) => File(db.path).copy(path));
  }

  /// When the copy made by [backup] was written, null without one.
  Future<DateTime?> get backupDate async {
    if (db.path == inMemoryDatabasePath || !await _backupFile.exists()) return null;
    return _backupFile.lastModified();
  }

  /// Brings back the data from before the first comparison. The current data
  /// becomes the new copy, so this can be undone the same way. Throws if the
  /// copy is unusable, in which case nothing has changed.
  ///
  /// Settings are kept. The device must not be connected any more, the next
  /// sync would remove the same rows again.
  Future<void> restoreBackup() async {
    // Opening a missing file would create an empty one.
    if (await backupDate == null) throw const FormatException('There is no copy');
    final tables = [...syncedTables, ...localReferences.keys];
    final data = <String, List<Row>>{};
    final source = await openDatabase(_backupFile.path, singleInstance: false);
    try {
      final check = await source.rawQuery('PRAGMA quick_check');
      if (check.length != 1 || check.first.values.first != 'ok') throw const FormatException('Damaged copy');
      for (final table in await tablesOf(source, tables)) {
        data[table] = await source.query(table);
      }
    } finally {
      await source.close();
    }
    for (final table in ['bankaccounts', 'categories', 'expenses']) {
      if (data[table] == null) throw FormatException('The copy has no $table');
    }
    if (data['bankaccounts']!.isEmpty) throw const FormatException('The copy has no bank accounts');

    final previous = await _copyTo('${_backupFile.path}.tmp');
    try {
      await db.transaction((txn) async {
        await _ensureTables(txn);
        await _replaceRows(txn, await tablesOf(txn, tables), data);
        await txn.delete('editLog');
        await txn.delete('syncState');
        await txn.delete('syncJournal');
      });
    } catch (_) {
      await previous.delete();
      rethrow;
    }
    await previous.rename(_backupFile.path);
  }

  static Iterable<List<T>> _chunks<T>(List<T> values, [int size = 400]) sync* {
    for (int i = 0; i < values.length; i += size) {
      yield values.sublist(i, min(i + size, values.length));
    }
  }

  static Future<Map<int, Row>> readRows(DatabaseExecutor db, String table, [Iterable<int>? ids]) async {
    final result = <int, Row>{};
    if (ids == null) {
      for (final row in await db.query(table)) {
        result[row['id'] as int] = row;
      }
    } else {
      for (final chunk in _chunks(ids.toSet().toList())) {
        for (final row in await db.query(table, where: 'id IN (${chunk.join(',')})')) {
          result[row['id'] as int] = row;
        }
      }
    }
    return result;
  }

  static Future<Set<String>> columnsOf(DatabaseExecutor db, String table) async =>
      (await db.rawQuery('PRAGMA table_info($table)')).map((c) => c['name'] as String).toSet();

  static Future<Map<RowKey, Set<String>>> _pendingTypes(DatabaseExecutor db) async {
    final result = <RowKey, Set<String>>{};
    for (final entry in await db.query('editLog', where: 'sharedBatchId = -1')) {
      result.putIfAbsent((entry['affectedTable'] as String, entry['affectedId'] as int), () => {}).add(entry['type'] as String);
    }
    return result;
  }

  static Future<void> _setPending(DatabaseExecutor txn, String table, int id, String type) async {
    await txn.delete('editLog', where: 'sharedBatchId = -1 AND affectedTable = ? AND affectedId = ?', whereArgs: [table, id]);
    await txn.insert('editLog', {'affectedTable': table, 'affectedId': id, 'type': type, 'sharedBatchId': -1});
  }

  /// The synchronized tables this device has. The newer ones may be missing.
  static Future<List<String>> tablesOf(DatabaseExecutor db, [Iterable<String> candidates = syncedTables]) async {
    final existing = (await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'")).map((row) => row['name']).toSet();
    return candidates.where(existing.contains).toList();
  }

  Future<LocalSnapshot> snapshot() => db.transaction((txn) async {
    final log = await txn.query('editLog', where: 'sharedBatchId = -1', orderBy: 'id');
    if (log.isNotEmpty) {
      // SQLite uses the highest id again once its entry is removed. The marker
      // prevents that, so entries added from now on can be told apart.
      final last = await txn.query('editLog', columns: ['sharedBatchId'], orderBy: 'id DESC', limit: 1);
      if (last.first['sharedBatchId'] != _markerBatchId) {
        await txn.insert('editLog', {'affectedTable': '', 'affectedId': 0, 'type': 'marker', 'sharedBatchId': _markerBatchId});
      }
    }
    final rows = <RowKey, Row>{};
    final maxIds = <String, int>{};
    for (final table in await tablesOf(txn)) {
      final ids = log.where((e) => e['affectedTable'] == table).map((e) => e['affectedId'] as int);
      for (final row in (await readRows(txn, table, ids)).entries) {
        rows[(table, row.key)] = row.value;
      }
      maxIds[table] = await _maxId(txn, table);
    }
    return LocalSnapshot(log, rows, maxIds);
  });

  static Future<int> _maxId(DatabaseExecutor db, String table) async =>
      (await db.rawQuery('SELECT MAX(id) AS maxId FROM $table')).first['maxId'] as int? ?? 0;

  // ── Recovery ──────────────────────────────────────────────────────────────

  /// Compares the whole batch: another device could have used the same id.
  static Future<bool> _isInRemoteLog(Database remote, SyncPlan plan) async {
    final found = (await remote.query('editLog', where: 'sharedBatchId = ?', whereArgs: [plan.batchId]))
        .map((e) => (e['affectedTable'], e['affectedId'], e['type'])).toSet();
    final expected = plan.operations.where((op) => op.isPushed).map((op) => (op.table, op.newId, op.type)).toSet();
    return found.isNotEmpty && found.length == expected.length && found.containsAll(expected);
  }

  /// Finishes a sync whose upload arrived although this was never confirmed.
  Future<void> recoverInterrupted(Database remote) async {
    for (final row in await db.query('syncJournal', where: 'state = ?', whereArgs: [_pending], orderBy: 'batchId DESC')) {
      final plan = SyncPlan.fromJson(jsonDecode(row['data'] as String));
      if (await _isInRemoteLog(remote, plan)) {
        await apply(plan);
        return;
      }
    }
  }

  /// Queues changes again which were part of a finished upload but are missing
  /// from the shared file, because another device overwrote it.
  Future<int> requeueLostBatches(Database remote) async {
    int requeued = 0;
    for (final row in await db.query('syncJournal', where: 'state = ?', whereArgs: [_committed], orderBy: 'batchId')) {
      final plan = SyncPlan.fromJson(jsonDecode(row['data'] as String));
      final lost = <SyncOperation>[];
      final present = (await remote.query('editLog', where: 'sharedBatchId = ?', whereArgs: [plan.batchId]))
          .map((e) => (e['affectedTable'], e['affectedId'])).toSet();
      for (final op in plan.operations) {
        if (!present.contains((op.table, op.newId))) lost.add(op);
      }
      if (lost.isEmpty) continue;
      requeued += lost.length;

      await db.transaction((txn) async {
        final tables = await tablesOf(txn);
        for (final op in lost) {
          if (!tables.contains(op.table)) continue;
          final exists = (await readRows(txn, op.table, [op.newId])).isNotEmpty;
          final pending = (await _pendingTypes(txn))[(op.table, op.newId)];
          if (op.type == 'delete') {
            if (!exists && pending == null) await _setPending(txn, op.table, op.newId, 'delete');
          } else if (op.type == 'insert') {
            if (exists) {
              await _setPending(txn, op.table, op.newId, 'insert');
            } else {
              await txn.delete('editLog', where: 'sharedBatchId = -1 AND affectedTable = ? AND affectedId = ?', whereArgs: [op.table, op.newId]);
            }
          } else if (exists && pending == null) {
            await _setPending(txn, op.table, op.newId, 'update');
          }
        }
        await txn.delete('syncJournal', where: 'batchId = ?', whereArgs: [plan.batchId]);
      });
    }
    return requeued;
  }

  /// Queues rows the shared file has never seen. Earlier versions could lose
  /// the log entry of a change, so they exist on this device only.
  Future<int> queueUnknownRows(Set<RowKey> knownRemotely) => db.transaction((txn) async {
    final pending = await _pendingTypes(txn);
    int queued = 0;
    for (final table in await tablesOf(txn)) {
      final batch = txn.batch();
      for (final row in await txn.query(table, columns: ['id'], where: 'id >= 0')) {
        final key = (table, row['id'] as int);
        if (knownRemotely.contains(key) || (pending[key]?.contains('insert') ?? false)) continue;
        batch.insert('editLog', {'affectedTable': table, 'affectedId': key.$2, 'type': 'insert', 'sharedBatchId': -1});
        queued++;
      }
      await batch.commit(noResult: true);
    }
    return queued;
  });

  // ── Journal ───────────────────────────────────────────────────────────────

  /// Remembers the plan before the upload, in case its result stays unknown.
  Future<void> rememberPending(SyncPlan plan) => db.insert(
    'syncJournal',
    {'batchId': plan.batchId, 'state': _pending, 'data': jsonEncode(plan.toJson())},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  Future<int> get lastBatchId async =>
      (await db.rawQuery('SELECT MAX(batchId) AS batchId FROM syncJournal')).first['batchId'] as int? ?? -1;

  // ── Applying a result ─────────────────────────────────────────────────────

  /// Applies an uploaded [plan] and the [changes] of other devices. Runs in one
  /// transaction and respects everything the user changed in the meantime.
  ///
  /// Returns the ids that changed: table -> old id -> new id.
  Future<Map<String, Map<int, int>>> apply(
    SyncPlan plan, {
    RemoteChanges changes = RemoteChanges.none,
    Map<String, int>? knownMaxIds,
    String? cursor,
  }) => db.transaction((txn) async {
    final idMap = <String, Map<int, int>>{};
    // Local ids whose row is gone while references to it still have to follow.
    final replaced = <RowKey>{};
    // Ids given to rows of this device in the shared file.
    final assignedIds = <RowKey>{};
    final requeue = <(String, int, String)>[];
    // Rows created after the snapshot with the id of a removed one.
    final reused = <RowKey>{};
    final tables = await tablesOf(txn);

    // 1. Changes covered by the plan are done, unless the row changed again.
    final consumed = txn.batch();
    for (final entry in plan.consumed) {
      consumed.delete(
        'editLog',
        where: 'id = ? AND sharedBatchId = -1 AND affectedTable = ? AND affectedId = ? AND type = ?',
        whereArgs: [entry['id'], entry['affectedTable'], entry['affectedId'], entry['type']],
      );
    }
    await consumed.commit(noResult: true);
    final newInserts = {
      for (final e in await txn.query('editLog', where: "sharedBatchId = -1 AND type = 'insert'"))
        (e['affectedTable'] as String, e['affectedId'] as int),
    };
    final current = <String, Map<int, Row>>{};
    for (final table in tables) {
      final ids = plan.operations.where((op) => op.table == table && op.type != 'delete').map((op) => op.oldId);
      current[table] = await readRows(txn, table, ids);
    }
    for (final op in plan.operations) {
      if (op.type == 'delete' || !tables.contains(op.table)) continue;
      final row = current[op.table]![op.oldId];
      if (op.replacesRemote && op.oldId != op.newId) {
        await txn.delete(op.table, where: 'id = ?', whereArgs: [op.newId]);
      }
      await txn.delete('editLog', where: 'sharedBatchId = -1 AND affectedTable = ? AND affectedId = ?', whereArgs: [op.table, op.oldId]);
      final isDuplicate = op.merged && op.oldId != op.newId;
      if (!isDuplicate) assignedIds.add((op.table, op.newId));
      if (row != null && newInserts.contains((op.table, op.oldId))) {
        reused.add((op.table, op.oldId));
        if (op.isPushed) requeue.add((op.table, op.newId, 'delete'));
        continue;
      }
      if (row == null) {
        if (op.isPushed) requeue.add((op.table, op.newId, 'delete'));
        if (op.oldId != op.newId) replaced.add((op.table, op.oldId));
      } else if (isDuplicate) {
        replaced.add((op.table, op.oldId));
      } else if (!sameContent(row, op.row!)) {
        requeue.add((op.table, op.newId, 'update'));
      }
      if (op.oldId != op.newId) idMap.putIfAbsent(op.table, () => {})[op.oldId] = op.newId;
    }
    for (final key in replaced) {
      // The remote row takes the place of a duplicate in step 4.
      await txn.delete(key.$1, where: 'id = ?', whereArgs: [key.$2]);
    }

    // 2. Move rows out of the way that were created locally since the snapshot
    //    and use an id which now belongs to a row of the shared database.
    final pendingBefore = await _pendingTypes(txn);
    for (final table in tables) {
      final moves = idMap.putIfAbsent(table, () => {});
      final assigned = {for (final id in moves.values) if (assignedIds.contains((table, id))) id};
      final incoming = {for (final key in changes.rows.keys) if (key.$1 == table) key.$2};
      final added = {for (final key in reused) if (key.$1 == table) key.$2};
      if (assigned.isEmpty && incoming.isEmpty && added.isEmpty) continue;
      final maxId = await _maxId(txn, table);
      int next = [maxId, ...assigned, ...incoming, ...moves.values].reduce(max) + 1;
      final ownIds = {for (final op in plan.operations) if (op.table == table && op.type != 'delete') op.oldId};
      final occupied = (await txn.query(table, columns: ['id'])).map((r) => r['id'] as int).toSet();
      for (final id in added) {
        requeue.add((table, next, 'insert'));
        moves[id] = next++;
      }
      for (final id in {...assigned, ...incoming}) {
        if (id < 0 || !occupied.contains(id) || ownIds.contains(id)) continue;
        final isNew = (pendingBefore[(table, id)]?.contains('insert') ?? false) ||
            (knownMaxIds != null && id > (knownMaxIds[table] ?? id));
        if (!assigned.contains(id) && !isNew) continue;
        await txn.delete('editLog', where: 'sharedBatchId = -1 AND affectedTable = ? AND affectedId = ?', whereArgs: [table, id]);
        requeue.add((table, next, 'insert'));
        moves[id] = next++;
      }
    }

    // 3. Exchange the ids and every reference to them.
    idMap.removeWhere((_, moves) => moves.isEmpty);
    await _exchangeIds(txn, idMap);
    for (final (table, id, type) in requeue) {
      await _setPending(txn, table, id, type);
    }

    // 4. Take over the changes of the other devices. A row with a local change
    //    keeps it; that change is transferred with the next sync.
    final pending = await _pendingTypes(txn);
    for (final table in tables) {
      final incoming = {
        for (final e in changes.rows.entries)
          if (e.key.$1 == table && !pending.containsKey(e.key)) e.key.$2: e.value,
      };
      if (incoming.isEmpty) continue;
      final columns = await columnsOf(txn, table);
      final local = await readRows(txn, table, incoming.keys);
      final batch = txn.batch();
      for (final entry in incoming.entries) {
        final values = {for (final e in entry.value.entries) if (columns.contains(e.key)) e.key: e.value};
        final existing = local[entry.key];
        if (existing == null) {
          batch.insert(table, values);
        } else if (!sameContent(values, existing)) {
          batch.update(table, values, where: 'id = ?', whereArgs: [entry.key]);
        }
      }
      await batch.commit(noResult: true);
    }
    final deletions = txn.batch();
    for (final key in changes.deleted) {
      if (key.$2 < 0 || pending.containsKey(key) || !tables.contains(key.$1)) continue;
      deletions.delete(key.$1, where: 'id = ?', whereArgs: [key.$2]);
    }
    await deletions.commit(noResult: true);

    // 5. Bookkeeping
    await txn.delete('editLog', where: 'sharedBatchId <> -1');
    if (plan.hasPushes) {
      await txn.delete('syncJournal', where: 'state = ?', whereArgs: [_pending]);
      await txn.insert(
        'syncJournal',
        {'batchId': plan.batchId, 'state': _committed, 'data': jsonEncode(plan.toJson(withRows: false))},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final oldest = DateTime.now().subtract(_journalAge).millisecondsSinceEpoch;
      await txn.delete('syncJournal', where: 'batchId < ? AND batchId <> ?', whereArgs: [oldest, plan.batchId]);
    }
    if (cursor != null) await _setState(txn, 'cursor', cursor);
    return idMap;
  });

  static Future<void> _exchangeIds(Transaction txn, Map<String, Map<int, int>> idMap) async {
    if (idMap.isEmpty) return;
    final tables = await tablesOf(txn, [...syncedTables, ...localReferences.keys]);
    await txn.delete('syncIdMap');
    final batch = txn.batch();
    for (final table in idMap.entries) {
      for (final move in table.value.entries) {
        batch.insert('syncIdMap', {'tableName': table.key, 'oldId': move.key, 'newId': move.value});
      }
    }
    await batch.commit(noResult: true);

    for (final table in idMap.keys) {
      const mapped = "SELECT oldId FROM syncIdMap WHERE tableName = ?";
      await txn.rawUpdate('UPDATE $table SET id = -$_parkingOffset - id WHERE id IN ($mapped)', [table]);
      await txn.rawUpdate(
        'UPDATE $table SET id = (SELECT newId FROM syncIdMap WHERE tableName = ? AND oldId = -$_parkingOffset - $table.id) WHERE id <= -$_parkingOffset',
        [table],
      );
    }
    for (final MapEntry(key: table, value: references) in {...syncedReferences, ...localReferences}.entries) {
      for (final MapEntry(key: column, value: parent) in references.entries) {
        if (!idMap.containsKey(parent) || !tables.contains(table)) continue;
        await txn.rawUpdate(
          'UPDATE $table SET $column = (SELECT newId FROM syncIdMap WHERE tableName = ? AND oldId = $table.$column) '
          'WHERE $column IN (SELECT oldId FROM syncIdMap WHERE tableName = ?)',
          [parent, parent],
        );
      }
    }
    await txn.delete('syncIdMap');
  }

  // ── First connection ──────────────────────────────────────────────────────

  /// Reads all data for a new shared database. The change log is only needed
  /// for changes made from now on, so it starts empty.
  Future<Map<String, List<Row>>> startFresh(String url) => db.transaction((txn) async {
    await _ensureTables(txn);
    await _reset(txn, url);
    await txn.delete('editLog');
    return {for (final table in await tablesOf(txn)) table: await txn.query(table)};
  });

  /// Rows with a negative id are only added where [data] lacks them.
  static Future<void> _replaceRows(Transaction txn, List<String> tables, Map<String, List<Row>> data) async {
    for (final table in tables) {
      final sentinels = await txn.query(table, where: 'id < 0');
      final columns = await columnsOf(txn, table);
      final batch = txn.batch()..delete(table);
      for (final row in data[table] ?? const <Row>[]) {
        batch.insert(table, {for (final e in row.entries) if (columns.contains(e.key)) e.key: e.value});
      }
      for (final row in sentinels) {
        batch.insert(table, row, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await batch.commit(noResult: true);
    }
  }

  Future<void> markReconciled(String cursor) => _setState(db, 'cursor', cursor);

  /// Replaces all synchronized data in one transaction.
  Future<void> replaceAll(String url, String cursor, Map<String, List<Row>> data) => db.transaction((txn) async {
    await _ensureTables(txn);
    await _replaceRows(txn, await tablesOf(txn), data);
    // They refer to rows that have just been replaced.
    for (final table in await tablesOf(txn, localReferences.keys)) {
      await txn.delete(table);
    }
    await txn.delete('editLog');
    await _reset(txn, url);
    await _setState(txn, 'cursor', cursor);
  });
}
