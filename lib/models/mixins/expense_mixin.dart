import 'package:flutter/material.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/models/settings.dart';

/// Expense CRUD and cross-entity item moves.
mixin ExpenseMixin on ChangeNotifier {
  // ── State accessors ────��─────────────────────────────────��────────────────
  Settings get settings;
  List<PBInterval> get budgetRanges;
  int get range;
  List<AutoExpense> get autoExpenses;
  bool get sharedDbConnected;
  bool get syncInProgress;

  // ── Methods called on BudgetState / other mixins ���─────────────────────────
  Future<void> loadBudgets({int? overrideRange});
  Future<void> loadRanges();
  Future<void> syncSharedDb({bool manual = false, bool changeKey = false});

  // ── Implementation ─────────────��──────────────────────────────────────────

  Future<void> saveExpense(Expense expense) async {
    await expense.save();
    await loadRanges();
    await loadBudgets();
    notifyListeners();
    if (sharedDbConnected && !syncInProgress) syncSharedDb();
  }

  Future<void> deleteExpense(Expense expense) async {
    await expense.delete();
    await loadRanges();
    await loadBudgets();
    notifyListeners();
    if (sharedDbConnected && !syncInProgress) syncSharedDb();
  }

  Future<void> moveItem(
      int id, int newCatId, int newAccountId, bool autoExpense) async {
    if (!autoExpense) {
      await DatabaseHelper().moveExpense(id, newCatId, newAccountId);
    } else {
      await DatabaseHelper().moveAutoExpense(id, newCatId, newAccountId);
      final match = autoExpenses.where((aExp) => aExp.id == id);
      if (match.isNotEmpty) {
        match.first.categoryId = newCatId;
        match.first.accountId = newAccountId;
      }
    }
    await loadRanges();
    await loadBudgets();
    notifyListeners();
    if (sharedDbConnected && !syncInProgress) syncSharedDb();
  }
}
