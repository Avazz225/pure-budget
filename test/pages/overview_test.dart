import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/pages/overview_page.dart';
import 'package:jne_household_app/widgets_shared/home/category_bookings.dart';
import 'package:jne_household_app/widgets_shared/home/overview_chart.dart';
import 'package:jne_household_app/widgets_shared/home/period.dart';
import 'package:provider/provider.dart';

import '../helpers/sample_data.dart';
import '../helpers/screenshot.dart';
import '../helpers/test_database.dart';

void main() {
  tearDown(tearDownTestDatabase);

  Future<BudgetState> prepare(WidgetTester tester) async => (await tester.runAsync(() async {
    await setUpTestDatabase();
    final state = await sampleState();
    await state.updateAvailableBudget(true);
    return state;
  }))!;

  /// Every query needs a turn of the real event loop.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 50; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 25));
    }
  }

  double spent(BudgetState state) => state.categories.fold(0.0, (sum, c) => sum + c.spent);

  test("a period knows its days, also over the change to summer time", () {
    final march = PBInterval({"accountId": -1, "start": DateTime(2026, 3), "end": DateTime(2026, 4)});
    expect(march.days, 31);
    expect(march.lastDay, DateTime(2026, 3, 31));
    expect(march.daysLeft(DateTime(2026, 3, 31, 23, 59)), 1);
    expect(march.daysLeft(DateTime(2026, 3, 1, 8)), 31);
    expect(march.contains(DateTime(2026, 4)), isFalse);
  });

  testWidgets("a period is called by its month or by its days", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const OverviewPage(), state);
    PBInterval range(DateTime start, DateTime end) => PBInterval({"accountId": -1, "start": start, "end": end});
    final now = DateTime(2026, 12, 29);
    expect(range(DateTime(2026, 12), DateTime(2027)).label(now: now), "Dezember");
    expect(range(DateTime(2025, 12), DateTime(2026)).label(now: now), "Dezember 2025");
    expect(range(DateTime(2026, 11, 15), DateTime(2026, 12, 15)).label(now: now), "15. Nov. – 14. Dez.");
  });

  testWidgets("the big number is what is left and a tap shows what was spent", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const OverviewPage(), state);
    final left = formatMoney(state.totalBudget - spent(state), "€");
    expect(find.text(left), findsOneWidget);
    await tester.tap(find.text(left));
    await settle(tester);
    expect(state.settings.showAvailableBudget, isFalse);
    expect(find.text(I18n.translate("labelSpent")), findsOneWidget);
  });

  testWidgets("the arrows change the period", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const OverviewPage(), state);
    await tester.tap(find.byTooltip(I18n.translate("previousPeriod")));
    await settle(tester);
    expect(state.range, 1);
    expect(find.text(I18n.translate("perDayAverage")), findsOneWidget);
    await shoot(tester, "overview_past");
    await tester.tap(find.byTooltip(I18n.translate("selectInterval")));
    await settle(tester);
    await shoot(tester, "overview_periods");
    await tester.tap(find.text(I18n.translate("currentRange")));
    await settle(tester);
    expect(state.range, 0);
  });

  testWidgets("overspending is said in words", (tester) async {
    final state = await prepare(tester);
    state.totalBudget = 1000;
    await pumpPage(tester, const OverviewPage(), state, brightness: Brightness.dark);
    expect(find.text(I18n.translate("overBudget")), findsOneWidget);
    expect(find.byIcon(Icons.error_rounded), findsWidgets);
    await shoot(tester, "overview_over");
  });

  testWidgets("only the iPhone has a + per row and dynamic pots have none", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const OverviewPage(), state, size: const Size(393, 1400));
    Finder plus(String name) => find.byTooltip(I18n.translate("bookInto", placeholders: {"category": name}));
    expect(plus("Freizeit"), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pumpPage(tester, const OverviewPage(), state, size: const Size(393, 1400), platform: TargetPlatform.iOS);
    expect(plus("Freizeit"), findsOneWidget);
    expect(plus("Abos"), findsNothing);
    await tester.tap(plus("Freizeit"));
    await settle(tester);
    expect(find.byIcon(Icons.backspace_outlined), findsOneWidget);
  });

  testWidgets("a category opens its bookings, in a pane when there is room", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const OverviewPage(), state);
    await tester.ensureVisible(find.text("Freizeit"));
    await tester.tap(find.text("Freizeit"));
    await settle(tester);
    expect(find.text("Kino"), findsOneWidget);
    await shoot(tester, "overview_sheet");
    await tester.pumpWidget(const SizedBox());
    await pumpPage(tester, const OverviewPage(), state, size: desktop);
    await tester.tap(find.text("Abos").first);
    await settle(tester);
    expect(find.descendant(of: find.byType(CategoryBookings), matching: find.text(I18n.translate("dynamicPotNoManual"))), findsOneWidget);
  });

  testWidgets("every look of the customization fits", (tester) async {
    final state = await prepare(tester);
    for (final (size, scale) in [(phone, 1.0), (smallPhone, 1.6), (desktop, 1.0)]) {
      await tester.pumpWidget(const SizedBox());
      await pumpPage(tester, const OverviewPage(), state, size: size, textScale: scale, platform: TargetPlatform.iOS);
      final design = tester.element(find.byType(OverviewPage)).read<DesignState>();
      Future<void> look(String name, {int arc = 0, int tile = 0, int add = 1, int interval = 0, bool vertical = true, double percent = 50}) async {
        design
          ..arcStyle = arc
          ..categoryMainStyle = tile
          ..addExpenseStyle = add
          ..arcPercent = percent
          ..layoutMainVertical = vertical;
        await tester.runAsync(() => design.updateIntervalStyle(interval));
        await settle(tester);
        await shoot(tester, "look_${size.width.round()}_$name");
      }

      await look("bar", arc: 1, tile: 1, add: 2);
      expect(find.byType(OverviewBar), findsOneWidget);
      await look("none", arc: 2, tile: 2, add: 0, interval: 1);
      expect(find.byType(OverviewArc), findsNothing);
      await look("circle", arc: 3, tile: 4, percent: 100);
      expect(find.byType(OverviewArc), findsOneWidget);
      await look("flat", arc: 3, tile: 3, percent: 25, vertical: false);
      await look("aside", arc: 1, vertical: false);
    }
  });
}
