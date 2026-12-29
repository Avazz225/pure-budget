import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/mixins/sync_mixin.dart';
import 'package:jne_household_app/models/settings.dart';
import 'package:jne_household_app/shared_database/shared_database.dart';

import 'helpers/test_database.dart';

class _FakeShared implements SharedDatabase {
  int syncs = 0;
  int keyChanges = 0;
  int pendingRuns = 0;
  List<bool> result = [true, true, false];
  Completer<void>? block;
  @override
  Map<String, Map<int, int>> lastIdChanges = {};
  @override
  bool lastProStatus = true;
  @override
  Future<bool> hasPendingChanges() async => pendingRuns-- > 0;
  @override
  Future<List<bool>> syncWithRemote(String sharedDbFilePath, {bool isPro = false, bool changeEncryptKey = false}) async {
    syncs++;
    if (changeEncryptKey) keyChanges++;
    await block?.future;
    return result;
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError("${invocation.memberName}");
}

class _State extends ChangeNotifier with SyncMixin {
  @override
  final Settings settings;
  @override
  final _FakeShared sharedDb = _FakeShared();
  @override
  bool sharedDbConnected = true;
  @override
  bool syncInProgress = false;
  int reloads = 0;
  bool failReload = false;
  _State(this.settings);
  @override
  Future<void> reloadData() async {
    reloads++;
    if (failReload) throw StateError("reload");
  }
}

void main() {
  late _State state;
  setUp(() async {
    await setUpTestDatabase();
    state = _State(await DatabaseHelper().getSettings())..settings.syncMode = "instant";
  });
  tearDown(tearDownTestDatabase);

  test('the progress is reset even if reloading fails', () async {
    state.failReload = true;
    await state.syncSharedDb();
    expect(state.syncInProgress, isFalse);
    state.failReload = false;
    await state.syncSharedDb();
    expect(state.reloads, 2);
  });

  test('a failed sync reports the lost connection', () async {
    state.sharedDb.result = [false, false, false];
    await state.syncSharedDb();
    expect(state.sharedDbConnected, isFalse);
    expect(state.reloads, 0);
  });

  test('changes made during a sync start a limited number of further runs', () async {
    state.sharedDb.pendingRuns = 1;
    await state.syncSharedDb();
    expect(state.sharedDb.syncs, 2);
    state.sharedDb.pendingRuns = 100;
    await state.syncSharedDb();
    expect(state.sharedDb.syncs, 5);
  });

  test('simultaneous calls share one run, a key change gets its own', () async {
    state.sharedDb.block = Completer();
    final runs = [state.syncSharedDb(), state.syncSharedDb(), state.syncSharedDb(manual: true, changeKey: true)];
    await Future.delayed(Duration.zero);
    expect(state.sharedDb.syncs, 1);
    state.sharedDb.block!.complete();
    await Future.wait(runs);
    expect(state.sharedDb.syncs, 2);
    expect(state.sharedDb.keyChanges, 1);
  });

  test('without the instant mode only manual calls sync', () async {
    state.settings.syncMode = "manual";
    await state.syncSharedDb();
    expect(state.sharedDb.syncs, 0);
    await state.syncSharedDb(manual: true);
    expect(state.sharedDb.syncs, 1);
  });

  test('settings follow a changed id', () async {
    state.settings
      ..filterBudget = "4"
      ..selectedScanCategory = 7;
    state.sharedDb.lastIdChanges = {'bankaccounts': {4: 9}, 'categories': {7: 8}};
    await state.syncSharedDb();
    final stored = await DatabaseHelper().getSettings();
    expect(stored.filterBudget, "9");
    expect(stored.selectedScanCategory, 8);
  });
}
