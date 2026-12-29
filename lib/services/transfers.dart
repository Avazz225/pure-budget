import 'package:jne_household_app/database_helper.dart';
import 'package:sqflite/sqflite.dart';

/// Money that only changes the account must not count as spent twice:
///
/// - A credit card purchase counts for its card while the card's interval is
///   running, afterwards through the settlement on the account that pays.
/// - A money flow is spent by its sender. Its receiver gets it as income (an
///   account) or has less to settle (a credit card).
/// - With all accounts, a flow between two accounts is no spending at all.

/// `autoId` of the booking that settles a credit card.
const settlementId = -2;

/// `autoId` of past bookings whose money flow was deleted.
const formerFlowId = -3;

const _flowTo = "SELECT a.id FROM autoexpenses a JOIN bankaccounts r ON r.id = a.receiverAccountId WHERE a.moneyFlow = 1 AND r.isCreditCard =";

/// Whether expense [e] only moves money from one account to another, as SQL.
String isInternal(String e) => "(COALESCE($e.autoId, -1) = $formerFlowId OR (COALESCE($e.auto, 0) = 1 AND $e.autoId IN ($_flowTo 0)))";

/// The credit card that gets the money of expense [e], otherwise null, as SQL.
String receivingCard(String e) =>
  "CASE WHEN COALESCE($e.auto, 0) = 1 AND $e.autoId IN ($_flowTo 1) THEN (SELECT f.receiverAccountId FROM autoexpenses f WHERE f.id = $e.autoId) END";

/// Whether a list with all bookings of [accounts] (null for every account)
/// already contains what expense `expenses` stands for, as SQL.
String isRepeated(Set<int>? accounts) {
  if (accounts == null) {
    return "(COALESCE(expenses.autoId, -1) IN ($settlementId, $formerFlowId) OR (COALESCE(expenses.auto, 0) = 1 AND expenses.autoId IN (SELECT a.id FROM autoexpenses a WHERE a.moneyFlow = 1)))";
  }
  final ids = "(${accounts.join(", ")})";
  return "((COALESCE(expenses.autoId, -1) = $settlementId AND expenses.accountId IN (SELECT c.refillsFrom FROM bankaccounts c WHERE c.isCreditCard = 1 AND c.id IN $ids))"
    " OR (COALESCE(expenses.auto, 0) = 1 AND expenses.autoId IN (SELECT a.id FROM autoexpenses a WHERE a.moneyFlow = 1 AND a.receiverAccountId IN $ids)))";
}

/// Bookings of money flows to [accountId] within a time span.
Future<List<Map<String, Object?>>> receivedFlows(DatabaseExecutor db, int accountId, DateTime from, DateTime until) => db.rawQuery("""
  SELECT e.* FROM autoexpenses a JOIN expenses e ON e.autoId = a.id
  WHERE a.moneyFlow = 1 AND a.receiverAccountId = ? AND e.auto = 1 AND e.date >= ? AND e.date < ? ORDER BY e.date
""", [accountId, formatForSqlite(from), formatForSqlite(until)]);

double sumOf(Iterable<Map<String, Object?>> rows) => rows.fold(0.0, (sum, row) => sum + ((row["amount"] as num?)?.toDouble() ?? 0.0));

/// What was spent with a credit card per category, less what it received.
Future<Map<int, double>> cardSpending(DatabaseExecutor db, int cardId, DateTime from, DateTime until) async {
  final spent = <int, double>{};
  void add(Map<String, Object?> row, int sign) {
    final category = row["categoryId"] as int? ?? -1;
    spent[category] = (spent[category] ?? 0.0) + sign * ((row["amount"] as num?)?.toDouble() ?? 0.0);
  }
  for (final row in await db.rawQuery(
    "SELECT categoryId, SUM(amount) AS amount FROM expenses WHERE accountId = ? AND date >= ? AND date < ? GROUP BY categoryId",
    [cardId, formatForSqlite(from), formatForSqlite(until)],
  )) {
    add(row, 1);
  }
  for (final row in await receivedFlows(db, cardId, from, until)) {
    add(row, -1);
  }
  return spent;
}

/// Ends the money flow [flowId]. What it has moved stays moved, but no longer
/// depends on the rule. Bookings from [upcoming] on are removed.
Future<void> releaseFlowBookings(DatabaseExecutor db, int flowId, int receiverId, {required DateTime upcoming}) async {
  final helper = DatabaseHelper();
  final receiver = (await db.query("bankaccounts", columns: ["isCreditCard"], where: "id = ?", whereArgs: [receiverId])).firstOrNull;
  final card = receiver?["isCreditCard"] == 1;
  final running = await db.query("intervals", where: "accountId = ?", whereArgs: [receiverId], orderBy: "id DESC", limit: 1);
  final since = running.isEmpty ? null : running.first["start"] as String;
  final limit = formatForSqlite(upcoming);
  // under a card it is an ordinary transfer, which its settlement balances
  final mark = {"auto": 0, "autoId": card || receiver == null ? -1 : formerFlowId};

  for (final row in await db.query("expenses", where: "autoId = ? AND auto = 1", whereArgs: [flowId])) {
    final date = row["date"] as String;
    if (date.compareTo(limit) >= 0) {
      await helper.genericDelete("expenses", row["id"] as int, dbObj: db);
      continue;
    }
    await helper.genericUpdate("expenses", {"id": row["id"], ...mark}, dbObj: db);
    // earlier intervals are closed, the receiver's balance contains the money
    if (receiver == null || since == null || date.compareTo(since) < 0) continue;
    await helper.genericInsert("expenses", {
      ...row, ...mark, "accountId": receiverId, "amount": -((row["amount"] as num?)?.toDouble() ?? 0.0),
    }..remove("id"), dbObj: db);
  }
}
