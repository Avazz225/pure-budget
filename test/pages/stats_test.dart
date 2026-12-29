import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/pages/stats_page.dart';
import 'package:jne_household_app/widgets_shared/statistics/statistics_graph.dart';
import 'package:jne_household_app/widgets_shared/statistics/statistics_table.dart';

import '../helpers/fixtures.dart';
import '../helpers/sample_data.dart';
import '../helpers/screenshot.dart';
import '../helpers/test_database.dart';

void main() {
  tearDown(tearDownTestDatabase);

  Future<BudgetState> prepare(WidgetTester tester, Future<BudgetState> Function() data) async => (await tester.runAsync(() async {
    await setUpTestDatabase();
    return data();
  }))!;

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 40; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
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

  Future<void> tapText(WidgetTester tester, String key) async {
    await tap(tester, find.text(I18n.translate(key)).first);
  }

  List<ChartBar> bars(WidgetTester tester) => tester.widget<StatisticsGraph>(find.byType(StatisticsGraph)).bars;

  /// Six months; the fourth is over the income.
  Future<BudgetState> withOverspentMonth() async {
    await sampleState();
    final now = DateTime.now();
    await addExpense(-1, DateTime(now.year, now.month - 2, 9), 1300, description: "Urlaub");
    return buildState();
  }

  testWidgets("all four views work and keep their choice", (tester) async {
    final state = await prepare(tester, withOverspentMonth);
    await pumpPage(tester, const StatsPage(), state);
    await shoot(tester, "stats_month");
    expect(state.selectedStatisticIndex, 0);

    await tapText(tester, "history");
    expect(bars(tester), hasLength(6));
    expect(bars(tester).map((bar) => bar.flagged), [false, false, false, true, false, false]);
    expect(bars(tester)[3].parts.single.color, PBColors.light.danger);
    expect(bars(tester).last.parts.single.color, PBColors.light.accent);
    await shoot(tester, "stats_history");

    await tapText(tester, "byCategory");
    expect(state.selectedStatisticIndex, 3);
    expect(bars(tester).last.parts.length, greaterThan(4));
    await shoot(tester, "stats_history_category");

    await tapText(tester, "month");
    expect(state.selectedStatisticIndex, 2);
    await shoot(tester, "stats_month_category");

    // the page is built anew when the user comes back
    await pumpPage(tester, const SizedBox(), state);
    await pumpPage(tester, const StatsPage(), state);
    expect(find.text("Lebensmittel"), findsWidgets);
  });

  testWidgets("a tapped bar shows its values and a tapped category stands alone", (tester) async {
    final state = await prepare(tester, withOverspentMonth);
    state.selectedStatisticIndex = 3;
    await pumpPage(tester, const StatsPage(), state, size: const Size(393, 1500));
    expect(find.text(I18n.translate("tapBarHint")), findsOneWidget);
    final graph = tester.getRect(find.byType(StatisticsGraph));
    await tester.tapAt(Offset(graph.left + 50 + (graph.width - 50) * 3.5 / 6, graph.center.dy));
    await settle(tester);
    expect(find.text(I18n.translate("tapBarHint")), findsNothing);
    expect(find.textContaining("drüber"), findsWidgets);
    await shoot(tester, "stats_selected");

    await tap(tester, find.text("Mobilität").first);
    expect(bars(tester)[3].parts, hasLength(1));
    expect(bars(tester)[3].budget, 160);
    await shoot(tester, "stats_filter");
    await tap(tester, find.byTooltip(I18n.translate("close")));
    expect(bars(tester)[3].parts.length, greaterThan(4));
  });

  testWidgets("period and account filter reload the page", (tester) async {
    final state = await prepare(tester, withOverspentMonth);
    await pumpPage(tester, const StatsPage(), state);
    final before = bars(tester).last.semantics;
    await tap(tester, find.byTooltip(I18n.translate("previousPeriod")));
    expect(state.range, 1);
    expect(bars(tester).last.semantics, isNot(before));

    await tester.runAsync(() => state.updateFilter("${state.bankAccounts[1].id}"));
    await settle(tester);
    expect(bars(tester).last.semantics, contains("60,50"));
  });

  testWidgets("closing the page while it loads is quiet", (tester) async {
    final state = await prepare(tester, withOverspentMonth);
    await pumpPage(tester, const StatsPage(), state);
    await tester.runAsync(() => state.reloadData());
    await tester.pump();
    final errors = <String>[];
    final print = debugPrint;
    debugPrint = (message, {wrapWidth}) => errors.add(message ?? "");
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async => (await helper.database).close());
    await settle(tester);
    debugPrint = print;
    expect(tester.takeException(), isNull);
    expect(errors.where((line) => line.contains("Could not load")), isEmpty);
  });

  testWidgets("the table has every period", (tester) async {
    final state = await prepare(tester, withOverspentMonth);
    state.selectedStatisticIndex = 1;
    await pumpPage(tester, const StatsPage(), state);
    await tap(tester, find.byTooltip(I18n.translate("showTable")));
    expect(tester.widget<DataTable>(find.byType(DataTable)).rows, hasLength(6));
    await shoot(tester, "stats_table");
    await tapText(tester, "byCategory");
    expect(find.descendant(of: find.byType(StatisticsTable), matching: find.byType(ExpansionTile)), findsNWidgets(9));
  });

  testWidgets("no data, one month, 24 months and refunds", (tester) async {
    final now = DateTime.now();
    var state = await prepare(tester, () async {
      await clearIntervals();
      return buildState();
    });
    await pumpPage(tester, const StatsPage(), state);
    expect(find.text(I18n.translate("noExpenses")), findsOneWidget);
    await shoot(tester, "stats_empty");

    await tester.runAsync(() async {
      final id = await addInterval(-1, DateTime(now.year, now.month), DateTime(now.year, now.month + 1), income: 500);
      expect(id, greaterThan(0));
      await addExpense(-1, DateTime(now.year, now.month, 1), -80);
      await state.reloadData();
    });
    await settle(tester);
    await shoot(tester, "stats_refund");
    await tapText(tester, "history");
    expect(bars(tester), hasLength(1));
    await shoot(tester, "stats_single");

    await tester.runAsync(() async {
      final db = await helper.database;
      await clearIntervals();
      await db.delete("realizedBankaccounts");
      for (int back = 23; back >= 0; back--) {
        await addInterval(-1, DateTime(now.year, now.month - back), DateTime(now.year, now.month - back + 1), income: back > 9 ? 500 : 800);
        await addExpense(-1, DateTime(now.year, now.month - back, 1, 9), back == 12 ? -120 : 300 + (back * 137 % 400));
      }
      await state.reloadData();
      // a debug build loads the six periods of the free version
      state.budgetRanges = List.from(await helper.getIntervals(limit: 24, filter: "accountId = -1", order: "start DESC"));
      await state.updateRangeSelection(0);
    });
    await settle(tester);
    expect(bars(tester), hasLength(24));
    await shoot(tester, "stats_24");
    for (final scale in [1.0, 1.6]) {
      for (final language in ["de", "ja"]) {
        await pumpPage(tester, const StatsPage(), state, size: smallPhone, textScale: scale, language: language);
        await shoot(tester, "stats_small_${language}_$scale");
      }
    }
  });

  testWidgets("small, dark and wide", (tester) async {
    final state = await prepare(tester, withOverspentMonth);
    for (final mode in [0, 1, 2, 3]) {
      state.selectedStatisticIndex = mode;
      await pumpPage(tester, const SizedBox(), state);
      await pumpPage(tester, const StatsPage(), state, size: smallPhone, textScale: 1.6);
      await shoot(tester, "stats_320_$mode");
      await tester.drag(find.byType(ListView).first, const Offset(0, -600));
      await settle(tester);
      await shoot(tester, "stats_320_${mode}_b");
      await pumpPage(tester, const SizedBox(), state);
      await pumpPage(tester, const StatsPage(), state, brightness: Brightness.dark);
      await shoot(tester, "stats_dark_$mode");
      await pumpPage(tester, const SizedBox(), state);
      await pumpPage(tester, const StatsPage(), state, size: desktop);
      await shoot(tester, "stats_desktop_$mode");
    }
  });

  testWidgets("the chart can be read and stepped through", (tester) async {
    final handle = tester.ensureSemantics();
    final state = await prepare(tester, withOverspentMonth);
    state.selectedStatisticIndex = 1;
    await pumpPage(tester, const StatsPage(), state);
    final node = tester.getSemantics(find.bySemanticsLabel(RegExp("Diagramm")));
    expect(node.label, contains("Diagramm"));
    expect(node.value, contains("€"));
    tester.binding.performSemanticsAction(SemanticsActionEvent(type: SemanticsAction.decrease, nodeId: node.id, viewId: tester.view.viewId));
    await settle(tester);
    expect(tester.widget<StatisticsGraph>(find.byType(StatisticsGraph)).selected, 4);
    handle.dispose();
  });

}
