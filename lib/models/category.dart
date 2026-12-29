import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/category_budget_plain.dart';
import 'package:jne_household_app/models/category_plain.dart';

class Category {
  double budget;
  List<CategoryBudgetPlain> categoryBudgetsPlain;
  CategoryPlain category;


  Category({
    required this.budget,
    required this.categoryBudgetsPlain,
    required this.category
  });

  Future<double> getBudget(int intervalId) async {
    double totalBudget = 0.0;
    for (CategoryBudgetPlain cb in categoryBudgetsPlain) {
      totalBudget += await cb.getBudgetForInterval(intervalId);
    }
    return totalBudget;
  }

  /// The budget row that is shown and edited under [filter]; "*" stands for the
  /// default account.
  CategoryBudgetPlain? budgetFor(String filter) {
    final accountId = filter == "*" ? "-1" : filter;
    return categoryBudgetsPlain.where((cb) => cb.accountId.toString() == accountId).firstOrNull;
  }

  /// Changes the budget of the account behind [filter], other accounts keep theirs.
  void setBudget(String filter, double newBudget, int? overrideBankAccount) {
    var row = budgetFor(filter);
    if (row == null) {
      row = CategoryBudgetPlain({
        "categoryId": category.id,
        "accountId": filter == "*" ? -1 : int.parse(filter),
        "budget": newBudget
      });
      categoryBudgetsPlain.add(row);
    }
    row.budget = newBudget;
    row.overrideBankAccount = overrideBankAccount;
    budget = categoryBudgetsPlain.fold(0.0, (sum, cb) => sum + cb.budget);
  }

  /// A category without any budget counts as deleted. Under "*" that affects
  /// all accounts, otherwise only the filtered one.
  void clearBudget(String filter) {
    for (final row in categoryBudgetsPlain) {
      if (filter == "*" || row.accountId.toString() == filter) row.budget = 0;
    }
    budget = categoryBudgetsPlain.fold(0.0, (sum, cb) => sum + cb.budget);
  }

  Future<void> save() => DatabaseHelper().transaction((db) async {
    await category.save(dbObj: db);
    for (CategoryBudgetPlain c in categoryBudgetsPlain) {
      await c.save(dbObj: db);
    }
  });
}