import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/settings.dart';
import 'package:jne_household_app/shared_database/shared_database.dart';

/// Handles shared-database connection and sync lifecycle.
mixin SyncMixin on ChangeNotifier {
  // ── State accessors (implemented by BudgetState) ──────────────────────────
  Settings get settings;
  SharedDatabase get sharedDb;
  bool get sharedDbConnected;
  set sharedDbConnected(bool v);
  bool get syncInProgress;
  set syncInProgress(bool v);

  // ── Methods this mixin calls on BudgetState ───────────────────────────────
  Future<void> reloadData();

  // ── Mixin implementation ──────────────────────────────────────────────────

  static bool get _isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Future<void>? _runningSync;

  Future<bool> initSharedDb() async {
    final status = await sharedDb.initSharedDatabase(
      settings.sharedDbUrl,
      settings.isPro,
      newConnection: true,
    );
    final changed = status != sharedDbConnected;
    sharedDbConnected = status;
    if (status) {
      if (_isDesktop) {
        settings.isPro = sharedDb.lastProStatus;
        await settings.save();
      }
      try {
        await reloadData();
      } catch (e) {
        Logger().error("Reloading after connecting failed: $e", tag: "sharedDatabase");
      }
      // Changes made while connecting
      syncSharedDb();
    } else if (changed) {
      notifyListeners();
    }
    return status;
  }

  /// Starts a sync. While one is running, the caller joins it; local changes
  /// made in the meantime are transferred by an additional run.
  Future<void> syncSharedDb({bool manual = false, bool changeKey = false}) async {
    while (_runningSync != null) {
      final running = _runningSync!;
      await running;
      if (!changeKey) return;
    }

    if (settings.syncMode == "frequently" && !manual) {
      final lastSync = await DatabaseHelper().getLastSync();
      if (lastSync.add(Duration(seconds: settings.syncFrequency)).isBefore(DateTime.now())) {
        manual = true;
      }
      // Another call may have started a sync during the lookup.
      if (_runningSync != null) return _runningSync;
    }

    if (settings.syncMode != "instant" && !manual) {
      notifyListeners();
      return;
    }

    final run = _runSync(changeKey);
    _runningSync = run;
    try {
      await run;
    } finally {
      _runningSync = null;
    }
  }

  Future<void> _runSync(bool changeKey) async {
    syncInProgress = true;
    notifyListeners();
    try {
      // Limited, so continuous changes cannot keep it running forever.
      for (int run = 0; run < 3; run++) {
        final result = await sharedDb.syncWithRemote(
          settings.sharedDbUrl,
          changeEncryptKey: changeKey && run == 0,
          isPro: settings.isPro,
        );
        sharedDbConnected = result[0];
        if (!result[0]) {
          if (result[2]) {
            Logger().warning("Device has been locked out of shared database", tag: "sharedDatabase");
          }
          return;
        }
        if (_isDesktop) settings.isPro = result[1];
        _followChangedIds(sharedDb.lastIdChanges);
        settings.lastSync = formatForSqlite(DateTime.now());
        await settings.save();
        await reloadData();
        if (settings.syncMode != "instant" || !await sharedDb.hasPendingChanges()) return;
      }
    } catch (e) {
      Logger().error("Reloading after the sync failed: $e", tag: "sharedDatabase");
    } finally {
      syncInProgress = false;
      notifyListeners();
    }
  }

  /// Settings that point to a row have to follow when its id was changed.
  void _followChangedIds(Map<String, Map<int, int>> changes) {
    final account = changes['bankaccounts']?[int.tryParse(settings.filterBudget)];
    if (account != null) settings.filterBudget = account.toString();
    final category = changes['categories']?[settings.selectedScanCategory];
    if (category != null) settings.selectedScanCategory = category;
  }

  Future<List<Map<String, dynamic>>> getRegisteredRemoteDevices() async {
    return sharedDb.getRegisteredDevices(settings.sharedDbUrl);
  }

  Future<bool> updateRemoteDeviceMetadata(String uuid, Map<String, dynamic> metadata) async {
    return sharedDb.updateRegisteredDeviceMetadata(settings.sharedDbUrl, uuid, metadata);
  }

  Future<bool> changeBlockStatus(int newStatus, String uuid) async {
    return sharedDb.changeBlockStatus(settings.sharedDbUrl, newStatus, uuid);
  }
}
