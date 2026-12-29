import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/design/category_icons.dart';
import 'package:jne_household_app/services/auto_booking.dart';
import 'package:jne_household_app/services/forecast.dart';

import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

void main() {
  final now = DateTime(2026, 4, 10, 12);
  final april = (DateTime(2026, 4), DateTime(2026, 5));
  late int rent;

  setUp(() async {
    await setUpTestDatabase();
    await clearIntervals();
    await helper.genericUpdate("bankaccounts", {"id": -1, "income": 1000.0, "balance": 0.0});
    await addInterval(-1, april.$1, april.$2, income: 1000);
    rent = await addCategory("Rent", budgets: {-1: 500});
  });
  tearDown(tearDownTestDatabase);

  Future<void> addRule(String mode, String principle, {int day = 1, double amount = 50, int account = -1, bool flow = false, int receiver = -1}) async {
    final ae = rule(mode, principle, day: day, amount: amount, category: flow ? -1 : rent, account: account)..moneyFlow = flow..receiverAccountId = receiver;
    ae.id = await helper.genericInsert("autoexpenses", ae.toMap());
    final intervals = await helper.getIntervals(filter: "accountId = ?", filterArgs: [account]);
    await createBookings(ae, intervals.first, await helper.database, startIsInterval: true, now: now);
  }

  test("what is left minus the planned fixed costs", () async {
    await addExpense(-1, DateTime(2026, 4, 5), 100, category: rent);
    await addRule("monthly", "nthDayOfMonth", day: 5, amount: 40);
    await addRule("monthly", "nthDayOfMonth", day: 20, amount: 60);
    await addExpense(-1, DateTime(2026, 4, 25), 15, category: rent); // planned by hand
    final forecast = (await Forecast.load(await buildState(), now: now))!;
    expect(forecast.left, 860);
    expect(forecast.period.map((b) => (b.date.day, b.amount)), [(20, 60.0)]);
    expect(forecast.other, 15);
    expect(forecast.projected, 785);
  });

  test("the next 30 and 90 days join bookings and rules without a gap or a double", () async {
    await addRule("monthly", "nthDayOfMonth", day: 20, amount: 60);
    await addRule("yearly", "2020-06-01T00:00:00", amount: 200);
    final forecast = (await Forecast.load(await buildState(), now: now))!;
    expect(forecast.within(30).map((b) => (b.date.month, b.date.day)), [(4, 20)]);
    expect(forecast.ahead.map((b) => (b.date.month, b.date.day, b.amount)), [(4, 20, 60.0), (5, 20, 60.0), (6, 1, 200.0), (6, 20, 60.0)]);
  });

  test("a single booking changed by hand counts as it is", () async {
    await addRule("monthly", "nthDayOfMonth", day: 20, amount: 60);
    await (await helper.database).update("expenses", {"amount": 75.0});
    final forecast = (await Forecast.load(await buildState(), now: now))!;
    expect(Forecast.sum(forecast.period), 75);
    expect(forecast.ahead.map((b) => b.amount), [75.0, 60.0, 60.0]);
  });

  test("respects the account and does not count money flows as fixed costs", () async {
    final other = await addAccount(income: 300);
    await addInterval(other, april.$1, april.$2, income: 300);
    await addRule("monthly", "nthDayOfMonth", day: 20, amount: 60);
    await addRule("monthly", "nthDayOfMonth", day: 21, amount: 30, account: other);
    await addRule("monthly", "nthDayOfMonth", day: 22, amount: 100, flow: true, receiver: other);

    final all = (await Forecast.load(await buildState(), now: now))!;
    expect((all.left, Forecast.sum(all.period), all.other, all.projected), (1300, 90, 0, 1210));
    expect(all.ahead.map((b) => b.amount), isNot(contains(100)));

    // the money leaves this account, but it is no fixed cost
    final one = (await Forecast.load(await buildState("-1"), now: now))!;
    expect((Forecast.sum(one.period), one.other, one.projected), (60, 100, 840));

    final second = (await Forecast.load(await buildState("$other"), now: now))!;
    expect((second.left, second.projected), (400, 370));
  });

  test("the next booking and the fixed share", () async {
    final monthly = rule("monthly", "nthDayOfMonth", day: 10, amount: 20);
    expect(nextBooking(monthly, now), DateTime(2026, 5, 10, 0, 1));
    expect(nextBooking(rule("yearly", "2024-04-09T00:00:00"), now), DateTime(2027, 4, 9, 0, 1));
    expect(nextBooking(rule("yearly", "broken"), now), isNull);
    final range = (await buildState()).budgetRanges.first;
    expect(fixedCostsIn(range, [monthly, rule("weekly", "mon", amount: 5)]), 40);
  });

  test("installments end in the forecast too", () async {
    final plan = rule("monthly", "nthDayOfMonth", day: 20, amount: 60, category: rent)..ratePayment = true..rateCount = 3..firstRateAmount = 10..lastRateAmount = 25;
    plan.id = await helper.genericInsert("autoexpenses", plan.toMap());
    await createBookings(plan, (await helper.getIntervals(filter: "accountId = ?", filterArgs: [-1])).first, await helper.database, startIsInterval: true, now: now);
    final forecast = (await Forecast.load(await buildState(), now: now))!;
    expect(forecast.ahead.map((b) => (b.date.month, b.amount)), [(4, 10.0), (5, 60.0), (6, 25.0)]);
    expect(nextBooking(plan, now, booked: 2), DateTime(2026, 4, 20, 0, 1));
    expect(nextBooking(plan, now, booked: 3), isNull);
    final range = (await buildState()).budgetRanges.first;
    expect(fixedCostsIn(range, [plan]), 10);
    expect(fixedCostsIn(range, [plan], booked: {plan.id!: 3}), 0);
  });

  test("installments are counted up to now", () async {
    await addRule("daily", "", amount: 1);
    final counts = await bookedBefore(now);
    expect(counts.values.single, 10);

  });

  test("the icon fits the name", () {
    for (final (name, icon) in const [
      ("Lebensmittel", "basket"), ("Autoversicherung", "insurance"), ("Auto", "car"), ("Miete", "home"), ("Strom", "bolt"), ("Abos", "subscriptions"),
      ("Haustier", "pets"), ("Groceries", "basket"), ("Rent", "home"), ("食費", "basket"), ("Mobilität", "car"), ("Freizeit", "ticket"), ("Internet", "wifi"), ("Bücher", "book"),
      ("Xyz", null),
    ]) {
      expect(guessCategoryIcon(name), icon, reason: name);
    }
  });
}
