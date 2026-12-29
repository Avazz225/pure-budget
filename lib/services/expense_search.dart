import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/services/transfers.dart';

/// Reloads everything after a service has written to the database, and syncs.
Future<void> reloadAfterWrite(BudgetState state) async {
  await state.reloadData();
  if (state.sharedDbConnected && !state.syncInProgress) state.syncSharedDb();
}

/// Puts a deleted booking back, under its old id while that is still free.
Future<void> restoreExpense(BudgetState state, Expense expense) async {
  await DatabaseHelper().transaction((db) async {
    final taken = await db.query("expenses", columns: ["id"], where: "id = ?", whereArgs: [expense.id]);
    final values = expense.toMap();
    if (taken.isNotEmpty) values.remove("id");
    expense.id = await DatabaseHelper().genericInsert("expenses", values, dbObj: db);
  });
  await reloadAfterWrite(state);
}

/// The accounts that are shown under the account filter [filter]: the account
/// itself and the credit cards it settles. Null means all of them.
Set<int>? accountsOfFilter(String filter, List<BankAccount> accounts) {
  if (filter == "*") return null;
  final id = int.parse(filter);
  return {id, for (final a in accounts) if (a.isCreditCard && a.refillsFrom == id) a.id!};
}

class ExpenseFilter {
  final String text;

  /// First moment that counts, null for no limit.
  final DateTime? from;

  /// First moment that does not count anymore.
  final DateTime? to;

  /// Null means all.
  final Set<int>? accounts;

  /// Empty means all.
  final Set<int> categories;

  /// Limits for the amount without its sign.
  final double? min;
  final double? max;

  /// Only fixed costs, only manual bookings or null for both.
  final bool? fixed;

  const ExpenseFilter({this.text = "", this.from, this.to, this.accounts, this.categories = const {}, this.min, this.max, this.fixed});
}

/// All hits of a filter, without the bookings themselves.
class ExpenseSummary {
  /// yyyy-MM-dd -> sum of the day.
  final Map<String, double> days;
  final int count;
  final double sum;

  /// Part of [sum] that is still ahead.
  final double planned;

  const ExpenseSummary({this.days = const {}, this.count = 0, this.sum = 0, this.planned = 0});
}

/// Finds bookings with one fixed filter, page by page.
class ExpenseSearch {
  final ExpenseFilter filter;

  /// Shown names of all categories and accounts, also of deleted ones.
  final Map<int, String> categoryNames;
  final Map<int, String> accountNames;

  late final (String, List<Object?>) _where = _build();

  /// The list also shows transfers and settlements, its sums leave them out.
  late final String _repeated = isRepeated(filter.accounts);

  ExpenseSearch(this.filter, {this.categoryNames = const {}, this.accountNames = const {}});

  /// The next [limit] bookings, newest first. [after] is the last one that is
  /// already loaded.
  Future<List<Expense>> page({Expense? after, int limit = 100}) async {
    var (where, args) = _where;
    if (after != null) {
      final date = formatForSqlite(after.date);
      where = "($where) AND (date < ? OR (date = ? AND id < ?))";
      args = [...args, date, date, after.id];
    }
    final rows = await (await DatabaseHelper().database).query(
      "expenses", columns: ["*", "$_repeated AS repeated"], where: where, whereArgs: args, orderBy: "date DESC, id DESC", limit: limit,
    );
    return rows.map(Expense.new).toList();
  }

  Future<ExpenseSummary> summary() async {
    final (where, args) = _where;
    final rows = await (await DatabaseHelper().database).rawQuery(
      "SELECT substr(date, 1, 10) AS day, COUNT(*) AS n, SUM(CASE WHEN $_repeated THEN 0 ELSE amount END) AS total, SUM(CASE WHEN date > ? AND NOT $_repeated THEN amount ELSE 0 END) AS planned FROM expenses WHERE $where GROUP BY day",
      [formatForSqlite(DateTime.now()), ...args],
    );
    double number(Object? value) => (value as num?)?.toDouble() ?? 0;
    return ExpenseSummary(
      days: {for (final row in rows) row["day"] as String: number(row["total"])},
      count: rows.fold(0, (sum, row) => sum + (row["n"] as int)),
      sum: rows.fold(0, (sum, row) => sum + number(row["total"])),
      planned: rows.fold(0, (sum, row) => sum + number(row["planned"])),
    );
  }

  (String, List<Object?>) _build() {
    final where = <String>["1 = 1"];
    final args = <Object?>[];
    void add(String sql, [Iterable<Object?> values = const []]) {
      where.add(sql);
      args.addAll(values);
    }
    String ids(Iterable<int> ids) => "(${ids.join(", ")})";

    if (filter.from != null) add("date >= ?", [formatForSqlite(filter.from!)]);
    if (filter.to != null) add("date < ?", [formatForSqlite(filter.to!)]);
    if (filter.accounts != null) add("accountId IN ${ids(filter.accounts!)}");
    if (filter.categories.isNotEmpty) add("categoryId IN ${ids(filter.categories)}");
    // half a cent of tolerance for amounts that are not exact in binary
    if (filter.min != null) add("ABS(amount) >= ?", [filter.min! - 0.005]);
    if (filter.max != null) add("ABS(amount) <= ?", [filter.max! + 0.005]);
    if (filter.fixed != null) add("auto = ${filter.fixed! ? 1 : 0}");

    for (final term in filter.text.trim().split(RegExp(r"\s+")).where((t) => t.isNotEmpty)) {
      final any = <String>[];
      final values = <Object?>[];
      // LIKE ignores the case of ASCII letters only
      for (final variant in {term, term.toLowerCase(), term.toUpperCase()}) {
        any.add(r"description LIKE ? ESCAPE '\'");
        values.add("%${escapeLike(variant)}%");
      }
      List<int> named(Map<int, String> names) => [
        for (final entry in names.entries) if (entry.value.toLowerCase().contains(term.toLowerCase())) entry.key,
      ];
      final categories = named(categoryNames);
      if (categories.isNotEmpty) any.add("categoryId IN ${ids(categories)}");
      final accounts = named(accountNames);
      if (accounts.isNotEmpty) any.add("accountId IN ${ids(accounts)}");
      for (final amount in amountPrefixes(term)) {
        any.add("printf('%.2f', ABS(amount)) LIKE ?");
        values.add("$amount%");
      }
      add("(${any.join(" OR ")})", values);
    }
    return (where.join(" AND "), args);
  }
}

String escapeLike(String text) => text.replaceAllMapped(RegExp(r"[\\%_]"), (m) => "\\${m[0]}");

/// How amounts begin that [term] can mean: "23" finds 23.80 but not 230.00,
/// "1.234" finds 1234.00 as well. Empty if it is no amount.
Set<String> amountPrefixes(String term) {
  final text = term.replaceFirst(RegExp("^[-\u2212]"), "").replaceAll(",", ".");
  final grouped = RegExp(r"^(\d{1,3}(?:\.\d{3})+)(\.\d{0,2})?$").firstMatch(text);
  return {
    if (RegExp(r"^\d+(\.\d{0,2})?$").hasMatch(text)) text.contains(".") ? text : "$text.",
    if (grouped != null) "${grouped[1]!.replaceAll(".", "")}${grouped[2] ?? "."}",
  };
}
