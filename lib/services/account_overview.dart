import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/transfers.dart';

/// The accounts as they are now, whatever period is selected.
class AccountOverview {
  final List<BankAccount> accounts;

  /// What was spent with each credit card and is not settled yet.
  final Map<int, double> openCardAmounts;

  const AccountOverview({required this.accounts, required this.openCardAmounts});

  static Future<AccountOverview> load(BudgetState state, {DateTime? now}) async {
    final helper = DatabaseHelper();
    final db = await helper.database;
    final accounts = await helper.getBankAccounts(state.moneyFlows);
    final cards = {for (final account in accounts) if (account.isCreditCard) account.id!};
    final rows = await db.rawQuery("""
      SELECT i.accountId, COALESCE(SUM(e.amount), 0) AS amount
      FROM intervals i LEFT JOIN expenses e ON e.accountId = i.accountId AND e.date >= i.start AND e.date <= ?
      WHERE i.id IN (SELECT MAX(id) FROM intervals GROUP BY accountId)
      GROUP BY i.accountId
    """, [formatForSqlite(now ?? DateTime.now())]);
    final open = {
      for (final row in rows)
        if (cards.contains(row["accountId"])) row["accountId"] as int: (row["amount"] as num).toDouble(),
    };
    for (final id in open.keys.toList()) {
      final List<PBInterval> latest = await helper.getIntervals(limit: 1, filter: "accountId = ?", filterArgs: [id], order: "id DESC");
      final until = (now ?? DateTime.now()).add(const Duration(seconds: 1));
      open[id] = open[id]! - sumOf(await receivedFlows(db, id, latest.first.start, until));
    }
    return AccountOverview(accounts: accounts, openCardAmounts: open);
  }

  /// The bookings of an account up to now, newest first.
  static Future<List<Expense>> latestBookings(int accountId, {int limit = 30, DateTime? now}) async {
    final List rows = await DatabaseHelper().genericSelect(
      "expenses",
      filter: "accountId = ? AND date <= ?",
      filterArgs: [accountId, formatForSqlite(now ?? DateTime.now())],
      order: "date DESC, id DESC",
      limit: limit,
    );
    return rows.map((row) => Expense(row)).toList();
  }
}
