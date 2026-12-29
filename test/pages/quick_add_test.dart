import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_rule.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/pages/quick_add.dart';
import 'package:jne_household_app/widgets_shared/dialogs/expense_dialog.dart';

import '../helpers/fixtures.dart';
import '../helpers/sample_data.dart';
import '../helpers/screenshot.dart';
import '../helpers/test_database.dart';

void main() {
  tearDown(tearDownTestDatabase);

  Future<BudgetState> prepare(WidgetTester tester) async => (await tester.runAsync(() async {
    await setUpTestDatabase();
    return sampleState();
  }))!;

  /// Every query needs a turn of the real event loop.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 50; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 25));
    }
  }

  int id(BudgetState state, String name) => state.categories.firstWhere((c) => c.category == name).categoryId;

  Future<void> open(WidgetTester tester, BudgetState state, void Function(BuildContext) show, {Size size = phone, Brightness brightness = Brightness.light, double textScale = 1, String language = "de"}) async {
    await tester.pumpWidget(const SizedBox());
    await pumpPage(tester, Builder(builder: (context) => Center(child: TextButton(onPressed: () => show(context), child: const Text("open")))), state, size: size, brightness: brightness, textScale: textScale, language: language);
    await tester.tap(find.text("open"));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, List<String> texts) async {
    for (final text in texts) {
      await tester.tap(find.text(text).last);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await settle(tester);
  }

  Future<Map<String, Object?>> newest(WidgetTester tester) async => (await tester.runAsync(() => query("SELECT * FROM expenses ORDER BY id DESC LIMIT 1")))!.single;
  Future<int> count(WidgetTester tester) async => (await tester.runAsync(() => query("SELECT id FROM expenses")))!.length;

  testWidgets("cents fill from the right and undo removes exactly this expense", (tester) async {
    final state = await prepare(tester);
    final before = await count(tester);
    await open(tester, state, showQuickAdd);
    await tap(tester, ["2", "3", "8", "0", "Lebensmittel"]);
    expect(find.text("23,80\u00A0€"), findsOneWidget);
    await shoot(tester, "quick_add");
    await tap(tester, [I18n.translate("save")]);
    final saved = await newest(tester);
    expect((saved["amount"], saved["categoryId"], saved["accountId"], saved["auto"]), (23.8, id(state, "Lebensmittel"), -1, 0));
    await shoot(tester, "quick_add_saved");
    expect(find.text("23,80\u00A0€ in Lebensmittel gebucht"), findsOneWidget);
    await tap(tester, [I18n.translate("undo")]);
    expect(await count(tester), before);
    expect((await tester.runAsync(() => query("SELECT id FROM expenses WHERE id = ?", [saved["id"]])))!, isEmpty);
  });

  testWidgets("a hardware keyboard types decimals, Enter saves", (tester) async {
    final state = await prepare(tester);
    await open(tester, state, (context) => showQuickAdd(context, categoryId: id(state, "Freizeit")));
    for (final (key, character) in [(LogicalKeyboardKey.digit1, "1"), (LogicalKeyboardKey.digit2, "2"), (LogicalKeyboardKey.comma, ","), (LogicalKeyboardKey.digit5, "5")]) {
      await tester.sendKeyEvent(key, character: character);
    }
    await tester.pump();
    expect(find.text("12,50\u00A0€"), findsOneWidget);
    for (final expected in ["12,00", "0,12"]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(find.text("$expected\u00A0€"), findsOneWidget);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.minus, character: "-");
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    final saved = await newest(tester);
    expect((saved["amount"], saved["categoryId"]), (-.12, id(state, "Freizeit")));
  });

  testWidgets("dynamic pots cannot be chosen, not even from outside", (tester) async {
    final state = await prepare(tester);
    await open(tester, state, (context) => showQuickAdd(context, categoryId: id(state, "Abos"), amount: 5));
    expect(find.text("Abos"), findsNothing);
    expect(find.text(I18n.translate("unassigned")), findsOneWidget);
    // falls back to the category used last
    await tap(tester, [I18n.translate("save")]);
    expect((await newest(tester))["categoryId"], id(state, "Mobilität"));
  });

  testWidgets("the note suggests a category until the user chose one", (tester) async {
    final state = await prepare(tester);
    await tester.runAsync(() => state.saveCategoryRule(CategoryRule(categoryId: id(state, "Freizeit"), pattern: "kino")));
    await open(tester, state, (context) => showQuickAdd(context, amount: 9));
    await tap(tester, [I18n.translate("note")]);
    await tester.enterText(find.byType(TextField), "Kino mit Lea");
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(((await newest(tester))["categoryId"], (await newest(tester))["description"]), (id(state, "Freizeit"), "Kino mit Lea"));

    await open(tester, state, (context) => showQuickAdd(context, amount: 9));
    await tap(tester, ["Miete", I18n.translate("note")]);
    await tester.enterText(find.byType(TextField), "Kino");
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect((await newest(tester))["categoryId"], id(state, "Miete"));
  });

  testWidgets("fits small phones, large text, long lists and the desktop", (tester) async {
    final state = await prepare(tester);
    await open(tester, state, showQuickAdd, size: smallPhone, textScale: 1.6);
    await shoot(tester, "quick_add_small");
    await open(tester, state, showQuickAdd, brightness: Brightness.dark, language: "ja");
    await shoot(tester, "quick_add_dark_ja");
    await open(tester, state, showQuickAdd, size: const Size(900, 600));
    await shoot(tester, "quick_add_window");
    await tester.runAsync(() async {
      for (int i = 0; i < 20; i++) {
        await addCategory("Eine ziemlich lange Kategorie $i", budgets: {-1: 5});
      }
      await state.reloadData();
    });
    await open(tester, state, showQuickAdd);
    await shoot(tester, "quick_add_many");
  });

  testWidgets("editing offers pots for automatic bookings only", (tester) async {
    final state = await prepare(tester);
    Future<Expense> load(int auto) async => Expense((await tester.runAsync(() => query("SELECT * FROM expenses WHERE auto = ? AND categoryId = ? LIMIT 1", [auto, id(state, auto == 1 ? "Abos" : "Freizeit")])))!.single);
    void edit(BuildContext context, Expense expense) => showExpenseDialog(context: context, expense: expense, accountId: "${expense.accountId}", bankAccounts: state.bankAccounts, bankAccoutCount: state.bankAccounts.length);

    final manual = await load(0);
    await open(tester, state, (context) => edit(context, manual));
    await shoot(tester, "expense_edit");
    expect(tester.widget<TextField>(find.byType(TextField).first).keyboardType, const TextInputType.numberWithOptions(decimal: true));
    await tap(tester, ["Freizeit"]);
    expect(find.text("Abos"), findsNothing);
    await tap(tester, ["Mobilität"]);
    await tester.enterText(find.byType(TextField).first, "31,5");
    await tap(tester, [I18n.translate("save")]);
    final row = (await tester.runAsync(() => query("SELECT * FROM expenses WHERE id = ?", [manual.id])))!.single;
    expect((row["amount"], row["categoryId"], row["date"]), (31.5, id(state, "Mobilität"), formatForSqlite(manual.date)));

    final auto = await load(1);
    await open(tester, state, (context) => edit(context, auto), size: smallPhone, textScale: 1.6);
    await shoot(tester, "expense_edit_small");
    expect(find.text("Abos"), findsWidgets);
  });
}
