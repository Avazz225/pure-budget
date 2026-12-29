import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/auto_booking.dart';
import 'package:jne_household_app/services/transfers.dart';
import 'package:sqflite/sqflite.dart';

class AutoExpense {
  int? id;
  int categoryId;
  double amount;
  String description;
  String bookingPrinciple;
  int bookingDay;
  String principleMode;
  int receiverAccountId;
  bool moneyFlow;
  int accountId;
  bool ratePayment;
  int? rateCount;
  double? firstRateAmount;
  double? lastRateAmount;

  AutoExpense({
    this.id,
    required this.categoryId,
    required this.amount,
    required this.description,
    required this.bookingPrinciple,
    required this.bookingDay,
    required this.principleMode,
    required this.accountId,
    required this.moneyFlow,
    required this.receiverAccountId,
    required this.ratePayment,
    this.rateCount,
    this.firstRateAmount,
    this.lastRateAmount
  });

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      // also when empty, so that an option can be switched off again
      "rateCount": rateCount,
      "firstRateAmount": firstRateAmount,
      "lastRateAmount": lastRateAmount,

      "categoryId": categoryId,
      "amount": amount,
      "description": description,
      "bookingPrinciple": bookingPrinciple,
      "bookingDay": bookingDay,
      "principleMode": principleMode,
      "receiverAccountId": receiverAccountId,
      "moneyFlow": moneyFlow,
      "accountId": accountId,
      "ratePayment": ratePayment
    };
  }

  /// Number of installments, null for a rule without an end.
  int? get rateLimit => ratePayment && (rateCount ?? 0) > 0 ? rateCount : null;

  /// What the booking after [booked] earlier ones costs, null when all
  /// installments are booked.
  double? amountAfter(int booked) {
    if (!ratePayment) return amount;
    final limit = rateLimit;
    if (limit != null && booked >= limit) return null;
    if (booked == 0 && firstRateAmount != null) return firstRateAmount;
    if (limit != null && booked == limit - 1 && lastRateAmount != null) return lastRateAmount;
    return amount;
  }

  /// The latest interval of the account this expense is booked on.
  Future<PBInterval?> _currentInterval(DatabaseExecutor db) async {
    final List<PBInterval> latest = await DatabaseHelper().getIntervals(dbObj: db, limit: 1, filter: "accountId = ?", filterArgs: [accountId], order: "id DESC");
    if (latest.isEmpty) Logger().warning("Account $accountId has no interval, not booking autoexpense $id", tag: "autoexpense");
    return latest.firstOrNull;
  }

  /// Saves the rule and (re)books what is still ahead in the current interval.
  /// Bookings of the past stay as they are.
  Future<void> save({DateTime? now}) => DatabaseHelper().transaction((db) async {
    final helper = DatabaseHelper();
    if (id == null) {
      final newId = await helper.nextFreeId("autoexpenses", {"expenses": "autoId", "realizedAutoexpenses": "autoexpenseId"}, dbObj: db);
      // the id stays unset if the transaction fails
      await helper.genericInsert("autoexpenses", {...toMap(), "id": newId}, dbObj: db);
      id = newId;
    } else {
      final before = (await db.query("autoexpenses", where: "id = ? AND moneyFlow = 1", whereArgs: [id])).firstOrNull;
      final receiver = before?["receiverAccountId"] as int?;
      if (receiver != null && (receiver != receiverAccountId || !moneyFlow)) {
        // earlier bookings went to the previous receiver, today's is made again
        final today = now ?? DateTime.now();
        await releaseFlowBookings(db, id!, receiver, upcoming: DateTime(today.year, today.month, today.day));
      }
      await helper.genericUpdate("autoexpenses", toMap(), dbObj: db);
      await deleteUpcomingAE(db, now: now);
    }
    final interval = await _currentInterval(db);
    if (interval != null) {
      await createBookings(this, interval, db, startIsInterval: false, rebook: true, now: now);
    }
  });

  Future<void> delete({DateTime? now}) async {
    if (id == null) {
      Logger().error("Didn't delete autoexpense. No id", tag: "autoexpense");
      return;
    }
    await DatabaseHelper().transaction((db) async {
      final helper = DatabaseHelper();
      if (moneyFlow) await releaseFlowBookings(db, id!, receiverAccountId, upcoming: now ?? DateTime.now());
      await helper.genericDelete("autoexpenses", id!, dbObj: db);
      await deleteUpcomingAE(db, now: now);
      final List realized = await helper.genericSelect("realizedAutoexpenses", filter: "autoexpenseId = ?", filterArgs: [id], dbObj: db);
      for (final entry in realized) {
        await helper.genericDelete("realizedAutoexpenses", entry["id"], dbObj: db);
      }
    });
  }

  /// Removes all bookings of this rule that are still in the future.
  Future<void> deleteUpcomingAE(DatabaseExecutor db, {DateTime? now}) async {
    final List upcoming = await DatabaseHelper().genericSelect("expenses", filter: "autoId = ? AND date > ?", filterArgs: [id, formatForSqlite(now ?? DateTime.now())], dbObj: db);
    for (final expense in upcoming) {
      await DatabaseHelper().genericDelete("expenses", expense["id"], dbObj: db);
    }
  }

  Future<void> processUpcomingAE(PBInterval interval, DatabaseExecutor dbObj, bool startIsInterval, {DateTime? now}) =>
    createBookings(this, interval, dbObj, startIsInterval: startIsInterval, now: now);
}