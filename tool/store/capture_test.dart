/// Captures the raw store screenshots of one language. Run it with
/// `tool/store/screenshots.sh`; it is not part of the normal test run.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/pages/bank_import_page.dart';
import 'package:jne_household_app/pages/quick_add.dart';
import 'package:jne_household_app/pages/shell.dart';

import '../../test/helpers/fixtures.dart';
import '../../test/helpers/sample_data.dart';
import '../../test/helpers/screenshot.dart';
import '../../test/helpers/test_database.dart';

/// Logical sizes. They match the image area in compose.py.
const _devices = {
  "phone": (Size(400, 740), TargetPlatform.android),
  "seven": (Size(640, 1000), TargetPlatform.android),
  "ten": (Size(1280, 620), TargetPlatform.android),
  "windows": (Size(1280, 620), TargetPlatform.windows),
};

/// Fits the sample household into the limits of the free version (5 categories,
/// 5 fixed costs, 2 accounts) and translates it.
Future<void> _localize(Map<String, dynamic> strings) async {
  final db = await helper.database;
  Future<int> id(String table, String name) async => (await db.query(table, where: "name = ?", whereArgs: [name])).single["id"] as int;

  final housing = await id("categories", "Miete");
  for (final name in ["Miete", "Versicherungen", "Strom", "Internet", "Abos"]) {
    await db.update("autoexpenses", {"description": name}, where: "categoryId = ?", whereArgs: [await id("categories", name)]);
  }
  for (final name in ["Versicherungen", "Strom", "Internet"]) {
    final old = await id("categories", name);
    for (final table in ["expenses", "autoexpenses"]) {
      await db.update(table, {"categoryId": housing}, where: "categoryId = ?", whereArgs: [old]);
    }
    for (final table in ["categoryBudgets", "realizedCategoryBudgets"]) {
      await db.delete(table, where: "categoryId = ?", whereArgs: [old]);
    }
    await db.delete("categories", where: "id = ?", whereArgs: [old]);
  }
  for (final table in ["categoryBudgets", "realizedCategoryBudgets"]) {
    await db.update(table, {"budget": 1295.0}, where: "categoryId = ?", whereArgs: [housing]);
  }
  await db.update("categories", {"name": "Wohnen"}, where: "id = ?", whereArgs: [housing]);
  await db.update("expenses", {"amount": 12.99}, where: "description = 'Abos'");

  final card = await id("bankaccounts", "Kreditkarte");
  await db.update("expenses", {"accountId": -1}, where: "accountId = ?", whereArgs: [card]);
  for (final table in ["intervals", "realizedBankaccounts"]) {
    await db.delete(table, where: "accountId = ?", whereArgs: [card]);
  }
  await db.delete("bankaccounts", where: "id = ?", whereArgs: [card]);

  for (final MapEntry(:key, :value) in (strings["names"] as Map<String, dynamic>).entries) {
    for (final (table, column) in [("categories", "name"), ("bankaccounts", "name"), ("expenses", "description"), ("autoexpenses", "description")]) {
      await db.update(table, {column: value}, where: "$column = ?", whereArgs: [key]);
    }
  }
  final factor = strings["factor"] as num;
  if (factor != 1) {
    for (final (table, column) in [
      ("expenses", "amount"), ("autoexpenses", "amount"), ("categoryBudgets", "budget"), ("realizedCategoryBudgets", "budget"),
      ("bankaccounts", "balance"), ("bankaccounts", "income"), ("realizedBankaccounts", "balance"), ("realizedBankaccounts", "income"),
    ]) {
      await db.execute("UPDATE $table SET $column = ROUND($column * $factor)");
    }
  }
  await db.update("settings", {"currency": strings["currency"]});
}

Future<void> _settle(WidgetTester tester, [int rounds = 40]) async {
  for (int i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(finder);
  await _settle(tester);
}

void main() {
  final out = Platform.environment["PB_SHOTS"];
  final language = Platform.environment["PB_LANG"] ?? "de";
  final all = jsonDecode(File("tool/store/strings.json").readAsStringSync()) as Map<String, dynamic>;
  final strings = all[language] as Map<String, dynamic>?;

  tearDown(tearDownTestDatabase);

  Future<void> save(WidgetTester tester, String device, String motif) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey("shot")));
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 3);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File("$out/$device/$motif.png");
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  for (final MapEntry(key: device, value: (size, platform)) in _devices.entries) {
    testWidgets("$language $device", (tester) async {
      final names = strings!["names"] as Map<String, dynamic>;
      String name(String german) => names[german] as String? ?? german;

      final BudgetState state = (await tester.runAsync(() async {
        await setUpTestDatabase();
        final state = await sampleState();
        await _localize(strings);
        await state.addAutoExpense(rule("monthly", "monthStart", amount: 300.0 * (strings["factor"] as num))
          ..moneyFlow = true
          ..description = name("Haushaltsgeld")
          ..receiverAccountId = state.bankAccounts.firstWhere((a) => a.name == "Haushaltskonto").id!);
        state.settings.currency = strings["currency"] as String;
        await state.settings.save();
        await state.reloadData();
        await state.updateAvailableBudget(true);
        return state;
      }))!;

      Future<void> shell({Brightness brightness = Brightness.light, ShellPage? page}) async {
        await tester.pumpWidget(const SizedBox());
        await pumpPage(tester, const AppShell(), state, size: size, brightness: brightness, platform: platform, language: language);
        if (page != null) tester.state<AppShellState>(find.byType(AppShell)).go(page);
        await _settle(tester);
      }

      await shell();
      await save(tester, device, "1_overview");

      showQuickAdd(tester.element(find.byType(AppShell)));
      await _settle(tester);
      for (final digit in ["2", "3", "8", "0"]) {
        await tester.tap(find.text(digit).last);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.tap(find.text(name("Lebensmittel")).last);
      await _settle(tester);
      await save(tester, device, "2_quick_add");

      final csv = Uint8List.fromList(utf8.encode(strings["csv"] as String));
      await tester.pumpWidget(const SizedBox());
      await pumpPage(tester, BankImportPage(pickFile: () async => (name: "bank.csv", bytes: csv)), state, size: size, platform: platform, language: language);
      await _tap(tester, find.text(I18n.translate("pickFile")));
      await save(tester, device, "3_import");

      await shell(page: ShellPage.stats);
      await save(tester, device, "4_stats");

      await shell(page: ShellPage.planning);
      await _tap(tester, find.text(I18n.translate("fixedCost")).first);
      final forecast = find.text(I18n.translate("planForecast"));
      if (size.width < 1100) {
        await tester.scrollUntilVisible(forecast, 80, scrollable: find.byType(Scrollable).first);
        await _settle(tester);
      }
      expect(forecast, findsWidgets);
      await save(tester, device, "5_planning");

      await shell(page: ShellPage.bookings);
      await save(tester, device, "6_bookings");

      await shell(page: ShellPage.accounts);
      await save(tester, device, "7_accounts");

      await shell(brightness: Brightness.dark);
      await save(tester, device, "8_dark");
    }, skip: out == null || strings == null);
  }
}
