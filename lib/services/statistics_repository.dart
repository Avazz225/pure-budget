import 'dart:math';

import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/category_options.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/models/reset_principles.dart';
import 'package:jne_household_app/services/category_budgets.dart';
import 'package:jne_household_app/services/transfers.dart';
import 'package:sqflite/sqflite.dart';

/// Budgets of one interval per category id. The base budget of a dynamic pot is
/// the sum of its fixed costs, money carried over is never part of it.
typedef IntervalBudgets = ({Map<int, double> base, Map<int, double> carriedOver});

/// Money spent per day of an interval, counted from 0, and category id.
typedef DailySpending = Map<int, Map<int, double>>;

/// `booked` counts like the overview: a credit card with its running interval,
/// later with its settlement. `purchased` has every purchase on its own day and
/// no settlements, to compare months.
typedef IntervalFigures = ({IntervalBudgets budgets, DailySpending booked, DailySpending purchased});

typedef _Booking = ({int accountId, DateTime day, int categoryId, bool settlement, bool fixed, bool ahead, bool internal, int? card, double amount});

/// What is left of [total] for the unassigned category.
double unassignedBudget(double total, Map<int, double> budgets) => max(0.0, total - budgets.values.fold(0.0, (sum, budget) => sum + budget));

/// All time-series statistics queries, extracted from DatabaseHelper.
/// Uses the DatabaseHelper singleton internally.
class StatisticsRepository {
  static final StatisticsRepository _instance = StatisticsRepository._internal();
  factory StatisticsRepository() => _instance;
  StatisticsRepository._internal();

  /// Budgets and spending of each of [ranges], which follow each other. All of
  /// them are read with the same few queries, however many there are.
  Future<List<IntervalFigures>> figures(List<PBInterval> ranges, String filter, List<BankAccount> accounts, Iterable<CategoryOptions> options, {required bool includePlanned, DateTime? now}) async {
    if (ranges.isEmpty) return [];
    final db = await DatabaseHelper().database;
    final owned = [
      for (final account in accounts)
        if (filter == "*" || (account.isCreditCard ? account.refillsFrom : account.id).toString() == filter) account.id!,
    ];
    final cards = {for (final account in accounts) if (account.isCreditCard && owned.contains(account.id)) account.id!};
    final latest = cards.isEmpty ? const <PBInterval>[] : [
      for (final row in await db.rawQuery("SELECT * FROM intervals WHERE id IN (SELECT MAX(id) FROM intervals GROUP BY accountId)"))
        if (cards.contains(row["accountId"])) PBInterval(row),
    ];

    final bookings = await _bookings(db, ranges, owned, now ?? DateTime.now());
    final cardBookings = await _bookings(db, latest, cards.toList(), now ?? DateTime.now());

    for (final (j, interval) in latest.indexed) {
      for (final flow in await receivedFlows(db, interval.accountId, interval.start, interval.end)) {
        final date = DateTime.parse(flow["date"] as String);
        cardBookings[j].add((
          accountId: interval.accountId, day: DateTime(date.year, date.month, date.day), categoryId: flow["categoryId"] as int? ?? -1, settlement: false,
          fixed: false, ahead: date.isAfter(now ?? DateTime.now()), internal: false, card: null, amount: -(flow["amount"] as num).toDouble(),
        ));
      }
    }

    final budgets = [for (final _ in ranges) <int, double>{}];
    final positions = {for (final (i, range) in ranges.indexed) range.id: i};
    final budgetRows = await db.rawQuery(
      "SELECT intervalId, categoryId, budget FROM realizedCategoryBudgets WHERE accountId = ? AND intervalId IN (${_marks(ranges.length)}) ORDER BY id",
      [filter == "*" ? -1 : int.parse(filter), for (final range in ranges) range.id],
    );
    for (final row in budgetRows) {
      budgets[positions[row["intervalId"]]!].putIfAbsent(row["categoryId"] as int, () => (row["budget"] as num?)?.toDouble() ?? 0.0);
    }

    final pots = [for (final option in options) if (option.fixedOnly) option.categoryId];
    final rolling = [for (final option in options) if (option.rolloverSince != null && !option.fixedOnly) option];
    var carriedOver = await CategoryBudgets().carriedOver(filter, ranges.first, accounts, options);

    final result = <IntervalFigures>[];
    for (final (i, range) in ranges.indexed) {
      final wholeRange = includePlanned || range.end.isBefore(now ?? DateTime.now());
      final DailySpending booked = {};
      final DailySpending purchased = {};
      final fixed = {for (final id in pots) id: 0.0};
      final spent = <int, double>{};
      void add(DailySpending target, _Booking booking) {
        // the interval of a credit card may begin earlier or end later
        final day = daysBetween(range.start, booking.day).clamp(0, daysIn(range) - 1);
        (target[day] ??= {}).update(booking.categoryId, (sum) => sum + booking.amount, ifAbsent: () => booking.amount);
      }
      void count(_Booking booking) {
        if (wholeRange || !booking.ahead) add(booked, booking);
        if (booking.fixed && fixed.containsKey(booking.categoryId)) fixed[booking.categoryId] = fixed[booking.categoryId]! + booking.amount;
      }

      for (final booking in bookings[i]) {
        if (filter == "*" && booking.internal) continue;
        if (!booking.settlement && !cards.contains(booking.card) && (wholeRange || !booking.ahead)) add(purchased, booking);
        if (cards.contains(booking.accountId)) continue;
        count(booking);
        spent[booking.categoryId] = (spent[booking.categoryId] ?? 0.0) + booking.amount;
      }
      for (final (j, interval) in latest.indexed) {
        if (dateAfterRange(range, interval.end)) continue;
        cardBookings[j].where((booking) => booking.accountId == interval.accountId).forEach(count);
      }

      result.add((budgets: (base: {...budgets[i], ...fixed}..remove(-1), carriedOver: carriedOver), booked: booked, purchased: purchased));
      // the same rule as CategoryBudgets.carriedOver, one interval further
      carriedOver = {
        ...carriedOver,
        for (final option in rolling)
          if (!range.start.isBefore(option.rolloverSince!))
            option.categoryId: max(0.0, (carriedOver[option.categoryId] ?? 0.0) + (budgets[i][option.categoryId] ?? 0.0) - (spent[option.categoryId] ?? 0.0)),
      };
    }
    return result;
  }

  /// Budgets of [range] as in [figures], with the part of [total] that no
  /// category has.
  Future<IntervalBudgets> budgets(PBInterval range, String filter, double total, List<BankAccount> accounts, Iterable<CategoryOptions> options) async {
    final budgets = (await figures([range], filter, accounts, options, includePlanned: true)).single.budgets;
    return (base: {...budgets.base, -1: unassignedBudget(total, budgets.base)}, carriedOver: budgets.carriedOver);
  }

  /// Sums per day, account and category for each of [ranges].
  Future<List<List<_Booking>>> _bookings(Database db, List<PBInterval> ranges, List<int> accounts, DateTime now) async {
    final result = [for (final _ in ranges) <_Booking>[]];
    if (ranges.isEmpty || accounts.isEmpty) return result;
    // CROSS JOIN keeps the order, so expenses are found by account and date
    final rows = await db.rawQuery("""
      WITH ranges(position, start, end) AS (VALUES ${List.filled(ranges.length, "(?, ?, ?)").join(", ")})
      SELECT r.position, e.accountId, DATE(e.date) AS day, e.categoryId, COALESCE(e.autoId, -1) = -2 AS settlement,
        COALESCE(e.auto, 0) = 1 OR COALESCE(e.autoId, -1) = -2 AS fixed, e.date > ? AS ahead,
        ${isInternal("e")} AS internal, ${receivingCard("e")} AS card, SUM(e.amount) AS amount
      FROM ranges r CROSS JOIN expenses e
      WHERE e.accountId IN (${_marks(accounts.length)}) AND e.date >= r.start AND e.date < r.end AND e.categoryId IS NOT NULL
      GROUP BY 1, 2, 3, 4, 5, 6, 7, 8, 9
    """, [
      for (final (i, range) in ranges.indexed) ...[i, formatForSqlite(range.start), formatForSqlite(range.end)],
      formatForSqlite(now),
      ...accounts,
    ]);
    for (final row in rows) {
      result[row["position"] as int].add((
        accountId: row["accountId"] as int,
        day: DateTime.parse(row["day"] as String),
        categoryId: row["categoryId"] as int,
        settlement: row["settlement"] == 1,
        fixed: row["fixed"] == 1,
        ahead: row["ahead"] == 1,
        internal: row["internal"] == 1,
        card: row["card"] as int?,
        amount: (row["amount"] as num?)?.toDouble() ?? 0.0,
      ));
    }
    return result;
  }

  static String _marks(int count) => List.filled(count, "?").join(", ");

  /// Income of each of [ranges], for one account unless [filter] is "*".
  Future<List<double>> incomes(List<PBInterval> ranges, String filter) async {
    if (filter == "*") return DatabaseHelper().getTotalIncomes(ranges);
    final db = await DatabaseHelper().database;
    final rows = await db.rawQuery("SELECT intervalId, SUM(income) AS income FROM realizedBankaccounts WHERE accountId = ? GROUP BY intervalId", [int.parse(filter)]);
    final incomes = {for (final row in rows) row["intervalId"]: (row["income"] as num?)?.toDouble() ?? 0.0};
    return [for (final range in ranges) incomes[range.id] ?? 0.0];
  }
}

/// Calendar days from [from] to [to], whatever the clock does in between.
int daysBetween(DateTime from, DateTime to) =>
  DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

int daysIn(PBInterval interval) {
  final days = daysBetween(interval.start, interval.end);
  return days < 1 ? 1 : days;
}
