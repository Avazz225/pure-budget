import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/budget_state.dart';

final helper = DatabaseHelper();

Future<List<Map<String, Object?>>> query(String sql, [List<Object?>? args]) async =>
    (await helper.database).rawQuery(sql, args);

/// Starts from an empty database: no interval of the default account.
Future<void> clearIntervals() async => (await helper.database).delete("intervals");

Map<String, dynamic> accountRow({String name = "A", double income = 1000, int card = 0, int from = -1, String principle = "monthStart", int day = 1}) => {
  "name": name, "description": "", "balance": 0.0, "income": income, "budgetResetPrinciple": principle, "budgetResetDay": day,
  "lastSavingRun": "none", "isCreditCard": card, "refillsFrom": from, "refillPrincipleMode": "monthly",
};

Future<int> addAccount({String name = "A", double income = 1000, int card = 0, int from = -1}) =>
    helper.insertBankAccount(accountRow(name: name, income: income, card: card, from: from));

Future<int> addInterval(int account, DateTime start, DateTime end, {double? income}) async {
  final id = await helper.genericInsert("intervals", {"start": formatForSqlite(start), "end": formatForSqlite(end), "accountId": account});
  if (income != null) {
    await helper.genericInsert("realizedBankaccounts", {"intervalId": id, "accountId": account, "income": income, "balance": 0.0});
  }
  return id;
}

Future<int> addExpense(int account, DateTime date, double amount, {int category = -1, String description = "x"}) =>
    helper.genericInsert("expenses", {"accountId": account, "categoryId": category, "description": description, "date": formatForSqlite(date), "amount": amount, "auto": 0, "autoId": -1});

Future<int> addCategory(String name, {Map<int, double> budgets = const {}}) async {
  final id = await helper.genericInsert("categories", {"name": name, "color": "ff000000", "position": 1});
  for (final entry in budgets.entries) {
    await helper.genericInsert("categoryBudgets", {"categoryId": id, "accountId": entry.key, "budget": entry.value});
  }
  return id;
}

AutoExpense rule(String mode, String principle, {int day = 1, int account = -1, double amount = 50, int category = -1}) => AutoExpense(
  categoryId: category, amount: amount, description: "rule", bookingPrinciple: principle, bookingDay: day, principleMode: mode,
  accountId: account, moneyFlow: false, receiverAccountId: -1, ratePayment: false,
);

Future<BudgetState> buildState([String filter = "*"]) async {
  final settings = await helper.getSettings();
  settings.filterBudget = filter;
  await settings.save();
  final state = BudgetState(
    totalBudget: 0, rawCategories: [], resetInfo: {}, autoExpenses: [], isSetupComplete: true,
    bankAccounts: await helper.getBankAccounts(null), moneyFlows: [], settings: settings,
  );
  await state.reloadData();
  return state;
}
