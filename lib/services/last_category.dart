import 'package:jne_household_app/database_helper.dart';

/// The one of [bookable] that was used last for a manual expense. Imported
/// bookings do not count.
Future<int?> lastUsedCategory(Iterable<int> bookable) async {
  // transfers are stored without a category
  final ids = bookable.where((id) => id != -1).toList();
  if (ids.isEmpty) return null;
  final rows = await (await DatabaseHelper().database).rawQuery(
    "SELECT categoryId FROM expenses WHERE auto = 0 AND categoryId IN (${List.filled(ids.length, "?").join(",")}) "
    "AND id NOT IN (SELECT expenseId FROM importedExpenses WHERE expenseId IS NOT NULL) ORDER BY id DESC LIMIT 1",
    ids,
  );
  return rows.isEmpty ? null : rows.first["categoryId"] as int?;
}
