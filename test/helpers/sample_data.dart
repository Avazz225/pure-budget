import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_options.dart';

import 'fixtures.dart';

/// The household from the approved design: 2.400 of income, eight categories,
/// three accounts, six months of history. Call after setUpTestDatabase.
Future<BudgetState> sampleState({String filter = "*"}) async {
  final db = await helper.database;
  final now = DateTime.now();
  await clearIntervals();
  await db.update("bankaccounts", {"name": "Girokonto", "income": 2400.0, "balance": 1842.3}, where: "id = -1");
  final shared = await addAccount(name: "Haushaltskonto", income: 0);
  final card = await addAccount(name: "Kreditkarte", income: 0, card: 1);
  const cats = [
    ("Lebensmittel", "ff2e8b57", "basket", 520.0), ("Freizeit", "ffcf4b47", "ticket", 190.0), ("Mobilität", "ff6c63b5", "car", 160.0),
    ("Abos", "ff1c8c93", "subscriptions", 55.0), ("Miete", "ff2f7dc1", "home", 950.0), ("Versicherungen", "ffb87514", "insurance", 180.0),
    ("Strom", "ff8a7a12", "bolt", 120.0), ("Internet", "ffc25e2e", "wifi", 45.0),
  ];
  final ids = <String, int>{};
  for (final (i, (name, color, icon, budget)) in cats.indexed) {
    final id = await helper.genericInsert("categories", {"name": name, "color": color, "position": 20 - i});
    ids[name] = id;
    await helper.genericInsert("categoryBudgets", {"categoryId": id, "accountId": -1, "budget": budget});
    await CategoryOptions(categoryId: id, icon: icon, fixedOnly: name == "Abos").save();
  }
  for (final account in [-1, shared, card]) {
    for (int back = 5; back >= 0; back--) {
      final start = DateTime(now.year, now.month - back);
      final id = await addInterval(account, start, DateTime(now.year, now.month - back + 1), income: account == -1 ? 2400 : 0);
      if (account != -1) continue;
      for (final (name, _, _, budget) in cats) {
        await helper.genericInsert("realizedCategoryBudgets", {"intervalId": id, "accountId": -1, "categoryId": ids[name], "budget": budget});
      }
      for (final (name, amount) in [("Miete", 950.0), ("Versicherungen", 180.0), ("Strom", 120.0), ("Internet", 45.0), ("Abos", 62.98)]) {
        await helper.genericInsert("expenses", {"accountId": -1, "categoryId": ids[name], "description": name, "date": formatForSqlite(DateTime(start.year, start.month, 1, 0, 1)), "amount": amount, "auto": 1, "autoId": 1});
      }
      for (final (name, text, amount, acc) in [("Lebensmittel", "Wocheneinkauf", 64.2 + back * 7, -1), ("Lebensmittel", "Wochenmarkt", 52.1, shared), ("Lebensmittel", "Bäcker", 8.4, shared), ("Freizeit", "Kino", 24.0, card), ("Mobilität", "Tanken", 47.85 + back * 11, card)]) {
        await addExpense(acc, DateTime(start.year, start.month, 1, 12), amount, category: ids[name]!, description: text);
      }
    }
  }
  for (final (name, amount) in [("Miete", 950.0), ("Versicherungen", 180.0), ("Strom", 120.0), ("Internet", 45.0), ("Abos", 12.99)]) {
    await rule("monthly", "nthDayOfMonth", amount: amount, category: ids[name]!).save();
  }
  return buildState(filter);
}
