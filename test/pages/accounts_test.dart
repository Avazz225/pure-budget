import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/pages/accounts_page.dart';
import 'package:jne_household_app/services/account_overview.dart';
import 'package:jne_household_app/widgets_shared/decimal_amount_field.dart';

import '../helpers/fixtures.dart';
import '../helpers/sample_data.dart';
import '../helpers/screenshot.dart';
import '../helpers/test_database.dart';

void main() {
  tearDown(tearDownTestDatabase);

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

  Future<BudgetState> prepare(WidgetTester tester) async => (await tester.runAsync(() async {
    await setUpTestDatabase();
    final state = await sampleState();
    await state.addAutoExpense(rule("monthly", "monthStart", amount: 300)..moneyFlow = true..description = "Haushaltsgeld"..receiverAccountId = state.bankAccounts[1].id!);
    return state;
  }))!;

  Future<void> tapText(WidgetTester tester, String key) async {
    await tap(tester, find.text(I18n.translate(key)).last);
  }

  testWidgets("shows accounts, card and money flows", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const AccountsPage(), state);
    expect(find.text("Girokonto"), findsOneWidget);
    expect(find.textContaining("Bekommt 300\u00A0€ aus Girokonto"), findsOneWidget);
    expect(find.text("Girokonto → Haushaltskonto"), findsOneWidget);
    await shoot(tester, "accounts");
    await pumpPage(tester, const AccountsPage(), state, brightness: Brightness.dark);
    await shoot(tester, "accounts_dark");
    await pumpPage(tester, const AccountsPage(), state, size: smallPhone, textScale: 1.6);
    await shoot(tester, "accounts_320");
    await pumpPage(tester, const AccountsPage(), state, size: smallPhone, textScale: 1.6, language: "ja");
    await pumpPage(tester, const AccountsPage(), state, size: desktop);
    await shoot(tester, "accounts_desktop");
    await tap(tester, find.text("Kreditkarte"));
    expect(find.text("Tanken"), findsWidgets);
    expect(find.text("Wocheneinkauf"), findsNothing);
  });

  testWidgets("a transfer books both accounts", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const AccountsPage(), state, size: smallPhone, textScale: 1.6);
    await tester.scrollUntilVisible(find.text(I18n.translate("transferMoney")), 100);
    await tapText(tester, "transferMoney");
    await shoot(tester, "accounts_transfer");
    final field = tester.widget<TextField>(find.descendant(of: find.byType(DecimalAmountField), matching: find.byType(TextField)));
    expect(field.keyboardType, const TextInputType.numberWithOptions(decimal: true));
    await tapText(tester, "transferMoney");
    expect((await tester.runAsync(() => query("SELECT * FROM expenses WHERE description LIKE '%an%konto' AND categoryId = -1 AND auto = 0")))!, isEmpty);
    await tester.enterText(find.byType(DecimalAmountField), "12,50");
    await tapText(tester, "transferMoney");
    final rows = (await tester.runAsync(() => query("SELECT accountId, amount FROM expenses ORDER BY id DESC LIMIT 2")))!;
    expect(rows, [{"accountId": state.bankAccounts[1].id, "amount": -12.5}, {"accountId": -1, "amount": 12.5}]);
  });

  testWidgets("editing keeps card settings and reset day, the default account stays", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const AccountsPage(), state, size: const Size(393, 1000));
    await tap(tester, find.text("Girokonto").first);
    await shoot(tester, "accounts_edit_default");
    expect(find.text(I18n.translate("delete")), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text("2400,00"), findsOneWidget);
    await tapText(tester, "save");
    expect((await tester.runAsync(() => query("SELECT income, balance, name FROM bankaccounts WHERE id = -1")))!, [{"income": 2400.0, "balance": 1842.3, "name": "Girokonto"}]);

    await tap(tester, find.text("Kreditkarte"));
    await shoot(tester, "accounts_edit_card");
    await tapText(tester, "monthStart");
    await tap(tester, find.text(I18n.translate("nthDayOfMonth", placeholders: {"day": "x"})).last);
    await tester.enterText(find.byType(TextFormField).last, "40");
    await tapText(tester, "save");
    expect(find.text("Zahl von 1 bis 31"), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).last, "28");
    await tapText(tester, "save");
    expect((await tester.runAsync(() => query("SELECT isCreditCard, refillsFrom, budgetResetPrinciple, budgetResetDay FROM bankaccounts WHERE name = 'Kreditkarte'")))!,
      [{"isCreditCard": 1, "refillsFrom": -1, "budgetResetPrinciple": "nthDayOfMonth", "budgetResetDay": 28}]);

    await tap(tester, find.text("Haushaltskonto"));
    await tapText(tester, "delete");
    await tapText(tester, "delete");
    expect(state.bankAccounts.map((account) => account.name), isNot(contains("Haushaltskonto")));
    expect(state.moneyFlows, isEmpty);
  });

  testWidgets("a money flow is edited and deleted", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const AccountsPage(), state, size: const Size(393, 1000));
    await tap(tester, find.text("Haushaltsgeld"));
    await shoot(tester, "accounts_flow");
    await tester.enterText(find.byType(DecimalAmountField), "250");
    await tapText(tester, "save");
    expect(state.moneyFlows.single.amount, 250);
    expect(state.moneyFlows.single.accountId, -1);
    await tap(tester, find.text("Haushaltsgeld"));
    await tapText(tester, "delete");
    await tapText(tester, "delete");
    expect(state.moneyFlows, isEmpty);
  });

  test("open card amount and latest bookings do not include what is ahead", () async {
    await setUpTestDatabase();
    await clearIntervals();
    final card = await addAccount(name: "Card", card: 1);
    await addInterval(card, DateTime(2026, 11), DateTime(2026, 12));
    await addExpense(card, DateTime(2026, 10, 30), 5);
    await addExpense(card, DateTime(2026, 11, 3), 20);
    await addExpense(card, DateTime(2026, 11, 20), 40);
    final now = DateTime(2026, 11, 10);
    final overview = await AccountOverview.load(await buildState(), now: now);
    expect(overview.openCardAmounts, {card: 20.0});
    expect((await AccountOverview.latestBookings(card, now: now)).map((e) => e.amount), [20.0, 5.0]);
  });
}
