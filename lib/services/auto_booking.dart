import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/booking_principles.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/models/reset_principles.dart';
import 'package:sqflite/sqflite.dart';

/// Books all dates of [autoExpense] that fall into [interval].
///
/// With [startIsInterval] the whole interval is booked, otherwise only today
/// and later. `realizedAutoexpenses` holds one row per rule and interval and
/// marks it as done, also for other devices. [rebook] ignores that mark, for a
/// rule that was edited; what is already booked is never booked again.
Future<void> createBookings(AutoExpense autoExpense, PBInterval interval, DatabaseExecutor dbObj, {required bool startIsInterval, bool rebook = false, DateTime? now}) async {
  final helper = DatabaseHelper();
  final logger = Logger();

  final realized = await helper.genericSelect("realizedAutoexpenses", filter: "intervalId = ? AND autoexpenseId = ?", filterArgs: [interval.id, autoExpense.id], onlyFirst: true, dbObj: dbObj);
  if (realized != null && !rebook) return;

  final List booked = await helper.genericSelect(
    "expenses",
    filter: "autoId = ? AND date >= ? AND date < ?",
    filterArgs: [autoExpense.id, formatForSqlite(interval.start), formatForSqlite(interval.end)],
    dbObj: dbObj
  );
  final periods = booked.map((e) => _period(DateTime.parse(e["date"]), autoExpense.principleMode)).toSet();

  final today = now ?? DateTime.now();
  final from = startIsInterval ? interval.start : DateTime(today.year, today.month, today.day);

  // the bookings in other intervals count as well
  int total = autoExpense.ratePayment ? (await bookingCounts(dbObj, ruleId: autoExpense.id))[autoExpense.id] ?? 0 : 0;

  int? lastExpenseId;
  for (final date in bookingDates(autoExpense, interval)) {
    if (date.isBefore(from) || periods.contains(_period(date, autoExpense.principleMode))) continue;
    final amount = autoExpense.amountAfter(total);
    if (amount == null) break;
    total++;
    // a new object per date, saving the same one again would only move it
    final expense = Expense({
      "autoId": autoExpense.id!,
      "auto": 1,
      "description": autoExpense.description,
      "categoryId": autoExpense.categoryId,
      "amount": amount,
      "accountId": autoExpense.accountId,
      "date": formatForSqlite(date)
    });
    await expense.save(dbObj: dbObj);
    lastExpenseId = expense.id;
    logger.debug("Booked autoexpense ${autoExpense.id} on $date", tag: "autoBooking");
  }

  lastExpenseId ??= realized == null ? (booked.lastOrNull?["id"] as int?) : null;
  if (lastExpenseId == null) return;
  if (realized == null) {
    await helper.genericInsert("realizedAutoexpenses", {"intervalId": interval.id!, "autoexpenseId": autoExpense.id!, "expenseId": lastExpenseId}, dbObj: dbObj);
  } else {
    await helper.genericUpdate("realizedAutoexpenses", {"id": realized["id"], "expenseId": lastExpenseId}, dbObj: dbObj);
  }
}

/// A rule books once per period. The user may have moved a booking within it.
String _period(DateTime date, String principleMode) => switch (principleMode) {
  "yearly" => "${date.year}",
  "monthly" => "${date.year}-${date.month}",
  _ => "${date.year}-${date.month}-${date.day}",
};

/// How many periods every rule has booked, up to [before] if given. Doubled
/// bookings of one period, which older versions could create, count once.
Future<Map<int, int>> bookingCounts(DatabaseExecutor db, {DateTime? before, int? ruleId}) async {
  final rows = await db.rawQuery("""
    SELECT e.autoId, COUNT(DISTINCT substr(e.date, 1, CASE a.principleMode WHEN 'yearly' THEN 4 WHEN 'monthly' THEN 7 ELSE 10 END)) AS n
    FROM expenses e JOIN autoexpenses a ON a.id = e.autoId
    WHERE e.auto = 1 ${before == null ? "" : "AND e.date < ?"} ${ruleId == null ? "" : "AND e.autoId = ?"}
    GROUP BY e.autoId
  """, [if (before != null) formatForSqlite(before), ?ruleId]);
  return {for (final row in rows) row["autoId"] as int: row["n"] as int};
}

/// What [rule] books within [interval] after [booked] earlier bookings.
List<({DateTime date, double amount})> plannedBookings(AutoExpense rule, PBInterval interval, {int booked = 0}) {
  final result = <({DateTime date, double amount})>[];
  for (final date in bookingDates(rule, interval)) {
    final amount = rule.amountAfter(booked + result.length);
    if (amount == null) break;
    result.add((date: date, amount: amount));
  }
  return result;
}

/// All booking dates within [interval], its first day included. They are set to
/// one minute past midnight.
List<DateTime> bookingDates(AutoExpense autoExpense, PBInterval interval) {
  final start = interval.start;
  final end = interval.end;
  final List<DateTime> result = [];

  void add(DateTime date) {
    if (!date.isBefore(start) && date.isBefore(end)) result.add(date);
  }

  switch (autoExpense.principleMode) {
    case "monthly":
      for (int i = 0; !DateTime(start.year, start.month + i).isAfter(end); i++) {
        add(bookingDate(start.year, start.month + i, autoExpense.bookingDay, autoExpense.bookingPrinciple));
      }
    case "yearly":
      final target = DateTime.tryParse(autoExpense.bookingPrinciple);
      if (target == null) {
        Logger().warning("Autoexpense ${autoExpense.id} has no valid date: ${autoExpense.bookingPrinciple}", tag: "autoBooking");
        break;
      }
      for (int year = start.year; year <= end.year; year++) {
        add(bookingDate(year, target.month, target.day, "nthDayOfMonth"));
      }
    case "daily":
    case "weekly":
      // counting days instead of adding hours, which would shift with daylight saving time
      for (int i = 0; ; i++) {
        final day = DateTime(start.year, start.month, start.day + i, 0, 1);
        if (!day.isBefore(end)) break;
        if (autoExpense.principleMode == "daily" || availableWeekDays[day.weekday - 1] == autoExpense.bookingPrinciple) add(day);
      }
  }
  return result;
}

/// The booking date in one month. A day the month does not have, like the 31st
/// in April, falls on the nearest day it has.
DateTime bookingDate(int targetYear, int targetMonth, int day, String principle) {
  final month = DateTime(targetYear, targetMonth);
  DateTime result;
  do {
    result = getDateForPrinciple(principle, day < 1 ? 1 : day, month.year, month.month);
    day = day > 31 ? 31 : day - 1;
  } while (result.year != month.year || result.month != month.month);
  return DateTime(result.year, result.month, result.day, 0, 1);
}