import 'package:flutter_test/flutter_test.dart';

import 'helpers/sync_environment.dart';

/// Category options and rules, which only exist since version 5.0.
void main() {
  late SyncEnvironment env;
  setUp(() async => env = await SyncEnvironment.create());

  Future<(Device, Device)> pair() async {
    final a = await env.device("a");
    final b = await env.device("b");
    await a.addNewTables();
    await b.addNewTables();
    expect(await a.connect(), isTrue);
    expect(await b.connect(), isTrue);
    return (a, b);
  }

  Future<int> options(Device device, int category, String icon) =>
      device.insert('categoryOptions', {'categoryId': category, 'icon': icon, 'fixedOnly': 1, 'rolloverSince': '2026-01-01'});
  Future<int> rule(Device device, int category, String pattern) =>
      device.insert('categoryRules', {'pattern': pattern, 'categoryId': category, 'position': 2});

  test('options and rules follow their category', () async {
    final (a, b) = await pair();
    await a.addCategory("other");
    await a.sync();
    final category = await b.addCategory("mine");
    await options(b, category, "home");
    await rule(b, category, "rent");
    await b.sync();
    await a.sync();
    await env.expectConverged([a, b]);
    final id = await a.idOf('categories', 'name', "mine");
    expect(id, isNot(category));
    final row = (await a.db.query('categoryOptions')).single;
    expect([row['categoryId'], row['icon'], row['fixedOnly'], row['rolloverSince']], [id, "home", 1, '2026-01-01']);
    expect((await a.db.query('categoryRules')).single['categoryId'], id);

    await a.update('categoryOptions', row['id'] as int, {'icon': "car"});
    await a.delete('categoryRules', 1);
    await a.sync();
    await b.sync();
    expect((await b.db.query('categoryOptions')).single['icon'], "car");
    expect(await b.db.query('categoryRules'), isEmpty);
    await env.expectConverged([a, b]);
  });

  test('existing options are part of a new shared database', () async {
    final a = await env.device("a");
    await a.addNewTables();
    await options(a, -1, "star");
    await a.connect();
    final b = await env.device("b");
    await b.addNewTables();
    await b.connect();
    expect((await b.db.query('categoryOptions')).single['icon'], "star");
  });

  for (final sameId in [true, false]) {
    test('two devices create options for one category (${sameId ? 'same' : 'different'} id)', () async {
      final (a, b) = await pair();
      final category = await a.addCategory("shared");
      await a.sync();
      await b.sync();
      await options(a, category, "first");
      if (!sameId) {
        final other = await b.addCategory("only b");
        await options(b, other, "x");
      }
      await options(b, category, "last");
      await a.sync();
      await b.sync();
      await a.sync();
      await env.expectConverged([a, b]);
      expect((await a.db.query('categoryOptions', where: 'categoryId = ?', whereArgs: [category])).single['icon'], "last");
    });
  }

  test('options created during a sync are merged as well', () async {
    final (a, b) = await pair();
    await options(a, -1, "first");
    await a.sync();
    await b.addExpense("change");
    env.backend.beforeUpload = () async => options(b, -1, "last");
    await b.sync();
    await b.sync();
    await a.sync();
    expect((await a.db.query('categoryOptions')).single['icon'], "last");
    await env.expectConverged([a, b]);
  });

  test('an unconfirmed transfer does not duplicate options', () async {
    final (a, b) = await pair();
    await options(a, -1, "first");
    await a.sync();
    await options(b, -1, "last");
    env.backend.loseConfirmation = true;
    expect(await b.sync(), isFalse);
    env.backend.loseConfirmation = false;
    expect(await b.sync(), isTrue);
    await a.sync();
    expect((await a.db.query('categoryOptions')).single['icon'], "last");
    await env.expectConverged([a, b]);
  });

  test('they disappear with their category', () async {
    final (a, b) = await pair();
    final category = await a.addCategory("gone");
    await options(a, category, "x");
    await a.sync();
    await b.sync();
    await a.delete('categories', category);
    await rule(b, category, "added at the same time");
    await a.sync();
    await b.sync();
    await a.sync();
    for (final device in [a, b]) {
      expect(await device.db.query('categoryOptions'), isEmpty);
      expect(await device.db.query('categoryRules'), isEmpty);
    }
    await env.expectConverged([a, b]);
  });

  test('a device without these tables still syncs', () async {
    final a = await env.device("a");
    await a.addNewTables();
    final b = await env.device("b");
    await options(a, -1, "x");
    expect(await a.connect(), isTrue);
    expect(await b.connect(), isTrue);
    await b.addExpense("one");
    expect(await b.sync(), isTrue);
    await rule(a, -1, "y");
    expect(await a.sync(), isTrue);
    expect(await b.sync(), isTrue);
    expect(await a.expenses, ["one"]);
    expect(await a.db.query('categoryOptions'), hasLength(1));
    await env.expectConverged([a, b]);
  });

  test('local import records follow their expenses and are never transferred', () async {
    final (a, b) = await pair();
    await a.addExpense("one");
    await a.sync();
    final bank = await b.addAccount("bank");
    final expense = await b.addExpense("imported", account: bank);
    await b.db.insert('importBatches', {'id': 1, 'accountId': bank});
    await b.db.insert('importedExpenses', {'batchId': 1, 'expenseId': expense, 'hash': "h"});
    await b.sync();
    final id = await b.idOf('expenses', 'description', "imported");
    expect(id, isNot(expense));
    expect((await b.db.query('importedExpenses')).single['expenseId'], id);
    await env.withRemote((db) async =>
        expect(await db.rawQuery("SELECT name FROM sqlite_master WHERE name LIKE 'import%'"), isEmpty));
    await b.connect();
    expect(await b.db.query('importedExpenses'), isEmpty, reason: "joining replaces the expenses they refer to");
  });
}
