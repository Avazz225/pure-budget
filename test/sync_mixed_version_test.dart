import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'helpers/sync_environment.dart';

/// The original code of version 4.1.0 (test/fixtures/v4) and the current one
/// work with the same file.
///
/// Version 4.x has never taken over deletions of other devices, and it does not
/// adjust references when ids change. The tests only expect what it could do.
void main() {
  late SyncEnvironment env;
  setUp(() async => env = await SyncEnvironment.create());

  Future<void> exchange(Device current, Device old) async {
    final kept = await current.addExpense("from new");
    final edited = await current.addExpense("edited");
    expect(await current.sync(), isTrue);
    expect(await old.oldSync(), isTrue);
    expect(await old.expenses, containsAll(["from new", "edited"]));

    final id = await old.addExpense("from old");
    await old.update('expenses', edited, {'amount': 77.0});
    expect(await old.oldSync(), isTrue);
    expect(await current.sync(), isTrue);
    expect(await current.expenses, containsAll(["from new", "from old", "edited"]));
    expect((await current.find('expenses', 'description', "edited"))['amount'], 77.0);

    await current.update('expenses', await current.idOf('expenses', 'description', "from old"), {'amount': 33.0});
    await current.sync();
    await old.oldSync();
    expect((await old.find('expenses', 'description', "from old"))['amount'], 33.0);

    await old.delete('expenses', id);
    await old.delete('expenses', kept);
    await old.oldSync();
    await current.sync();
    expect(await current.expenses, isNot(contains("from old")));
    expect(await current.expenses, isNot(contains("from new")));
    expect(await current.db.query('bankaccounts', where: 'id < 0'), hasLength(1));
    expect(await current.db.query('categories', where: 'id < 0'), hasLength(1));
  }

  test('the old version creates the file, the new one joins', () async {
    final old = await env.device("old");
    final current = await env.device("new");
    await old.addExpense("existing");
    expect(await old.oldConnect(), isTrue);
    expect(await current.connect(), isTrue);
    expect(await current.expenses, ["existing"]);
    await exchange(current, old);
    await env.expectConverged([current]);
  });

  test('the new version creates the file, the old one joins', () async {
    final current = await env.device("new");
    final old = await env.device("old");
    await current.addExpense("existing");
    expect(await current.connect(), isTrue);
    expect(await old.oldConnect(), isTrue);
    expect(await old.expenses, ["existing"]);
    await exchange(current, old);
    await env.expectConverged([current]);
  });

  test('the old version skips the new tables and leaves them alone', () async {
    final current = await env.device("new");
    final old = await env.device("old");
    await current.addNewTables();
    await current.connect();
    await old.oldConnect();
    final category = await current.addCategory("home");
    final options = await current.insert('categoryOptions', {'categoryId': category, 'icon': "x"});
    await current.insert('categoryRules', {'categoryId': category, 'pattern': "rent"});
    await current.addExpense("one", category: category);
    await current.sync();
    expect(await old.oldSync(), isTrue);
    expect(await old.expenses, ["one"]);

    await current.update('categoryOptions', options, {'icon': "y"});
    await current.addExpense("two");
    await current.sync();
    await old.addExpense("three");
    expect(await old.oldSync(), isTrue);
    expect(await old.expenses, ["one", "three", "two"], reason: "changes next to foreign ones arrive");
    await current.sync();
    expect((await current.db.query('categoryOptions')).single['icon'], "y");
    expect(await current.db.query('categoryRules'), hasLength(1));
    await env.expectConverged([current]);

    // A device that joins with the old version meets the entries as well.
    final late = await env.device("late");
    expect(await late.oldConnect(), isTrue);
    expect(await late.expenses, ["one", "three", "two"]);

    await old.delete('categories', category);
    await old.oldSync();
    await current.sync();
    expect(await current.db.query('categoryOptions'), isEmpty);
    expect(await current.db.query('categoryRules'), isEmpty);
    await env.expectConverged([current]);
  });

  test('the first run after the update compares everything once', () async {
    final a = await env.device("a");
    final b = await env.device("b");
    await a.oldConnect();
    final gone = await a.addExpense("gone");
    await a.addExpense("kept");
    await a.oldSync();
    await b.oldConnect();
    await a.delete('expenses', gone);
    await a.oldSync();
    await b.oldSync();
    expect(await b.expenses, ["gone", "kept"], reason: "known error of the old version");

    // Changes the old version skipped: its position is ahead of the log.
    await a.addExpense("missed");
    await a.oldSync();
    await b.db.update('settings', {'lastProcessedBatchId': DateTime.now().millisecondsSinceEpoch + 100000});
    await b.oldSync();
    expect(await b.expenses, isNot(contains("missed")));
    await b.addExpense("pending");

    expect(await b.sync(), isTrue);
    expect(await b.expenses, ["kept", "missed", "pending"]);
    expect(File("${b.db.path}.before_sync.bak").existsSync(), isTrue);
    expect(await a.sync(), isTrue);
    await env.expectConverged([a, b]);

    // Only once: the copy is not replaced by later runs.
    final saved = File("${b.db.path}.before_sync.bak").lastModifiedSync();
    await b.addExpense("later");
    await b.sync();
    expect(File("${b.db.path}.before_sync.bak").lastModifiedSync(), saved);
  });
}
