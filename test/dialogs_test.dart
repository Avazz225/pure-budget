import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/widgets_shared/decimal_amount_field.dart';
import 'package:jne_household_app/widgets_shared/dialogs/auto_expense_dialog.dart' as auto_expense;
import 'package:jne_household_app/widgets_shared/dialogs/category_add_dialog.dart';
import 'package:jne_household_app/widgets_shared/dialogs/money_flow.dart';
import 'package:provider/provider.dart';

import 'helpers/fixtures.dart' hide addCategory;
import 'helpers/test_database.dart';

void main() {
  tearDown(tearDownTestDatabase);

  Future<BudgetState> prepare(WidgetTester tester, {required Future<void> Function() data}) async {
    // the test font is wider than any real one, which overflows some rows
    final report = FlutterError.onError!;
    FlutterError.onError = (details) {
      if (!"${details.exception}".contains("overflowed")) report(details);
    };
    addTearDown(() => FlutterError.onError = report);
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    return (await tester.runAsync(() async {
      await setUpTestDatabase();
      await data();
      return buildState();
    }))!;
  }

  Future<void> open(WidgetTester tester, BudgetState state, void Function(BuildContext) show) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BudgetState>.value(value: state),
        ChangeNotifierProvider<DesignState>(create: (_) => DesignState(
          layoutMainVertical: true, categoryMainStyle: 0, addExpenseStyle: 1, arcStyle: 0, arcPercent: 50, arcWidth: 0.8,
          arcSegmentsRounded: true, dialogSolidBackground: true, appBackgroundSolid: true, appBackground: 0,
          customBackgroundBlur: false, customBackgroundPath: "none", mainMenuStyle: 0, blurIntensity: 0.1, customGradient: "{}",
          intervalStyle: 0, goMobileBannerDismissed: false, liquidGlassMode: false, navBarStyle: 0,
        )),
      ],
      child: MaterialApp(home: Scaffold(body: Builder(builder: (context) => TextButton(onPressed: () => show(context), child: const Text("open"))))),
    ));
    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();
  }

  /// Taps and lets the real database work finish.
  Future<void> tapAndWait(WidgetTester tester, String key) async {
    await tester.tap(find.text(I18n.translate(key)).last);
    for (int i = 0; i < 80; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 3)));
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets("editing an auto expense under all accounts keeps its account", (tester) async {
    late int account;
    final ae = rule("monthly", "nthDayOfMonth", day: 15);
    final state = await prepare(tester, data: () async {
      account = await addAccount();
      ae.accountId = account;
      ae.id = await helper.genericInsert("autoexpenses", ae.toMap());
    });
    await open(tester, state, (context) => auto_expense.addOrEditAutoExpenseDialog(context, -1, expenseId: ae.id));
    await tapAndWait(tester, "save");
    expect((await tester.runAsync(() => query("SELECT accountId FROM autoexpenses")))!, [{"accountId": account}]);
  });

  testWidgets("a cancelled new category is not created", (tester) async {
    final state = await prepare(tester, data: () async {});
    await open(tester, state, (context) => addCategory(context, state.bankAccounts));
    await tester.enterText(find.byType(TextFormField).first, "New");
    await tester.enterText(find.byType(DecimalAmountField), "20");
    await tapAndWait(tester, "cancel");
    expect((await tester.runAsync(() => query("SELECT * FROM categories")))!, hasLength(1));
  });

  testWidgets("a money flow validates the amount and goes to another account", (tester) async {
    late int account;
    final state = await prepare(tester, data: () async => account = await addAccount(name: "Second"));
    await open(tester, state, (context) => addOrEditMoneyFlowDialog(context, -1));
    await tapAndWait(tester, "save");
    expect((await tester.runAsync(() => query("SELECT * FROM autoexpenses")))!, isEmpty);
    await tester.enterText(find.byType(TextFormField).first, "Rent");
    await tester.enterText(find.byType(DecimalAmountField), "25");
    await tapAndWait(tester, "save");
    expect((await tester.runAsync(() => query("SELECT accountId, receiverAccountId, amount FROM autoexpenses")))!, [{"accountId": -1, "receiverAccountId": account, "amount": 25.0}]);
  });
}
