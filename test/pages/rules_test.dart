import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_rule.dart';
import 'package:jne_household_app/pages/rules_page.dart';
import 'package:jne_household_app/services/category_rules.dart';

import '../helpers/fixtures.dart';
import '../helpers/sample_data.dart';
import '../helpers/screenshot.dart';
import '../helpers/test_database.dart';

void main() {
  tearDown(tearDownTestDatabase);

  late Map<String, int> ids;
  Future<BudgetState> prepare(WidgetTester tester) async => (await tester.runAsync(() async {
    await setUpTestDatabase();
    final state = await sampleState();
    ids = {for (final c in state.categories) c.category: c.categoryId};
    await CategoryRule(pattern: "Kino", categoryId: ids["Freizeit"]!, position: 0).save();
    await CategoryRule(pattern: "markt", categoryId: ids["Lebensmittel"]!, position: 1).save();
    await CategoryRule(pattern: "netflix", categoryId: ids["Abos"]!, position: 2).save();
    for (final text in ["Baumarkt", "KINO Nord", "Eis", "Netflix"]) {
      await addExpense(-1, DateTime.now(), 9, description: text);
    }
    await state.reloadData();
    return state;
  }))!;
  Future<void> settle(WidgetTester tester, [int rounds = 50]) async {
    for (int i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }
  Future<List<Map<String, Object?>>> sql(WidgetTester tester, String text) async => (await tester.runAsync(() => query(text)))!;

  testWidgets("looks", (tester) async {
    final state = await prepare(tester);
    for (final (name, size, brightness, scale, pro) in [
      ("rules_phone_light", phone, Brightness.light, 1.0, true), ("rules_phone_dark", phone, Brightness.dark, 1.0, false),
      ("rules_small", smallPhone, Brightness.light, 1.6, true), ("rules_desktop", desktop, Brightness.light, 1.0, true),
    ]) {
      await pumpPage(tester, RulesPage(key: ValueKey(name), pro: pro), state, size: size, brightness: brightness, textScale: scale);
      await shoot(tester, name);
      if (!pro || size == smallPhone) continue;
      await tester.tap(find.textContaining("markt"));
      await settle(tester, 6);
      await shoot(tester, "${name}_editor");
      await tester.tap(find.byTooltip("Schließen"));
      await settle(tester, 8);
    }
  });

  testWidgets("files bookings without a category, pots stay out", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const RulesPage(pro: true), state);
    expect(find.textContaining("Pausiert"), findsOneWidget);
    await tester.tap(find.text("Buchungen ohne Kategorie zuordnen (2)"));
    await settle(tester);
    final rows = await sql(tester, "SELECT description, categoryId FROM expenses WHERE description IN ('Baumarkt', 'KINO Nord', 'Eis', 'Netflix') ORDER BY id");
    expect(rows.map((r) => r["categoryId"]), [ids["Lebensmittel"], ids["Freizeit"], -1, -1]);
    expect(find.text("Zugeordnete Buchungen: 2"), findsOneWidget);
    expect(find.textContaining("ohne Kategorie zuordnen"), findsNothing);
  });

  testWidgets("adds, changes and deletes a rule", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const RulesPage(pro: true), state);
    await tester.tap(find.text("Regel hinzufügen"));
    await settle(tester, 6);
    await tester.tap(find.text("Speichern"));
    await tester.pump();
    expect(find.text("Gib mindestens zwei Zeichen ein."), findsOneWidget);
    await tester.enterText(find.byType(TextField), "eis");
    await settle(tester, 6);
    expect(find.text("Passende Buchungen: 1"), findsWidgets);
    await tester.tap(find.byType(InputDecorator).last);
    await settle(tester, 6);
    expect(find.text("Abos"), findsNothing);
    await tester.tap(find.text("Freizeit"));
    await settle(tester, 6);
    await tester.tap(find.text("Buchungen ohne Kategorie zuordnen (1)"));
    await tester.pump();
    await tester.tap(find.text("Speichern"));
    await settle(tester);
    expect(state.categoryRules.last.pattern, "eis");
    expect((await sql(tester, "SELECT categoryId FROM expenses WHERE description = 'Eis'")).single["categoryId"], ids["Freizeit"]);

    await tester.tap(find.textContaining("„eis"));
    await settle(tester, 6);
    await tester.tap(find.text("Löschen"));
    await settle(tester);
    expect(state.categoryRules, hasLength(3));
    await tester.tap(find.text("Rückgängig"));
    await settle(tester);
    expect(state.categoryRules, hasLength(4));
  });

  testWidgets("dragging changes which rule wins", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const RulesPage(pro: true), state);
    final gesture = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_handle_rounded).at(1)));
    await tester.pump(const Duration(milliseconds: 200));
    for (int i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await gesture.up();
    await settle(tester);
    expect(state.categoryRules.map((r) => r.pattern), ["markt", "Kino", "netflix"]);
  });

  testWidgets("free users see their rules but cannot change them", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const RulesPage(pro: false), state);
    expect(find.textContaining("Pro-Version"), findsOneWidget);
    expect(find.text("Regel hinzufügen"), findsNothing);
    await tester.tap(find.textContaining("markt"));
    await settle(tester, 6);
    expect(find.text("Regel bearbeiten"), findsNothing);
  });

  testWidgets("counts large histories quickly", (tester) async {
    await prepare(tester);
    final usage = RuleUsage([for (int i = 0; i < 10000; i++) (text: "kartenzahlung laden $i in berlin", unassigned: i.isEven, count: 1)]);
    final watch = Stopwatch()..start();
    expect(usage.count(["Laden 1"]), greaterThan(1000));
    expect(watch.elapsedMilliseconds, lessThan(100));
  });
}
