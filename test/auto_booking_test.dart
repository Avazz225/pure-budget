import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/auto_booking.dart';

import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

PBInterval _interval(DateTime start, DateTime end) => PBInterval({"start": start, "end": end, "accountId": -1});

List<String> _days(String mode, String principle, DateTime start, DateTime end, {int day = 1}) =>
    bookingDates(rule(mode, principle, day: day), _interval(start, end)).map((d) => formatForSqlite(d).substring(0, 10)).toList();

Future<List<String>> _booked(int? id) async =>
    (await query("SELECT date, amount FROM expenses WHERE autoId = ? ORDER BY date", [id])).map((e) => "${"${e["date"]}".substring(0, 10)} ${e["amount"]}").toList();

void main() {
  setUp(setUpTestDatabase);
  tearDown(tearDownTestDatabase);

  group("booking dates", () {
    test("weekly books every week including the first day", () {
      expect(_days("weekly", "mon", DateTime(2026, 6), DateTime(2026, 7)), ["2026-06-01", "2026-06-08", "2026-06-15", "2026-06-22", "2026-06-29"]);
    });

    test("daily books every day, also when the clocks change", () {
      expect(_days("daily", "", DateTime(2026, 6), DateTime(2026, 7)), hasLength(30));
      for (final month in [3, 10]) {
        expect(_days("daily", "", DateTime(2026, month), DateTime(2026, month + 1)).toSet(), hasLength(31));
      }
    });

    test("a day the month lacks falls on its last day", () {
      expect(_days("monthly", "nthDayOfMonth", DateTime(2026, 2), DateTime(2026, 3), day: 31), ["2026-02-28"]);
      expect(_days("monthly", "nthDayOfMonth", DateTime(2026, 4), DateTime(2026, 5), day: 31), ["2026-04-30"]);
      expect(_days("monthly", "nthDayOfMonth", DateTime(2026, 5), DateTime(2026, 6), day: 31), ["2026-05-31"]);
    });

    test("every principle stays inside its month for every day", () {
      for (final principle in ["nthDayOfMonth", "nthLastDayOfMonth", "nthBusinessDayOfMonth", "nthLastBusinessDayOfMonth"]) {
        for (int month = 1; month <= 12; month++) {
          for (int day = 1; day <= 31; day++) {
            expect(bookingDate(2026, month, day, principle).month, month, reason: "$principle $day");
          }
        }
      }
    });

    test("yearly works in an interval across the end of the year", () {
      expect(_days("yearly", "2025-01-10", DateTime(2026, 12, 25), DateTime(2027, 1, 25)), ["2027-01-10"]);
      expect(_days("yearly", "2025-12-28", DateTime(2026, 12, 25), DateTime(2027, 1, 25)), ["2026-12-28"]);
      expect(_days("yearly", "2025-06-10", DateTime(2026, 12, 25), DateTime(2027, 1, 25)), isEmpty);
    });
  });

  group("installments", () {
    AutoExpense plan(int count, {double? first, double? last, String mode = "monthly", String principle = "nthDayOfMonth"}) =>
      rule(mode, principle, day: 15)..ratePayment = true..rateCount = count..firstRateAmount = first..lastRateAmount = last;

    Future<void> run(AutoExpense ae, int from, int to) async {
      for (int month = from; month <= to; month++) {
        final id = await addInterval(-1, DateTime(2026, month), DateTime(2026, month + 1));
        final interval = (await helper.getIntervals(filter: "id = ?", filterArgs: [id])).first;
        await createBookings(ae, interval, await helper.database, startIsInterval: true, now: DateTime(2026, month));
      }
    }

    setUp(clearIntervals);

    test("stop after the last one, with their own first and last amount", () async {
      final ae = plan(4, first: 80, last: 20.5);
      ae.id = await helper.genericInsert("autoexpenses", ae.toMap());
      await run(ae, 1, 7);
      expect(await _booked(ae.id), ["2026-01-15 80.0", "2026-02-15 50.0", "2026-03-15 50.0", "2026-04-15 20.5"]);
    });

    test("stop in the middle of an interval", () async {
      final ae = plan(3, mode: "weekly", principle: "mon", last: 1);
      ae.id = await helper.genericInsert("autoexpenses", ae.toMap());
      await run(ae, 6, 7);
      expect(await _booked(ae.id), ["2026-06-01 50.0", "2026-06-08 50.0", "2026-06-15 1.0"]);
    });

    test("a plan that ran too long keeps its bookings and gets no more", () async {
      final ae = plan(2);
      ae.id = await helper.genericInsert("autoexpenses", {...ae.toMap(), "ratePayment": 0});
      await run(ae..ratePayment = false, 1, 4);
      await helper.genericUpdate("autoexpenses", (ae..ratePayment = true).toMap());
      await run(ae, 5, 6);
      expect(await _booked(ae.id), hasLength(4));
    });

    test("a doubled booking counts once", () async {
      final ae = plan(3);
      ae.id = await helper.genericInsert("autoexpenses", ae.toMap());
      await run(ae, 1, 1);
      final first = Map.of((await query("SELECT * FROM expenses")).single)..remove("id");
      await helper.genericInsert("expenses", first);
      await run(ae, 2, 5);
      expect((await _booked(ae.id)).toSet(), {"2026-01-15 50.0", "2026-02-15 50.0", "2026-03-15 50.0"});
    });

    test("editing keeps the count, more installments continue, one amount can be switched off", () async {
      final ae = plan(3, last: 5);
      ae.id = await helper.genericInsert("autoexpenses", ae.toMap());
      await run(ae, 1, 3);
      final now = DateTime(2026, 3, 10);
      await ae.save(now: now);
      expect(await _booked(ae.id), ["2026-01-15 50.0", "2026-02-15 50.0", "2026-03-15 5.0"]);
      ae.lastRateAmount = null;
      await ae.save(now: now);
      expect((await helper.getAutoExpenses()).single.lastRateAmount, isNull);
      expect((await _booked(ae.id)).last, "2026-03-15 50.0");
      ae.rateCount = 4;
      await ae.save(now: now);
      await run(ae, 4, 6);
      expect(await _booked(ae.id), hasLength(4));
    });

    test("without a count or as a normal rule nothing ends", () async {
      final ae = plan(0);
      ae.id = await helper.genericInsert("autoexpenses", ae.toMap());
      await run(ae, 1, 5);
      expect(await _booked(ae.id), hasLength(5));
      expect((plan(2)..ratePayment = false).amountAfter(9), 50);
      expect(plan(1, first: 3, last: 4).amountAfter(0), 3);
    });
  });

  group("booking", () {
    final now = DateTime(2026, 6, 10, 12);
    late int account;
    setUp(() async {
      account = await addAccount();
      await addInterval(account, DateTime(2026, 6), DateTime(2026, 7));
      // a newer interval of another account must not be used
      await addInterval(-1, DateTime(2027, 1), DateTime(2027, 2));
    });

    test("editing replaces what is ahead and keeps the past", () async {
      final ae = rule("weekly", "mon", account: account);
      await ae.save(now: DateTime(2026, 6, 1, 12));
      expect(await _booked(ae.id), hasLength(5));
      ae.amount = 7;
      await ae.save(now: now);
      expect(await _booked(ae.id), ["2026-06-01 50.0", "2026-06-08 50.0", "2026-06-15 7.0", "2026-06-22 7.0", "2026-06-29 7.0"]);
    });

    test("saving twice on the booking day does not duplicate", () async {
      final ae = rule("monthly", "nthDayOfMonth", day: 10, account: account);
      await ae.save(now: now);
      await ae.save(now: now);
      expect(await _booked(ae.id), ["2026-06-10 50.0"]);
    });

    test("category and account changes move the upcoming bookings", () async {
      final category = await addCategory("c");
      final ae = rule("monthly", "nthDayOfMonth", day: 20, account: account);
      await ae.save(now: now);
      ae.categoryId = category;
      await ae.save(now: now);
      expect(await query("SELECT categoryId FROM expenses WHERE autoId = ?", [ae.id]), [{"categoryId": category}]);

      final other = await addAccount(name: "B");
      await addInterval(other, DateTime(2026, 6), DateTime(2026, 7));
      ae.accountId = other;
      await ae.save(now: now);
      expect(await query("SELECT accountId FROM expenses WHERE autoId = ?", [ae.id]), [{"accountId": other}]);
    });

    test("deleting keeps the past, whatever account the caller passes", () async {
      final ae = rule("weekly", "mon", account: account);
      await ae.save(now: DateTime(2026, 6, 1, 12));
      ae.accountId = -1;
      await ae.delete(now: now);
      expect(await _booked(ae.id), ["2026-06-01 50.0", "2026-06-08 50.0"]);
      expect(await query("SELECT * FROM realizedAutoexpenses"), isEmpty);
    });

    test("a new rule does not take over the history of a deleted one", () async {
      final first = rule("weekly", "mon", account: account);
      await first.save(now: DateTime(2026, 6, 1, 12));
      await first.delete(now: now);
      final second = rule("weekly", "mon", account: account);
      await second.save(now: now);
      expect(second.id, isNot(first.id));
      expect(await _booked(second.id), hasLength(3));
    });

    test("an interval is booked once, also when it is processed again", () async {
      final ae = rule("weekly", "mon", account: account);
      ae.id = await helper.genericInsert("autoexpenses", ae.toMap());
      final PBInterval interval = (await helper.getIntervals(filter: "accountId = ?", filterArgs: [account])).first;
      for (int i = 0; i < 2; i++) {
        await ae.processUpcomingAE(interval, await helper.database, true);
        // as if the marker had not arrived from another device
        await (await helper.database).delete("realizedAutoexpenses");
      }
      expect(await _booked(ae.id), hasLength(5));
    });
  });
}
