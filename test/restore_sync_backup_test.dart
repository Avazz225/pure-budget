import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_shared/settings/settings_sync.dart';
import 'package:jne_household_app/services/remote/auth.dart' as auth;
import 'package:jne_household_app/shared_database/local_sync_store.dart';
import 'package:jne_household_app/shared_database/shared_database.dart';

import 'helpers/sample_data.dart';
import 'helpers/screenshot.dart';
import 'helpers/sync_environment.dart';
import 'helpers/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('copy of the first sync', () {
    late SyncEnvironment env;
    late Device a, b;

    setUp(() async {
      env = await SyncEnvironment.create();
      a = await env.device("a");
      b = await env.device("b");
      await a.addExpense("shared");
      await b.addExpense("only here");
      await b.addNewTables();
      await b.db.insert('importBatches', {'id': 1, 'name': 'bank.csv', 'accountId': 0});
      expect(await a.connect(), isTrue);
    });

    test('brings back what the join replaced, twice returns to the later state', () async {
      final before = await b.content;
      expect(await (await b.shared).backupDate, isNull);
      expect(await b.connect(), isTrue);
      await b.addExpense("added later");
      final after = await b.content;
      expect(await b.expenses, ["added later", "shared"]);
      expect(await (await b.shared).backupDate, isNotNull);

      final remote = env.backend.content;
      await (await b.shared).restoreBackup();
      expect(await b.content, before);
      expect(await b.db.query('importBatches'), hasLength(1));
      expect(await b.db.query('editLog'), isEmpty);
      expect(await LocalSyncStore(b.db).cursor, isNull);
      expect(env.backend.content, same(remote), reason: "other devices are not affected");

      await (await b.shared).restoreBackup();
      expect(await b.content, after);
      expect(env.dir.listSync().where((f) => f.path.contains("b.db.before_sync")), hasLength(1));
    });

    test('a damaged, empty or missing copy changes nothing', () async {
      expect(await b.connect(), isTrue);
      final content = await b.content;
      final copy = File("${b.db.path}.before_sync.bak");
      final bytes = await copy.readAsBytes();
      for (final damaged in [bytes.sublist(0, bytes.length ~/ 3), <int>[], List.filled(5000, 7)]) {
        await copy.writeAsBytes(damaged);
        await expectLater((await b.shared).restoreBackup(), throwsA(anything));
        expect(await b.content, content);
        expect(await LocalSyncStore(b.db).cursor, isNotNull);
      }
      await copy.delete();
      await expectLater((await b.shared).restoreBackup(), throwsA(anything));
      expect(await b.content, content);
      expect(await copy.exists(), isFalse, reason: "a failed attempt must not leave an empty copy");
    });

    test('connecting again after a restore works', () async {
      expect(await b.connect(), isTrue);
      await (await b.shared).restoreBackup();
      expect(await b.expenses, ["only here"]);
      expect(await b.connect(), isTrue);
      await env.expectConverged([a, b]);
      expect(await b.sync(), isTrue);
    });
  });

  group('settings', () {
    tearDown(tearDownTestDatabase);

    Future<(BudgetState, _FakeShared)> open(WidgetTester tester, {required String url, bool fail = false, double textScale = 1, Size size = phone}) async {
      FlutterSecureStorage.setMockInitialValues({'${auth.keyPrefix}encryption_key': 'secret'});
      final (state, shared) = (await tester.runAsync(() async {
        await setUpTestDatabase();
        final state = await sampleState();
        final shared = _FakeShared(state, fail);
        state.sharedDb = shared;
        state.settings.sharedDbUrl = url;
        await state.settings.save();
        return (state, shared);
      }))!;
      await pumpPage(tester, const SettingsSyncScreen(), state, size: size, textScale: textScale);
      return (state, shared);
    }

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<String?> storedKey(WidgetTester tester) => tester.runAsync(() async => await const FlutterSecureStorage().read(key: '${auth.keyPrefix}encryption_key') ?? "none");
    Future<String> storedUrl(WidgetTester tester) async => (await tester.runAsync(() async => (await DatabaseHelper().getSettings()).sharedDbUrl))!;

    testWidgets('restoring ends the connection first', (tester) async {
      final (state, shared) = await open(tester, url: "smb://x");
      await shoot(tester, "restore_row");
      await tester.tap(find.text(I18n.translate("restoreSyncBackup")));
      await settle(tester);
      expect(find.textContaining(I18n.translate("restoreSyncBackupShared")), findsOneWidget);
      await shoot(tester, "restore_dialog");

      await tester.tap(find.text(I18n.translate("cancel")));
      await settle(tester);
      expect(shared.restores, 0);

      await tester.tap(find.text(I18n.translate("restoreSyncBackup")));
      await settle(tester);
      await tester.tap(find.text(I18n.translate("restoreSyncBackupConfirm")));
      await settle(tester);
      for (int i = 0; i < 100 && find.text(I18n.translate("restoreSyncBackupDone")).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(shared.urlDuringRestore, "none");
      expect(find.text(I18n.translate("restoreSyncBackupDone")), findsOneWidget);
      expect(state.settings.sharedDbUrl, "none");
      expect(await storedUrl(tester), "none");
      expect(await storedKey(tester), "none");
    });

    testWidgets('a failure keeps connection and key', (tester) async {
      final (state, _) = await open(tester, url: "smb://x", fail: true);
      await tester.tap(find.text(I18n.translate("restoreSyncBackup")));
      await settle(tester);
      await tester.tap(find.text(I18n.translate("restoreSyncBackupConfirm")));
      await settle(tester);
      expect(find.text(I18n.translate("restoreSyncBackupFailed")), findsOneWidget);
      expect(state.settings.sharedDbUrl, "smb://x");
      expect(await storedUrl(tester), "smb://x");
      expect(await storedKey(tester), "secret");
    });

    testWidgets('fits on a small phone, without a connection there is no warning about it', (tester) async {
      await open(tester, url: "none", size: smallPhone, textScale: 1.6);
      await tester.tap(find.text(I18n.translate("restoreSyncBackup")));
      await settle(tester);
      expect(find.textContaining(I18n.translate("restoreSyncBackupShared")), findsNothing);
      await shoot(tester, "restore_small");
    });
  });
}

class _FakeShared implements SharedDatabase {
  final BudgetState state;
  final bool fail;
  int restores = 0;
  String? urlDuringRestore;
  _FakeShared(this.state, this.fail);

  @override
  Future<DateTime?> get backupDate async => DateTime(2026, 12, 30, 9, 41);
  @override
  Future<void> restoreBackup() async {
    restores++;
    urlDuringRestore = state.settings.sharedDbUrl;
    if (fail) throw const FormatException("damaged");
  }
  @override
  Future<List<bool>> syncWithRemote(String sharedDbFilePath, {bool isPro = false, bool changeEncryptKey = false}) async => [false, false, false];
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError("${invocation.memberName}");
}
