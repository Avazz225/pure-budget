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
  "phone": (Size(460, 838), TargetPlatform.android),
  "seven": (Size(600, 957), TargetPlatform.android),
  "ten": (Size(1331, 620), TargetPlatform.android),
  "windows": (Size(1331, 620), TargetPlatform.windows),
  // App Store: iPhone 6.9", iPad 13", Mac 16:10
  "iphone": (Size(440, 865), TargetPlatform.iOS),
  "ipad": (Size(1032, 1220), TargetPlatform.iOS),
  "mac": (Size(1340, 697), TargetPlatform.macOS),
};

/// Devices that take the heights of another one. The iPad keeps its full
/// height, a lower image would be narrower than the side bar layout.
const _sameHeights = {"iphone": "phone", "ipad": "full"};

/// Statistics that end below the chart, before the amounts of the categories.
const _chartOnly = 804.0;

/// Heights of single motifs, so that lists end with a whole row and the button
/// does not cut an amount. The width follows from the shape above.
const _heights = {
  "full": <String, double>{},
  "phone": {"stats": _chartOnly, "bookings": 983.0, "accounts": 776.0},
  "seven": {"overview": 1000.0, "import": 1000.0, "stats": 1040.0, "planning": 967.0, "bookings": 983.0, "accounts": 781.0},
  "wide": {"stats": 730.0, "planning": 680.0, "bookings": 661.0, "accounts": 642.0},
};

/// Rows of the statement that fit on the page.
const _importRows = {"phone": 5, "seven": 7, "ten": 3, "windows": 3, "iphone": 5, "ipad": 7, "mac": 3};

/// Spending of a month: day, name in the sample data, amount.
const _month = [
  (3, "Wocheneinkauf", 71.35), (4, "Bäcker", 6.8), (6, "Wochenmarkt", 23.4), (8, "Tanken", 47.85), (10, "Wocheneinkauf", 64.2),
  (12, "Kino", 24.0), (13, "Wochenmarkt", 18.9), (16, "Bäcker", 8.4), (17, "Wocheneinkauf", 58.75), (20, "Wochenmarkt", 26.1),
  (22, "Tanken", 51.3), (23, "Bäcker", 7.2), (24, "Wocheneinkauf", 82.6), (27, "Wochenmarkt", 21.5), (28, "Kino", 31.0),
];

/// Replaces the bookings on the first of each month by spending over the month.
/// In the running month everything is moved between the first and today.
Future<void> _spreadSpending() async {
  final db = await helper.database;
  final now = DateTime.now();
  final samples = {
    for (final row in await db.query("expenses", where: "auto = 0")) row["description"] as String: (row["accountId"] as int, row["categoryId"] as int),
  };
  await db.delete("expenses", where: "auto = 0");
  for (int back = 5; back >= 0; back--) {
    for (final (index, (day, name, amount)) in _month.indexed) {
      final (account, category) = samples[name]!;
      final date = back > 0 ? day : 1 + (day - 1) * (now.day - 1) ~/ 28;
      final change = back * ((index % 3) - 1) * 4.35;
      await addExpense(account, DateTime(now.year, now.month - back, date, back > 0 ? 12 : 0, back > 0 ? 0 : 2), amount + (amount > 20 ? change : 0), category: category, description: name);
    }
  }
}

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
  // together with 15 for "Abos" this is the whole income
  for (final (name, budget) in [("Miete", 1295.0), ("Lebensmittel", 590.0), ("Freizeit", 250.0), ("Mobilität", 250.0)]) {
    for (final table in ["categoryBudgets", "realizedCategoryBudgets"]) {
      await db.update(table, {"budget": budget}, where: "categoryId = ?", whereArgs: [await id("categories", name)]);
    }
  }
  await db.update("categories", {"name": "Wohnen"}, where: "id = ?", whereArgs: [housing]);
  for (final table in ["expenses", "autoexpenses"]) {
    await db.update(table, {"amount": 15.0}, where: "description = 'Abos'");
  }

  final card = await id("bankaccounts", "Kreditkarte");
  await db.update("expenses", {"accountId": -1}, where: "accountId = ?", whereArgs: [card]);
  for (final table in ["intervals", "realizedBankaccounts"]) {
    await db.delete(table, where: "accountId = ?", whereArgs: [card]);
  }
  await db.delete("bankaccounts", where: "id = ?", whereArgs: [card]);

  await _spreadSpending();
  await db.update("bankaccounts", {"balance": 268.4}, where: "name = 'Haushaltskonto'");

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

/// Scrolls the main list of the page, by default back to its start.
Future<void> _scrollTo(WidgetTester tester, Finder inside, [double Function(ScrollPosition position)? offset]) async {
  final position = Scrollable.of(tester.element(inside)).position;
  position.jumpTo(offset?.call(position) ?? 0);
  await _settle(tester, 5);
}

void main() {
  final out = Platform.environment["PB_SHOTS"];
  final language = Platform.environment["PB_LANG"] ?? "de";
  final all = jsonDecode(File("tool/store/strings.json").readAsStringSync()) as Map<String, dynamic>;
  final strings = all[language] as Map<String, dynamic>?;

  tearDown(tearDownTestDatabase);

  Future<void> save(WidgetTester tester, String device, String motif) async {
    // The test runs on a computer, tablets do not show the keyboard shortcut.
    final shortcut = find.text(shortcutLabel(tester.element(find.byType(Scaffold).first), ","));
    if ((device == "ten" || device == "ipad") && shortcut.evaluate().isNotEmpty) {
      tester.renderObject<RenderParagraph>(find.descendant(of: shortcut, matching: find.byType(RichText))).text = const TextSpan();
    }
    // Tests draw styles without a family as blocks, a device takes its own font.
    for (final text in tester.renderObjectList<RenderParagraph>(find.byType(RichText))) {
      if (text.text case TextSpan(:final style?, text: final content?) when style.fontFamily == null) {
        text.text = TextSpan(text: content, style: style.copyWith(fontFamily: "Roboto"));
      }
    }
    await tester.pump();
    // A long category name gets smaller instead of ending in dots.
    for (final text in tester.renderObjectList<RenderParagraph>(find.byType(RichText))) {
      for (int i = 0; i < 6 && text.didExceedMaxLines; i++) {
        if (text.text case TextSpan(:final style?, text: final content?) when style.fontSize != null) {
          text.text = TextSpan(text: content, style: style.copyWith(fontSize: style.fontSize! * .95));
          await tester.pump();
        }
      }
    }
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
      debugDisableShadows = false;
      final wide = size.width >= 1100;
      // side bar layout, as isWide in lib/design/theme.dart
      final sideBar = size.width >= 840;
      Size sizeOf(String? motif) {
        double height = _heights[wide ? "wide" : _sameHeights[device] ?? device]![motif] ?? size.height;
        // amounts in won are wider than the button that covers one of them
        if (language == "ko" && device == "seven" && motif == "stats") height = _chartOnly;
        // the Turkish line below a bar is so long that the button covers its end
        if (language == "tr" && (device == "phone" || device == "iphone") && motif == "overview") height = 975.0;
        return Size((size.width * height / size.height).roundToDouble(), height);
      }

      final names = strings!["names"] as Map<String, dynamic>;
      String name(String german) => names[german] as String? ?? german;

      final BudgetState state = (await tester.runAsync(() async {
        await setUpTestDatabase();
        final state = await sampleState();
        await _localize(strings);
        for (final (flow, amount) in [("Haushaltsgeld", 300.0), ("Urlaubskasse", 80.0)]) {
          await state.addAutoExpense(rule("monthly", "monthStart", amount: amount * (strings["factor"] as num))
            ..moneyFlow = true
            ..description = name(flow)
            ..receiverAccountId = state.bankAccounts.firstWhere((a) => {"Haushaltskonto", name("Haushaltskonto")}.contains(a.name)).id!);
        }
        state.settings.currency = strings["currency"] as String;
        await state.settings.save();
        await state.reloadData();
        await state.updateAvailableBudget(true);
        return state;
      }))!;

      Future<void> shell({Brightness brightness = Brightness.light, ShellPage? page}) async {
        await tester.pumpWidget(const SizedBox());
        await pumpPage(tester, const AppShell(), state, size: sizeOf((page ?? ShellPage.overview).name), brightness: brightness, platform: platform, language: language);
        if (page != null) tester.state<AppShellState>(find.byType(AppShell)).go(page);
        await _settle(tester);
      }

      await shell();
      await save(tester, device, "1_overview");

      showQuickAdd(tester.element(find.byType(AppShell)));
      await _settle(tester);
      // the pad counts in cents: 23.80, in other currencies a whole amount
      final factor = strings["factor"] as num;
      final cents = factor == 1 ? 2380 : (23.8 * factor).round() * 100;
      for (final digit in "$cents".split("")) {
        await tester.tap(find.text(digit).last);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.tap(find.text(name("Lebensmittel")).last);
      await _settle(tester);
      await save(tester, device, "2_quick_add");

      // the last line is the income
      final lines = (strings["csv"] as String).trim().split("\n");
      final csv = Uint8List.fromList(utf8.encode([...lines.take(_importRows[device]! + 1), lines.last, ""].join("\n")));
      await tester.pumpWidget(const SizedBox());
      await pumpPage(tester, BankImportPage(pickFile: () async => (name: "bank.csv", bytes: csv)), state, size: sizeOf("import"), platform: platform, language: language);
      await _tap(tester, find.text(I18n.translate("pickFile")));
      await save(tester, device, "3_import");

      await shell(page: ShellPage.stats);
      await _tap(tester, find.text(I18n.translate("byCategory")));
      await _scrollTo(tester, find.text(I18n.translate("byCategory")));
      await save(tester, device, "4_stats");

      await shell(page: ShellPage.planning);
      await _tap(tester, find.text(I18n.translate("fixedCost")).first);
      final forecast = find.text(I18n.translate("planForecast"));
      final title = find.text(I18n.translate("fixedCost")).first;
      if (!sideBar) {
        await tester.scrollUntilVisible(forecast, 80, scrollable: find.byType(Scrollable).first);
        await _settle(tester);
      }
      expect(forecast, findsWidgets);
      await _tap(tester, find.text(I18n.translate("planDays", placeholders: {"count": "30"})));
      sideBar
        ? await _scrollTo(tester, title)
        : await _scrollTo(tester, forecast, (position) => position.maxScrollExtent);
      await save(tester, device, "5_planning");

      await shell(page: ShellPage.bookings);
      await save(tester, device, "6_bookings");

      await shell(page: ShellPage.accounts);
      await save(tester, device, "7_accounts");

      await shell(brightness: Brightness.dark);
      await save(tester, device, "8_dark");
      debugDisableShadows = true;
    }, skip: out == null || strings == null);
  }
}
