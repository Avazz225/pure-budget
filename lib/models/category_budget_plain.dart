import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/realized_category_budgets.dart';
import 'package:sqflite/sqflite.dart';

class CategoryBudgetPlain {
  int? id;
  late int categoryId;
  late int accountId;
  late double budget;
  dynamic overrideBankAccount;

  CategoryBudgetPlain(Map<String, dynamic> values) {
    if (values.keys.contains("overrideBankAccount")) {
      if (values['overrideBankAccount'] == null) {
        overrideBankAccount = null;
      } else {
        overrideBankAccount = values['overrideBankAccount'] is int ? values['overrideBankAccount'] : int.tryParse(values['overrideBankAccount']) ?? values['overrideBankAccount'];
      }
    }
    if (values.keys.contains("id")) {
      id = values['id'] is int ? values['id'] : int.tryParse(values['id']) ?? values['id'];
    }

    categoryId = values['categoryId'] is int ? values['categoryId'] : int.tryParse(values['categoryId']) ?? values['categoryId'];
    accountId = values['accountId'] is int ? values['accountId'] : int.tryParse(values['accountId']) ?? values['accountId'];
    budget = values['budget'] is double ? values['budget'] : double.tryParse(values['budget']) ?? values['budget'];
  }

  Future<double> getBudgetForInterval(int intervalId) async {
    final rcb = await DatabaseHelper().genericSelect('realizedCategoryBudgets', limit: 1, filter: 'categoryId = ? AND accountId = ? AND intervalId = ?', filterArgs: [categoryId, accountId, intervalId]);
    if (rcb.isNotEmpty) {
      return rcb.first['budget'] is double ? rcb.first['budget'] : double.tryParse(rcb.first['budget'].toString()) ?? 0.0;
    } else {
      return 0.0;
    }
  }

  Map<String, dynamic> toMap() {
    return {
      // null has to be written too, it means "no override"
      'overrideBankAccount': overrideBankAccount,
      if (id != null) "id": id,
      'categoryId': categoryId,
      'accountId': accountId,
      'budget': budget
    };
  }

  Future<void> save({DatabaseExecutor? dbObj}) => DatabaseHelper().transaction((db) async {
    final helper = DatabaseHelper();
    final values = toMap();
    if (id == null) {
      id = await helper.genericInsert("categoryBudgets", values, dbObj: db);
    } else {
      await helper.genericUpdate("categoryBudgets", values, dbObj: db);
    }

    // The running interval shows its own copy of the budget
    final interval = await helper.genericSelect('intervals', filter: "accountId = ?", filterArgs: [accountId], order: "id DESC", onlyFirst: true, dbObj: db);
    if (interval == null) return;

    final snapshot = await helper.genericSelect(
      'realizedCategoryBudgets',
      filter: 'categoryId = ? AND accountId = ? AND intervalId = ?',
      filterArgs: [categoryId, accountId, interval['id']],
      onlyFirst: true,
      dbObj: db
    );
    final rcb = RealizedCategoryBudgets(snapshot ?? {
      'intervalId': interval['id'],
      'accountId': accountId,
      'budget': budget,
      'categoryId': categoryId
    });
    rcb.budget = budget;
    await rcb.save(dbObj: db);
  }, dbObj: dbObj);

  Future<void> delete() async {
    await DatabaseHelper().genericDelete("categoryBudgets", id!);
  }
}