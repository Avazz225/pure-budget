import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/auto_booking.dart';
import 'package:jne_household_app/services/transfers.dart';

/// Accounts that count for [filter]. A credit card also counts for the account
/// that settles it.
Iterable<BankAccount> accountsFor(String filter, List<BankAccount> accounts) =>
  accounts.where((a) => filter == "*" || a.id.toString() == filter || (a.isCreditCard && a.refillsFrom.toString() == filter));

/// The fixed cost rules under the current account filter.
List<AutoExpense> fixedCostRules(BudgetState state) {
  final ids = accountsFor(state.settings.filterBudget, state.bankAccounts).map((a) => a.id).toSet();
  return state.autoExpenses.where((rule) => !rule.moneyFlow && ids.contains(rule.accountId)).toList();
}

/// When [rule] is booked next after [booked] bookings, null if its date is
/// broken or all installments are booked.
DateTime? nextBooking(AutoExpense rule, DateTime now, {int booked = 0}) {
  if (rule.amountAfter(booked) == null) return null;
  // yearly rules need the long look ahead, daily ones should not list 700 dates
  for (final days in const [70, 740]) {
    final dates = bookingDates(rule, PBInterval({"accountId": rule.accountId, "start": now, "end": DateTime(now.year, now.month, now.day + days)}));
    if (dates.isNotEmpty) return dates.first;
  }
  return null;
}

/// What [rules] book within [range]. [booked] holds the number of bookings
/// before it per rule.
double fixedCostsIn(PBInterval range, List<AutoExpense> rules, {Map<int, int> booked = const {}}) => rules.fold(
  0.0, (sum, rule) => plannedBookings(rule, range, booked: booked[rule.id] ?? 0).fold(sum, (sum, b) => sum + b.amount));

/// How often every rule was booked before [date].
Future<Map<int, int>> bookedBefore(DateTime date) async => bookingCounts(await DatabaseHelper().database, before: date);

class PlannedBooking {
  final int? ruleId;
  final int categoryId;
  final int accountId;
  final DateTime date;
  final double amount;
  final String description;
  final bool auto;
  final bool moneyFlow;

  const PlannedBooking({this.ruleId, required this.categoryId, required this.accountId, required this.date, required this.amount, required this.description, this.auto = true, this.moneyFlow = false});

  PlannedBooking.fromRow(Map<String, Object?> row)
    : ruleId = row["autoId"] as int?,
      categoryId = row["categoryId"] as int? ?? -1,
      accountId = row["accountId"] as int,
      date = DateTime.parse(row["date"] as String),
      amount = (row["amount"] as num).toDouble(),
      description = row["description"] as String? ?? "",
      auto = dbBool(row["auto"]),
      moneyFlow = dbBool(row["moneyFlow"]);

  bool get isFixedCost => auto && !moneyFlow;
}

Future<PBInterval?> _latestInterval(int accountId) async {
  final List<PBInterval> latest = await DatabaseHelper().getIntervals(limit: 1, filter: "accountId = ?", filterArgs: [accountId], order: "id DESC");
  return latest.firstOrNull;
}

Future<List<PlannedBooking>> _bookings(int accountId, DateTime from, DateTime to, {bool all = false}) async {
  final db = await DatabaseHelper().database;
  final rows = await db.rawQuery("""
    SELECT e.*, a.moneyFlow FROM expenses e LEFT JOIN autoexpenses a ON e.auto = 1 AND a.id = e.autoId
    WHERE e.accountId = ? AND e.date >= ? AND e.date < ? ${all ? "AND NOT ${isInternal("e")}" : ""} ORDER BY e.date
  """, [accountId, formatForSqlite(from), formatForSqlite(to)]);
  return rows.map(PlannedBooking.fromRow).toList();
}

/// Everything booked in [range], what is still ahead included. Credit cards
/// count with their own interval, as in `getSpentByCategory`.
Future<List<PlannedBooking>> bookingsIn(PBInterval range, String filter, List<BankAccount> accounts) async {
  final result = <PlannedBooking>[];
  for (final account in accountsFor(filter, accounts)) {
    var own = range;
    if (account.isCreditCard && account.id.toString() != filter) {
      final latest = await _latestInterval(account.id!);
      if (latest == null || latest.end.isAfter(range.end)) continue;
      own = latest;
    }
    result.addAll(await _bookings(account.id!, own.start, own.end, all: filter == "*"));
    if (!account.isCreditCard || account.id.toString() == filter) continue;
    for (final flow in await receivedFlows(await DatabaseHelper().database, account.id!, own.start, own.end)) {
      result.add(PlannedBooking.fromRow({...flow, "accountId": account.id, "amount": -(flow["amount"] as num), "moneyFlow": 1}));
    }
  }
  return result..sort((a, b) => a.date.compareTo(b.date));
}

/// An estimate of what the fixed costs leave over in the running period, and of
/// the debits of the next 90 days.
class Forecast {
  static const maxDays = 90;

  final DateTime now;

  /// First moment after the running period.
  final DateTime end;

  /// What is left today, without anything that is still ahead.
  final double left;

  /// Fixed costs that are still ahead in the period.
  final List<PlannedBooking> period;

  /// Planned bookings of the period that are no fixed costs.
  final double other;

  /// Fixed costs of the next [maxDays] days.
  final List<PlannedBooking> ahead;

  const Forecast({required this.now, required this.end, required this.left, required this.period, required this.other, required this.ahead});

  double get projected => left - sum(period) - other;

  List<PlannedBooking> within(int days) => ahead.where((b) => b.date.isBefore(_dayAfter(now, days))).toList();

  static double sum(Iterable<PlannedBooking> bookings) => bookings.fold(0.0, (sum, b) => sum + b.amount);

  static DateTime _dayAfter(DateTime now, int days) => DateTime(now.year, now.month, now.day + days + 1);

  /// Null while there is no running period.
  static Future<Forecast?> load(BudgetState state, {DateTime? now}) async {
    if (state.budgetRanges.isEmpty) return null;
    now ??= DateTime.now();
    final filter = state.settings.filterBudget;
    final range = state.budgetRanges.first;
    final shown = state.categories.map((c) => c.categoryId).toSet();
    final totalBudget = state.totalBudget;
    final rules = fixedCostRules(state);
    final accounts = state.bankAccounts;

    final booked = await bookingsIn(range, filter, accounts);
    final upcoming = booked.where((b) => !b.date.isBefore(now!)).toList();
    final spent = sum(booked.where((b) => b.date.isBefore(now!) && shown.contains(b.categoryId)));

    final horizon = _dayAfter(now, maxDays);
    final ahead = <PlannedBooking>[];
    final counts = await bookingCounts(await DatabaseHelper().database);
    for (final account in accountsFor(filter, accounts)) {
      // the running interval is booked already and may have been changed by hand
      ahead.addAll((await _bookings(account.id!, now, horizon)).where((b) => b.isFixedCost));
      final bookedUntil = (await _latestInterval(account.id!))?.end;
      final from = bookedUntil == null || bookedUntil.isBefore(now) ? now : bookedUntil;
      if (!from.isBefore(horizon)) continue;
      final later = PBInterval({"accountId": account.id, "start": from, "end": horizon});
      for (final rule in rules.where((r) => r.accountId == account.id)) {
        for (final b in plannedBookings(rule, later, booked: counts[rule.id] ?? 0)) {
          ahead.add(PlannedBooking(ruleId: rule.id, categoryId: rule.categoryId, accountId: rule.accountId, date: b.date, amount: b.amount, description: rule.description));
        }
      }
    }
    ahead.sort((a, b) => a.date.compareTo(b.date));

    return Forecast(
      now: now,
      end: range.end,
      left: totalBudget - spent,
      period: upcoming.where((b) => b.isFixedCost).toList(),
      other: sum(upcoming.where((b) => b.moneyFlow || !b.auto)),
      ahead: ahead,
    );
  }
}
