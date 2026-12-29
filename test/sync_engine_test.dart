import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/services/remote/auth.dart' as auth;
import 'package:jne_household_app/shared_database/encryption_handler.dart';
import 'package:jne_household_app/shared_database/remote_database_file.dart';
import 'package:jne_household_app/shared_database/shared_database.dart';
import 'package:jne_household_app/shared_database/storage_backend.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/sync_environment.dart';

void main() {
  late SyncEnvironment env;
  setUp(() async => env = await SyncEnvironment.create());

  group('Connecting', () {
    test('a new shared database contains every row once and needs one upload', () async {
      final a = await env.device("a");
      await a.addExpense("first");
      await a.insert('creditCardRefills', {'accountId': 1, 'creditAccountId': 2, 'amount': 5.0});
      expect(await a.connect(), isTrue);
      expect(await a.sync(), isTrue);
      expect(env.backend.uploads, 1);
      await env.expectConverged([a]);
      final logged = await env.withRemote((db) => db.rawQuery('SELECT COUNT(*) AS n FROM editLog GROUP BY affectedTable, affectedId'));
      expect(logged.every((row) => row['n'] == 1), isTrue);
    });

    test('joining replaces the local data and keeps a copy of it', () async {
      final a = await env.device("a");
      final b = await env.device("b");
      await a.addExpense("shared");
      await b.addExpense("private");
      await a.connect();
      expect(await b.connect(), isTrue);
      expect(await b.expenses, ["shared"]);
      await env.expectConverged([a, b]);
      expect(File("${b.db.path}.before_sync.bak").existsSync(), isTrue);
      expect(Directory(env.dir.path).listSync().where((f) => f.path.contains("b.db.before_sync")), hasLength(1));
    });

    test('a failed join leaves the local data untouched', () async {
      final a = await env.device("a");
      final b = await env.device("b");
      await b.addExpense("private");
      await a.connect();
      final before = await b.content;
      final intact = env.backend.content!;
      final key = await EncryptionHelper.loadKey();

      env.backend.failUploads = true;
      expect(await b.connect(), isFalse);
      env.backend.failUploads = false;
      env.backend.error = const SocketException("offline");
      expect(await b.connect(), isFalse);
      env.backend.error = null;
      env.backend.content = Uint8List.sublistView(intact, 0, 1600);
      expect(await b.connect(), isFalse);
      env.backend.content = intact;
      await EncryptionHelper.saveKey(EncryptionHelper.createKey());
      expect(await b.connect(), isFalse);
      expect(await b.content, before);
      expect(await b.sync(), isFalse);
      expect(await b.content, before);

      await EncryptionHelper.saveKey(key);
      expect(await b.connect(), isTrue);
      expect(await b.expenses, isEmpty);
    });

    test('an unknown state of the storage creates neither a file nor a key', () async {
      final a = await env.device("a");
      await EncryptionHelper.saveKey("previous");
      env.backend.error = const StorageStatusException(503);
      expect(await a.connect(), isFalse);
      expect(await (await a.shared).initSharedDatabase(remotePath, false), isFalse);
      expect(env.backend.content, isNull);
      expect(await EncryptionHelper.loadKey(), "previous");
      expect(await EncryptionHelper.loadPendingKey(), isEmpty);
    });

    test('a failed creation keeps the previous key', () async {
      final a = await env.device("a");
      await EncryptionHelper.saveKey("previous");
      env.backend.failUploads = true;
      expect(await a.connect(), isFalse);
      expect(await EncryptionHelper.loadKey(), "previous");
      env.backend.failUploads = false;
      expect(await a.connect(), isTrue);
      expect(await EncryptionHelper.loadKey(), isNot("previous"));
      expect(await EncryptionHelper.loadPendingKey(), isEmpty);
    });

    test('a creation without confirmation can be continued', () async {
      final a = await env.device("a");
      await a.addExpense("mine");
      env.backend.loseConfirmation = true;
      expect(await a.connect(), isFalse);
      env.backend.loseConfirmation = false;
      expect(await a.connect(), isTrue);
      expect(await a.expenses, ["mine"]);
      await env.expectConverged([a]);
    });

    test('a blocked device is locked out and keeps its data', () async {
      final (a, b) = await env.pair();
      await b.addExpense("local");
      await (await a.shared).changeBlockStatus(remotePath, 1, "device-b");
      expect(await b.syncResult(), [false, false, true]);
      expect(await b.connect(), isFalse);
      expect(await b.expenses, ["local"]);
      final devices = await (await b.shared).getRegisteredDevices(remotePath);
      expect(devices.single['blocked'], 1);
      await (await a.shared).changeBlockStatus(remotePath, 0, "device-b");
      expect(await b.sync(), isTrue);
      await a.sync();
      expect(await a.expenses, ["local"]);
    });

    test('decrypted copies of an interrupted run are removed', () async {
      final a = await env.device("a");
      File("${env.temp.path}/temp_remote_db.sqlite").writeAsStringSync("old");
      File("${env.temp.path}/temp_remote_db_1_2.sqlite").writeAsStringSync("old");
      await a.connect();
      expect(env.leftoverFiles, isEmpty);
    });

    test('a new connection does not reuse the bookkeeping of the previous one', () async {
      final (a, b) = await env.pair();
      await a.addExpense("one");
      await a.sync();
      await b.sync();
      env.backend.content = null;
      expect(await b.connect(), isTrue);
      await b.addExpense("two");
      expect(await b.sync(), isTrue);
      expect(await a.connect(), isTrue);
      expect(await a.expenses, ["one", "two"]);
      await env.expectConverged([a, b]);
    });
  });

  group('Transfer', () {
    test('inserts, updates and deletions arrive', () async {
      final (a, b) = await env.pair();
      final id = await a.addExpense("one");
      await a.addExpense("two");
      await a.sync();
      await b.sync();
      expect(await b.expenses, ["one", "two"]);
      await b.update('expenses', id, {'description': "changed"});
      await b.sync();
      await a.sync();
      expect(await a.expenses, ["changed", "two"]);
      await a.delete('expenses', id);
      await a.sync();
      await b.sync();
      expect(await b.expenses, ["two"]);
      await env.expectConverged([a, b]);
    });

    test('a deletion wins over a simultaneous change', () async {
      final (a, b) = await env.pair();
      final id = await a.addExpense("one");
      await a.sync();
      await b.sync();
      await a.delete('expenses', id);
      await b.update('expenses', id, {'amount': 99.0});
      await a.sync();
      await b.sync();
      await a.sync();
      expect(await b.expenses, isEmpty);
      await env.expectConverged([a, b]);
    });

    test('both sides changed different rows', () async {
      final (a, b) = await env.pair();
      final one = await a.addExpense("one");
      final two = await a.addExpense("two");
      await a.sync();
      await b.sync();
      await a.update('expenses', one, {'description': "one a"});
      await b.update('expenses', two, {'description': "two b"});
      await a.sync();
      await b.sync();
      await a.sync();
      expect(await a.expenses, ["one a", "two b"]);
      await env.expectConverged([a, b]);
    });

    test('the unassigned rows are neither duplicated nor deleted', () async {
      final (a, b) = await env.pair();
      await b.update('bankaccounts', -1, {'balance': 42.0});
      await b.db.insert('editLog', {'affectedTable': 'categories', 'affectedId': -1, 'type': 'insert'});
      await b.db.insert('editLog', {'affectedTable': 'categories', 'affectedId': -1, 'type': 'delete'});
      await env.writeRemote((db) async {
        await db.delete('categories', where: 'id = -1');
        await db.insert('editLog', {'affectedTable': 'categories', 'affectedId': -1, 'type': 'delete', 'sharedBatchId': DateTime.now().millisecondsSinceEpoch});
      });
      expect(await a.sync(), isTrue);
      expect(await b.sync(), isTrue);
      expect(await a.sync(), isTrue);
      for (final device in [a, b]) {
        expect(await device.db.query('categories', where: 'id < 0'), hasLength(1));
        expect((await device.db.query('bankaccounts', where: 'id < 0')).single['balance'], 42.0);
      }
    });

    test('references follow when two devices used the same ids', () async {
      final (a, b) = await env.pair();
      for (final device in [a, b]) {
        final n = device.name;
        final category = await device.addCategory("cat $n");
        final bank = await device.addAccount("bank $n");
        final card = await device.addAccount("card $n", refillsFrom: bank);
        final auto = await device.insert('autoexpenses', {
          'amount': 1.0, 'accountId': bank, 'receiverAccountId': card, 'categoryId': category, 'description': "auto $n",
        });
        await device.insert('categoryBudgets', {'categoryId': category, 'accountId': bank, 'budget': 5.0, 'overrideBankAccount': card});
        await device.addExpense("exp $n", account: card, category: category, more: {'auto': 1, 'autoId': auto});
      }
      final oldCategory = await b.idOf('categories', 'name', "cat b");
      await a.sync();
      expect(await b.sync(), isTrue);
      final changes = (await b.shared).lastIdChanges;
      expect(changes['categories']![oldCategory], await b.idOf('categories', 'name', "cat b"));
      await a.sync();
      await env.expectConverged([a, b]);
      for (final device in [a, b]) {
        for (final n in ["a", "b"]) {
          final category = await device.idOf('categories', 'name', "cat $n");
          final bank = await device.idOf('bankaccounts', 'name', "bank $n");
          final card = await device.find('bankaccounts', 'name', "card $n");
          final auto = await device.find('autoexpenses', 'description', "auto $n");
          final expense = await device.find('expenses', 'description', "exp $n");
          expect(card['refillsFrom'], bank);
          expect([auto['accountId'], auto['receiverAccountId'], auto['categoryId']], [bank, card['id'], category]);
          expect([expense['accountId'], expense['categoryId'], expense['autoId']], [card['id'], category, auto['id']]);
          final budget = await device.find('categoryBudgets', 'categoryId', category);
          expect([budget['accountId'], budget['overrideBankAccount']], [bank, card['id']]);
        }
      }
    });

    test('an id is reused after a deletion', () async {
      final (a, b) = await env.pair();
      final id = await a.addExpense("old");
      await a.sync();
      await b.sync();
      await a.delete('expenses', id);
      expect(await a.addExpense("new"), id);
      await a.sync();
      await b.sync();
      expect(await b.expenses, ["new"]);
      await env.expectConverged([a, b]);
    });

    test('nothing is uploaded without a change', () async {
      final (a, b) = await env.pair();
      await a.sync();
      await b.sync();
      final uploads = env.backend.uploads;
      await a.sync();
      await b.sync();
      expect(env.backend.uploads, uploads);
    });

    test('a slow clock does not hide changes', () async {
      final (a, b) = await env.pair();
      final future = DateTime.now().add(const Duration(days: 400)).millisecondsSinceEpoch;
      await env.writeRemote((db) => db.insert('editLog', {'affectedTable': 'expenses', 'affectedId': 500, 'type': 'delete', 'sharedBatchId': future}));
      await b.sync();
      await a.addExpense("one");
      await a.sync();
      await b.sync();
      expect(await b.expenses, ["one"]);
      final newest = await env.withRemote((db) => db.query('editLog', orderBy: 'id DESC', limit: 1));
      expect(newest.single['sharedBatchId'], greaterThan(future));
    });

    test('content of future versions is tolerated and kept', () async {
      final (a, b) = await env.pair();
      final settings = await b.db.query('settings');
      await env.writeRemote((db) async {
        await db.execute("ALTER TABLE expenses ADD COLUMN mood TEXT DEFAULT 'fine'");
        await db.execute("CREATE TABLE moods (id INTEGER PRIMARY KEY)");
        final batchId = DateTime.now().millisecondsSinceEpoch;
        await db.insert('editLog', {'affectedTable': 'moods', 'affectedId': 1, 'type': 'insert', 'sharedBatchId': batchId});
        await db.insert('editLog', {'affectedTable': 'settings', 'affectedId': 1, 'type': 'delete', 'sharedBatchId': batchId});
        await db.execute("PRAGMA user_version = 10");
      });
      await a.addExpense("one");
      expect(await a.sync(), isTrue);
      expect(await b.sync(), isTrue);
      expect(await b.expenses, ["one"]);
      expect(await b.db.query('settings'), settings);
      await env.withRemote((db) async {
        expect(await db.getVersion(), 10);
        expect((await db.query('expenses')).single['mood'], 'fine');
      });
    });
  });

  group('New interval on two devices', () {
    Future<void> rollOver(Device device, int account, int category, int auto, {double balance = 10}) async {
      final interval = await device.insert('intervals', {'start': '2026-04-01 00:00:00', 'end': '2026-05-01 00:00:00', 'accountId': account});
      await device.insert('realizedBankaccounts', {'intervalId': interval, 'accountId': account, 'balance': balance, 'income': 1.0});
      await device.insert('realizedCategoryBudgets', {'intervalId': interval, 'accountId': account, 'categoryId': category, 'budget': 3.0});
      final expense = await device.addExpense("rent", account: account, category: category, more: {'auto': 1, 'autoId': auto, 'date': '2026-04-01 00:00:00'});
      await device.insert('realizedAutoexpenses', {'intervalId': interval, 'autoexpenseId': auto, 'expenseId': expense});
    }

    test('is stored once and keeps the history', () async {
      final a = await env.device("a");
      final account = await a.addAccount("bank");
      final category = await a.addCategory("home");
      final auto = await a.insert('autoexpenses', {'amount': 10.0, 'accountId': account, 'categoryId': category, 'description': 'rent'});
      for (final month in ['01', '02', '03']) {
        await a.insert('intervals', {'start': '2026-$month-01 00:00:00', 'end': 'x', 'accountId': account});
      }
      await a.connect();
      final b = await env.device("b");
      await b.connect();
      final before = (await a.db.query('intervals')).length;

      await a.addExpense("only a"); // shifts the ids of both devices
      await rollOver(a, account, category, auto);
      await rollOver(b, account, category, auto, balance: 12);
      await a.sync();
      await b.sync();
      await a.sync();

      await env.expectConverged([a, b]);
      for (final device in [a, b]) {
        expect(await device.db.query('intervals'), hasLength(before + 1));
        expect(await device.expenses, ["only a", "rent"]);
        final interval = await device.idOf('intervals', 'start', '2026-04-01 00:00:00');
        final realized = (await device.db.query('realizedAutoexpenses')).single;
        expect([realized['intervalId'], realized['expenseId']], [interval, await device.idOf('expenses', 'description', 'rent')]);
        expect((await device.db.query('realizedCategoryBudgets')).single['intervalId'], interval);
      }
    });

    test('a deliberate second booking stays', () async {
      final (a, b) = await env.pair();
      final auto = await a.insert('autoexpenses', {'amount': 10.0, 'description': 'rent'});
      await a.addExpense("rent", more: {'auto': 1, 'autoId': auto});
      await a.sync();
      await b.sync();
      await b.addExpense("rent", more: {'auto': 1, 'autoId': auto});
      await b.sync();
      await a.sync();
      expect(await a.expenses, ["rent", "rent"]);
      await env.expectConverged([a, b]);
    });
  });

  group('Interruptions', () {
    test('a failed upload loses nothing', () async {
      final (a, b) = await env.pair();
      await b.addExpense("from b");
      await b.sync();
      await a.addExpense("one");
      final before = await a.content;
      env.backend.failUploads = true;
      expect(await a.sync(), isFalse);
      expect(await a.content, before);
      expect(await (await a.shared).hasPendingChanges(), isTrue);
      env.backend.failUploads = false;
      expect(await a.sync(), isTrue);
      await b.sync();
      expect(await b.expenses, ["from b", "one"]);
      await env.expectConverged([a, b]);
    });

    test('an upload without confirmation is recognized', () async {
      final (a, b) = await env.pair();
      await a.addExpense("one");
      env.backend.loseConfirmation = true;
      expect(await a.sync(), isFalse);
      env.backend.loseConfirmation = false;
      await b.addExpense("two");
      await b.sync();
      final id = await a.idOf('expenses', 'description', "one");
      await a.update('expenses', id, {'amount': 77.0});
      expect(await a.sync(), isTrue);
      await b.sync();
      expect(await b.expenses, ["one", "two"]);
      expect((await b.find('expenses', 'description', "one"))['amount'], 77.0);
      await env.expectConverged([a, b]);
    });

    test('an unconfirmed insert that was deleted afterwards does not return', () async {
      final (a, b) = await env.pair();
      final id = await a.addExpense("one");
      env.backend.loseConfirmation = true;
      expect(await a.sync(), isFalse);
      env.backend.loseConfirmation = false;
      await a.delete('expenses', id);
      await a.sync();
      await b.sync();
      expect(await a.expenses, isEmpty);
      await env.expectConverged([a, b]);
    });

    test('a simultaneous upload is not overwritten', () async {
      final (a, b) = await env.pair();
      await a.addExpense("one");
      await b.addExpense("two");
      env.backend.beforeUpload = () => env.writeRemote((db) async {
        final id = await db.insert('expenses', {'description': "three", 'amount': 1.0});
        await db.insert('editLog', {'affectedTable': 'expenses', 'affectedId': id, 'type': 'insert', 'sharedBatchId': DateTime.now().millisecondsSinceEpoch});
      });
      expect(await a.sync(), isTrue);
      await b.sync();
      await a.sync();
      expect(await a.expenses, ["one", "three", "two"]);
      await env.expectConverged([a, b]);
    });

    test('changes overwritten by another device are sent again', () async {
      final (a, b) = await env.pair();
      final kept = await a.addExpense("kept");
      final gone = await a.addExpense("gone");
      await a.sync();
      await b.sync();
      final stale = env.backend.content!;
      await a.addExpense("one");
      await a.update('expenses', kept, {'amount': 55.0});
      await a.delete('expenses', gone);
      await a.sync();
      env.backend.content = stale;
      await b.addExpense("two");
      await b.sync();
      await a.sync();
      await b.sync();
      expect(await b.expenses, ["kept", "one", "two"]);
      expect((await b.find('expenses', 'description', "kept"))['amount'], 55.0);
      await env.expectConverged([a, b]);
    });

    test('changes made during a sync survive', () async {
      final (a, b) = await env.pair();
      final edited = await a.addExpense("edited");
      final deleted = await a.addExpense("deleted");
      await b.addExpense("x");
      await b.addExpense("y");
      await b.sync();
      env.backend.beforeUpload = () async {
        await a.update('expenses', edited, {'amount': 88.0});
        await a.delete('expenses', deleted);
        await a.addExpense("late");
      };
      expect(await a.sync(), isTrue);
      expect(await (await a.shared).hasPendingChanges(), isTrue);
      expect(await a.expenses, ["edited", "late", "x", "y"]);
      await a.sync();
      await b.sync();
      expect(await b.expenses, ["edited", "late", "x", "y"]);
      expect((await b.find('expenses', 'description', "edited"))['amount'], 88.0);
      await env.expectConverged([a, b]);
    });

    test('parallel operations run one after another', () async {
      final (a, b) = await env.pair();
      await a.addExpense("one");
      final shared = await a.shared;
      final results = await Future.wait([
        shared.syncWithRemote(remotePath),
        shared.updateRegisteredDeviceMetadata(remotePath, "device-b", {"customname": "Tablet"}),
        shared.syncWithRemote(remotePath),
      ]);
      expect((results[0] as List)[0], isTrue);
      expect(results[1], isTrue);
      await b.sync();
      expect(await b.expenses, ["one"]);
      final devices = await (await b.shared).getRegisteredDevices(remotePath);
      expect(devices.singleWhere((d) => d['id'] == "device-b")['deviceMetadata'], contains("Tablet"));
      await env.expectConverged([a, b]);
    });
  });

  group('Damaged files', () {
    Future<void> expectRefused(Future<void> Function() damage) async {
      final (a, _) = await env.pair();
      await a.addExpense("synced");
      await a.sync();
      await a.addExpense("pending");
      final before = await a.content;
      await damage();
      final uploads = env.backend.uploads;
      expect(await a.sync(), isFalse);
      expect(await a.content, before);
      expect(await (await a.shared).hasPendingChanges(), isTrue);
      expect(env.backend.uploads, uploads);
    }

    for (final table in ['editLog', 'bankaccounts']) {
      test('empty $table', () => expectRefused(() => env.writeRemote((db) => db.delete(table))));
    }
    test('missing table', () => expectRefused(() => env.writeRemote((db) => db.execute('DROP TABLE expenses'))));
    test('truncated file', () => expectRefused(() async => env.backend.content = Uint8List.sublistView(env.backend.content!, 0, 4112)));
    test('empty file', () => expectRefused(() async => env.backend.content = Uint8List(0)));
    test('missing file', () => expectRefused(() async => env.backend.content = null));
    test('damaged pages', () => expectRefused(() async {
      final key = await EncryptionHelper.loadKey();
      final bytes = await EncryptionHelper.decrypt(env.backend.content!, key);
      for (int i = 4096; i < 4096 * 4; i++) {
        bytes[i] = 0xAB;
      }
      env.backend.content = await EncryptionHelper.encrypt(bytes, key);
    }));

    test('rows the file does not know are kept and sent again', () async {
      final (a, b) = await env.pair();
      final id = await a.addExpense("lost");
      await a.addExpense("known");
      await a.sync();
      await b.sync();
      await env.writeRemote((db) async {
        await db.delete('expenses', where: 'id = ?', whereArgs: [id]);
        await db.delete('editLog', where: "affectedTable = 'expenses' AND affectedId = ?", whereArgs: [id]);
      });
      for (final device in [a, b]) {
        await device.db.delete('syncState'); // like the first run after the update
        await device.db.delete('syncJournal');
        expect(await device.sync(), isTrue);
      }
      expect(await a.expenses, ["known", "lost"]);
      expect(await b.expenses, ["known", "lost"]);
      await env.expectConverged([a, b]);
    });
  });

  group('Keys', () {
    test('a changed key locks out devices with the old one', () async {
      final (a, b) = await env.pair();
      await a.addExpense("one");
      final old = await EncryptionHelper.loadKey();
      expect(await a.sync(changeKey: true), isTrue);
      final current = await EncryptionHelper.loadKey();
      expect(current, isNot(old));
      await EncryptionHelper.saveKey(old);
      expect(await b.sync(), isFalse);
      final shared = await b.shared;
      expect(await shared.verifyKey(remotePath, old), KeyCheck.wrongKey);
      expect(await shared.verifyKey(remotePath, current), KeyCheck.valid);
      expect(await EncryptionHelper.loadKey(), old, reason: "a check stores nothing");
      env.backend.error = const SocketException("offline");
      expect(await shared.verifyKey(remotePath, current), KeyCheck.unreachable);
      env.backend.error = null;
      await EncryptionHelper.saveKey(current);
      expect(await b.sync(), isTrue);
      expect(await b.expenses, ["one"]);
    });

    test('a failed key change keeps the old key', () async {
      final (a, _) = await env.pair();
      final old = await EncryptionHelper.loadKey();
      env.backend.failUploads = true;
      expect(await a.sync(changeKey: true), isFalse);
      expect(await EncryptionHelper.loadKey(), old);
      env.backend.failUploads = false;
      expect(await a.sync(), isTrue);
    });

    test('a key change without confirmation is completed', () async {
      final (a, _) = await env.pair();
      final old = await EncryptionHelper.loadKey();
      env.backend.loseConfirmation = true;
      expect(await a.sync(changeKey: true), isFalse);
      expect(await EncryptionHelper.loadKey(), old);
      env.backend.loseConfirmation = false;
      expect(await a.sync(), isTrue);
      expect(await EncryptionHelper.loadKey(), isNot(old));
      expect(await EncryptionHelper.loadPendingKey(), isEmpty);
    });

    test('only complete keys are accepted', () {
      final key = EncryptionHelper.createKey();
      expect(EncryptionHelper.normalizeKey(" ${key.substring(0, 10)}\n${key.substring(10)} "), key);
      expect(EncryptionHelper.normalizeKey(key.substring(4)), isNull);
      expect(EncryptionHelper.normalizeKey("https://example.com"), isNull);
      expect(EncryptionHelper.normalizeKey(""), isNull);
    });

    test('a missing sign-in is reported until the access works again', () async {
      final (a, _) = await env.pair();
      final shared = await a.shared;
      env.backend.error = const SignInRequiredException();
      expect(await a.sync(), isFalse);
      expect(shared.signInRequired, isTrue);
      env.backend.error = null;
      expect(await a.sync(), isTrue);
      expect(shared.signInRequired, isFalse);
    });

    test('the device id stays the same', () async {
      final a = await env.device("a");
      await a.connect();
      expect(await auth.loadKey("pureBudgetDeviceId"), "device-a");
    });
  });

  test('older shared files are upgraded, repeatedly if necessary', () async {
    final a = await env.device("a");
    await a.addExpense("one");
    await a.connect();
    await env.writeRemote((db) async {
      await db.execute('ALTER TABLE categoryBudgets DROP COLUMN overrideBankAccount');
      await db.execute('DROP TABLE realizedAutoexpenses');
      await db.execute('PRAGMA user_version = 7');
    });
    await a.addExpense("two");
    expect(await a.sync(), isTrue);
    expect(await env.withRemote((db) => db.getVersion()), remoteDbVersion);
    expect(await a.expenses, ["one", "two"]);
  });

  // Random actions on three devices with failures and overwritten uploads.
  for (int seed = 1; seed <= 12; seed++) {
    test('random sequence $seed', () async {
      final random = Random(seed);
      final (a, b) = await env.pair();
      final c = await env.device("c");
      final devices = [a, b, c];
      for (final device in devices) {
        await device.addNewTables();
      }
      await c.connect();
      final deleted = <String>{};
      final created = <String>{};
      int counter = 0;

      Future<void> act(Device device) async {
        final rows = await device.db.query('expenses');
        final categories = await device.db.query('categories', where: 'id > 0');
        switch (random.nextInt(7)) {
          case 0:
            await device.addCategory("C${counter++}");
          case 1 || 2 || 3:
            // The name of the category is part of the description, so a wrong
            // reference is noticed.
            final category = categories.isEmpty ? null : categories[random.nextInt(categories.length)];
            final description = "E${counter++}/${category?['name'] ?? '-'}";
            created.add(description);
            await device.addExpense(description, category: category?['id'] as int? ?? -1);
          case 4 when rows.isNotEmpty:
            await device.update('expenses', rows[random.nextInt(rows.length)]['id'] as int, {'amount': random.nextInt(1000).toDouble()});
          case 5 when rows.isNotEmpty:
            final row = rows[random.nextInt(rows.length)];
            deleted.add(row['description'] as String);
            await device.delete('expenses', row['id'] as int);
          case 6:
            final category = categories.isEmpty ? -1 : categories[random.nextInt(categories.length)]['id'] as int;
            final options = await device.db.query('categoryOptions', where: 'categoryId = ?', whereArgs: [category]);
            if (options.isEmpty) {
              await device.insert('categoryOptions', {'categoryId': category, 'icon': "I${counter++}"});
            } else {
              await device.update('categoryOptions', options.first['id'] as int, {'icon': "I${counter++}"});
            }
        }
      }

      for (int step = 0; step < 60; step++) {
        final device = devices[random.nextInt(3)];
        await act(device);
        if (random.nextInt(3) == 0) {
          final before = env.backend.content;
          env.backend.failUploads = random.nextInt(5) == 0;
          env.backend.loseConfirmation = random.nextInt(5) == 0;
          if (random.nextInt(3) == 0) env.backend.beforeUpload = () => act(device);
          await Future.delayed(const Duration(milliseconds: 2)); // the clock is part of the batch id
          await device.sync();
          env.backend.beforeUpload = null;
          env.backend.failUploads = env.backend.loseConfirmation = false;
          // A device with an old version writes back a stale copy.
          if (random.nextInt(8) == 0) env.backend.content = before;
        }
      }
      for (int round = 0; round < 3; round++) {
        for (final device in devices) {
          expect(await device.sync(), isTrue);
        }
      }

      await env.expectConverged(devices);
      final expenses = await a.expenses;
      expect(expenses.toSet(), hasLength(expenses.length), reason: "duplicates");
      final options = await a.db.query('categoryOptions');
      expect(options.map((o) => o['categoryId']).toSet(), hasLength(options.length), reason: "one row per category");
      expect(created.difference(expenses.toSet()).difference(deleted), isEmpty, reason: "lost");
      for (final row in await a.db.query('expenses')) {
        final name = (row['description'] as String).split('/').last;
        if (name == '-') continue;
        expect((await a.find('categories', 'id', row['categoryId']!))['name'], name);
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
