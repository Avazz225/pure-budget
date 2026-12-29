import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/pages/category_editor.dart';
import 'package:jne_household_app/pages/planning_page.dart';
import 'package:jne_household_app/widgets_shared/decimal_amount_field.dart';
import 'package:jne_household_app/widgets_shared/main/plan_widgets.dart';

import '../helpers/fixtures.dart';
import '../helpers/sample_data.dart';
import '../helpers/screenshot.dart';
import '../helpers/test_database.dart';

void main() {
  tearDown(tearDownTestDatabase);

  Future<BudgetState> sample(WidgetTester tester, {String filter = "*", Future<void> Function()? extra}) async => (await tester.runAsync(() async {
    await setUpTestDatabase();
    final state = await sampleState(filter: filter);
    if (extra != null) {
      await extra();
      await state.reloadData();
    }
    return state;
  }))!;

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 15)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    // a list that is still scrolling ignores taps
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(finder);
    await settle(tester);
  }

  /// Taps and waits for the database until the sheet has closed itself.
  Future<void> tapAndClose(WidgetTester tester, Finder finder) async {
    await tap(tester, finder);
    for (int i = 0; i < 200 && find.byType(SheetActions).evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(SheetActions), findsNothing);
    await settle(tester);
  }

  Finder text(String key) => find.text(I18n.translate(key));

  int idOf(BudgetState state, String name) => state.categories.firstWhere((c) => c.category == name).categoryId;

  Future<void> installments() async {
    final phone = rule("monthly", "lastBusinessDayOfMonth", amount: 29.9)..ratePayment = true..rateCount = 24..description = "Handy in Raten";
    await phone.save();
    for (int i = 1; i <= 7; i++) {
      await helper.genericInsert("expenses", {"accountId": -1, "categoryId": -1, "description": "Handy", "date": "2025-0$i-01 00:01:00", "amount": 29.9, "auto": 1, "autoId": phone.id});
    }
    await (rule("yearly", "2024-03-03T00:00:00", amount: 84)..description = "Vereinsbeitrag").save();
  }

  for (final (name, size, brightness, scale, language) in [
    ("phone-light", phone, Brightness.light, 1.0, "de"),
    ("phone-dark", phone, Brightness.dark, 1.0, "de"),
    ("small", smallPhone, Brightness.light, 1.6, "de"),
    ("ja", smallPhone, Brightness.light, 1.6, "ja"),
    ("desktop", desktop, Brightness.light, 1.0, "de"),
  ]) {
    testWidgets("shows both views, $name", (tester) async {
      final state = await sample(tester, extra: installments);
      await tester.runAsync(() => state.updateCategoryOptions(idOf(state, "Lebensmittel"), rollover: true));
      await pumpPage(tester, const PlanningPage(), state, size: size, brightness: brightness, textScale: scale, language: language);
      await settle(tester);
      await shoot(tester, "planning-categories-$name");
      await tap(tester, text("fixedCost").first);
      await shoot(tester, "planning-fixed-$name");
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -900));
      await settle(tester);
      await shoot(tester, "planning-forecast-$name");
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 3000));
      await settle(tester);
      await tap(tester, text("planAddFixed"));
      await tap(tester, text("ratePayment").last);
      await shoot(tester, "planning-fixed-editor-$name");
    });

    testWidgets("edits a pot, $name", (tester) async {
      final state = await sample(tester);
      await tester.runAsync(() => addExpense(-1, DateTime.now(), 12, category: idOf(state, "Freizeit")));
      await pumpPage(tester, const PlanningPage(), state, size: size, brightness: brightness, textScale: scale, language: language);
      final context = tester.element(find.byType(PlanningPage));
      showCategoryEditor(context, categoryId: idOf(state, "Abos"));
      await settle(tester);
      await shoot(tester, "category-pot-$name");
      await tap(tester, find.byIcon(Icons.close_rounded));
      showCategoryEditor(context, categoryId: idOf(state, "Freizeit"));
      await settle(tester);
      await shoot(tester, "category-fixed-$name");
      await tap(tester, text("dynamicPot").last);
      await shoot(tester, "category-to-pot-$name");
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -500));
      await settle(tester);
      await shoot(tester, "category-icons-$name");
    });
  }

  testWidgets("creates a category with icon and rollover", (tester) async {
    final state = await sample(tester);
    await pumpPage(tester, const PlanningPage(), state);
    await tap(tester, text("newCategory"));
    await tap(tester, text("save"));
    expect(text("nameRequired"), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, "Haustier");
    await tester.enterText(find.byType(DecimalAmountField), "42,5");
    await tap(tester, find.byType(Switch));
    await tapAndClose(tester, text("save"));
    final id = idOf(state, "Haustier");
    expect(state.categories.firstWhere((c) => c.categoryId == id).budget, 42.5);
    expect(state.categoryOptions[id]!.icon, "pets");
    expect(state.categoryOptions[id]!.rolloverSince, isNotNull);
    expect(state.rawCategories.any((c) => c.category.id == id), isTrue);
  });

  testWidgets("creates a pot under a single account", (tester) async {
    final state = await sample(tester);
    final other = state.bankAccounts.firstWhere((a) => a.name == "Haushaltskonto").id!;
    await tester.runAsync(() async {
      state.settings.filterBudget = "$other";
      await state.reloadData();
    });
    await pumpPage(tester, const PlanningPage(), state);
    await tap(tester, text("newCategory"));
    await tester.enterText(find.byType(TextFormField).first, "Kredite");
    await tap(tester, text("dynamicPot").last);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    await tapAndClose(tester, text("save"));
    final id = idOf(state, "Kredite");
    expect(state.bookableCategories.any((c) => c.categoryId == id), isFalse);
    expect((await tester.runAsync(() => query("SELECT budget FROM categoryBudgets WHERE categoryId = ? AND accountId = -1", [id])))!, [{"budget": 0.01}]);
  });

  testWidgets("asks what to do with manual bookings before it becomes a pot", (tester) async {
    final state = await sample(tester);
    final id = idOf(state, "Lebensmittel");
    await pumpPage(tester, const PlanningPage(), state);
    await tap(tester, find.text("Lebensmittel"));
    await tap(tester, text("dynamicPot").last);
    await tap(tester, text("save"));
    expect(text("planChoose"), findsOneWidget);
    expect(state.categoryOptions[id]!.fixedOnly, isFalse);

    await tap(tester, find.byType(DropdownButtonFormField<int>));
    await tap(tester, find.text(I18n.translate("planMoveTo", placeholders: {"name": "Freizeit"})).last);
    await tapAndClose(tester, text("save"));
    expect(state.categoryOptions[id]!.fixedOnly, isTrue);
    expect(state.categories.firstWhere((c) => c.categoryId == id).spent, 0);
  });

  testWidgets("deletes a category after asking", (tester) async {
    final state = await sample(tester);
    final id = idOf(state, "Abos");
    await pumpPage(tester, const PlanningPage(), state);
    await tap(tester, find.text("Abos"));
    await tap(tester, text("delete"));
    await tapAndClose(tester, text("delete").last);
    expect(state.categories.any((c) => c.categoryId == id), isFalse);
    expect(state.categoryOptions.containsKey(id), isFalse);
  });

  testWidgets("reorders categories", (tester) async {
    final state = await sample(tester);
    await pumpPage(tester, const PlanningPage(), state, size: const Size(393, 1400));
    final before = state.categories.map((c) => c.category).toList();
    final gesture = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_handle_rounded).first));
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 500));
    await gesture.up();
    await settle(tester);
    expect(state.categories.take(2).map((c) => c.category), [before[1], before[0]]);
    await tester.runAsync(state.reloadData);
    expect(state.categories.take(2).map((c) => c.category), [before[1], before[0]]);
    expect(state.rawCategories.first.category.name, before[1]);
  });

  testWidgets("adds, moves and deletes a fixed cost", (tester) async {
    final state = await sample(tester);
    final subs = idOf(state, "Abos");
    await pumpPage(tester, const PlanningPage(), state);
    await tap(tester, text("fixedCost").first);
    await tap(tester, text("planAddFixed"));
    await tester.enterText(find.byType(TextFormField).first, "Zeitung");
    await tester.enterText(find.byType(DecimalAmountField), "9,99");
    await tapAndClose(tester, text("save"));
    final added = state.autoExpenses.firstWhere((r) => r.description == "Zeitung");
    expect((added.categoryId, added.amount, added.accountId, added.bookingPrinciple), (-1, 9.99, -1, "monthStart"));

    await tap(tester, find.text("Zeitung"));
    await tap(tester, text("unassigned").last);
    await tap(tester, find.text("Abos").last);
    await tapAndClose(tester, text("save"));
    expect(state.autoExpenses.firstWhere((r) => r.id == added.id).categoryId, subs);

    await tap(tester, find.text("Zeitung").first);
    await tap(tester, text("delete"));
    await tapAndClose(tester, text("delete").last);
    expect(state.autoExpenses.any((r) => r.id == added.id), isFalse);
  });

  testWidgets("keeps every option of an installment plan", (tester) async {
    final state = await sample(tester, extra: () async {
      await (rule("monthly", "nthBusinessDayOfMonth", day: 3, amount: 50)..description = "Sofa"..ratePayment = true..rateCount = 10..firstRateAmount = 80.5..lastRateAmount = 20).save();
    });
    final before = state.autoExpenses.firstWhere((r) => r.description == "Sofa").toMap();
    await pumpPage(tester, const PlanningPage(), state);
    await tap(tester, text("fixedCost").first);
    await tap(tester, find.text("Sofa"));
    await tapAndClose(tester, text("save"));
    expect(state.autoExpenses.firstWhere((r) => r.description == "Sofa").toMap(), before);
  });

  testWidgets("without Pro the forecast is a teaser", (tester) async {
    final state = await sample(tester);
    await pumpPage(tester, const ForecastView(pro: false), state);
    expect(find.byType(ProHint), findsOneWidget);
    expect(text("planProjected"), findsNothing);
    await shoot(tester, "planning-teaser");
  });

  testWidgets("an earlier period leads back to the running one", (tester) async {
    final state = await sample(tester);
    await tester.runAsync(() => state.updateRangeSelection(2));
    await pumpPage(tester, const PlanningPage(), state);
    expect(text("planUnplanned"), findsNothing);
    await tap(tester, text("currentRange"));
    await settle(tester);
    expect(state.range, 0);
    expect(text("planUnplanned"), findsOneWidget);
  });

  testWidgets("the last row ends above the navigation", (tester) async {
    final state = await sample(tester);
    await pumpPage(tester, const MediaQuery(data: MediaQueryData(size: phone, padding: EdgeInsets.only(bottom: 120)), child: PlanningPage()), state);
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -3000));
    await settle(tester);
    expect(tester.getRect(find.byType(PlanRow).last).bottom, lessThanOrEqualTo(phone.height - 120));
  });
}
