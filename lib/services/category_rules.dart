import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_rule.dart';
import 'package:jne_household_app/services/expense_search.dart';

/// All texts of manual bookings, to count what a rule matches while it is typed.
class RuleUsage {
  /// In lower case, as rules ignore the case.
  final List<({String text, bool unassigned, int count})> _texts;

  const RuleUsage(this._texts);

  static Future<RuleUsage> load() async {
    final rows = await (await DatabaseHelper().database).rawQuery(
      "SELECT description, categoryId = -1 AS open, COUNT(*) AS n FROM expenses WHERE auto = 0 AND description != '' GROUP BY description, categoryId = -1",
    );
    return RuleUsage([for (final row in rows) (text: (row["description"] as String).toLowerCase(), unassigned: row["open"] == 1, count: row["n"] as int)]);
  }

  /// Bookings any of [patterns] matches, only those without a category if
  /// [unassigned] is set. Goes through all texts, so not for every frame.
  int count(Iterable<String> patterns, {bool unassigned = false}) {
    final words = patterns.map((p) => p.trim().toLowerCase()).where((p) => p.isNotEmpty).toList();
    int sum = 0;
    for (final t in _texts) {
      if ((!unassigned || t.unassigned) && words.any(t.text.contains)) sum += t.count;
    }
    return sum;
  }
}

/// Rules whose category can take manual bookings.
List<CategoryRule> activeRules(BudgetState state) {
  final bookable = state.bookableCategories.map((c) => c.categoryId).toSet();
  return state.categoryRules.where((rule) => bookable.contains(rule.categoryId)).toList();
}

/// Files the bookings without a category under the first of [rules] that
/// matches. Returns how many there were.
Future<int> applyRules(BudgetState state, List<CategoryRule> rules) async {
  int count = 0;
  await DatabaseHelper().transaction((db) async {
    for (final row in await db.query("expenses", columns: ["id", "description"], where: "categoryId = -1 AND auto = 0")) {
      final rule = rules.where((rule) => rule.matches(row["description"] as String? ?? "")).firstOrNull;
      if (rule == null) continue;
      await DatabaseHelper().genericUpdate("expenses", {"id": row["id"], "categoryId": rule.categoryId}, dbObj: db);
      count++;
    }
  });
  if (count > 0) await reloadAfterWrite(state);
  return count;
}

/// Stores the order of [rules], the first one wins.
Future<void> saveRuleOrder(BudgetState state, List<CategoryRule> rules) async {
  await DatabaseHelper().transaction((db) async {
    for (final (i, rule) in rules.indexed) {
      if (rule.position == i) continue;
      rule.position = i;
      await rule.save(dbObj: db);
    }
  });
  await reloadAfterWrite(state);
}
