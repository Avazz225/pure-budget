import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/category.dart';
import 'package:jne_household_app/models/category_budget.dart';
import 'package:jne_household_app/models/category_options.dart';
import 'package:jne_household_app/models/category_rule.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/models/settings.dart';

/// Category CRUD: insert, update, sort, reorder, and raw-category saves.
mixin CategoryMixin on ChangeNotifier {
  // ── State accessors ───────────────────────────────────────────────────────
  Settings get settings;
  List<Category> get rawCategories;
  set rawCategories(List<Category> v);
  List<CategoryBudget> get categories;
  double get notAssignedBudget;
  Map<int, CategoryOptions> get categoryOptions;
  List<CategoryRule> get categoryRules;
  List<PBInterval> get budgetRanges;

  bool get sharedDbConnected;
  bool get syncInProgress;

  // ── Methods called on BudgetState / other mixins ──────────────────────────
  Future<void> loadBudgets({int? overrideRange});
  void calcNotAssignedBudget();
  void updateTotalSpentWidget();
  Future<void> syncSharedDb({bool manual = false, bool changeKey = false});

  // ── Implementation ────────────────────────────────────────────────────────

  /// Categories a manual expense may be booked into.
  List<CategoryBudget> get bookableCategories => categories.where((c) => !c.fixedOnly).toList();

  /// Changes the options of a category; only what is passed changes.
  Future<void> updateCategoryOptions(int categoryId, {String? icon, bool? fixedOnly, bool? rollover}) async {
    final options = categoryOptions[categoryId] ?? CategoryOptions(categoryId: categoryId);
    if (icon != null) options.icon = icon;
    if (fixedOnly != null) options.fixedOnly = fixedOnly;
    if (rollover == false || options.fixedOnly) {
      options.rolloverSince = null;
    } else if (rollover == true) {
      // the running interval is the first one that can leave something over
      options.rolloverSince ??= budgetRanges.isEmpty ? DateTime.now() : budgetRanges.first.start;
    }
    await options.save();
    categoryOptions[categoryId] = options;
    await loadBudgets();
    notifyListeners();
    if (sharedDbConnected && !syncInProgress) syncSharedDb();
  }

  Future<void> saveCategoryRule(CategoryRule rule) async {
    await rule.save();
    await loadBudgets();
    notifyListeners();
    if (sharedDbConnected && !syncInProgress) syncSharedDb();
  }

  Future<void> deleteCategoryRule(CategoryRule rule) async {
    await rule.delete();
    await loadBudgets();
    notifyListeners();
    if (sharedDbConnected && !syncInProgress) syncSharedDb();
  }

  /// The category the rules suggest for [description]. Dynamic pots and deleted
  /// categories are never suggested.
  int? suggestCategory(String description) {
    final bookable = bookableCategories.map((c) => c.categoryId).toSet();
    for (final rule in categoryRules) {
      if (bookable.contains(rule.categoryId) && rule.matches(description)) return rule.categoryId;
    }
    return null;
  }

  Future<int> insertCategory(Category category) async {
    final newPos = rawCategories.length;
    await category.save();
    rawCategories.add(category);
    categories.add(CategoryBudget(
      categoryId: category.category.id!,
      category: category.category.name,
      budget: category.budgetFor(settings.filterBudget)?.budget ?? 0.0,
      spent: 0.0,
      color: colorFromHex(category.category.color)!,
      position: newPos,
      overrideBankAccount: category.budgetFor(settings.filterBudget)?.overrideBankAccount,
    ));
    sortRawCategories();
    sortCategories();
    calcNotAssignedBudget();
    notifyListeners();

    if (sharedDbConnected && !syncInProgress) syncSharedDb();
    _pushCategoryWidget();
    return category.category.id!;
  }

  void updateCategory(CategoryBudget oldCategory, CategoryBudget newCategory) {
    final index = categories.indexOf(oldCategory);
    if (index != -1) {
      categories[index] = newCategory;
      notifyListeners();
    }
    _pushCategoryWidget();
  }

  void sortCategories() {
    categories.sort((a, b) => b.position.compareTo(a.position));
    _pushCategoryWidget();
  }

  void sortRawCategories() {
    rawCategories.sort((a, b) => b.category.position.compareTo(a.category.position));
  }

  Future<void> updateRawCategory(Category updatedCategory) async {
    await updatedCategory.save();
    rawCategories = await DatabaseHelper().getCategories(settings.filterBudget);
    await loadBudgets();
    calcNotAssignedBudget();
    notifyListeners();
    if (sharedDbConnected && !syncInProgress) syncSharedDb();
    _pushCategoryWidget();
  }

  /// Deletes [category]: under "*" for all accounts, otherwise for the filtered
  /// one. Its expenses stay.
  Future<void> deleteCategory(Category category) async {
    category.clearBudget(settings.filterBudget);
    final id = category.category.id!;
    if (category.budget == 0.0 || settings.filterBudget == "*") {
      await categoryOptions.remove(id)?.delete();
      for (final rule in categoryRules.where((rule) => rule.categoryId == id).toList()) {
        await rule.delete();
      }
    }
    await updateRawCategory(category);
  }

  Future<void> saveCategoryOrder() async {
    final positions = <Map<String, int>>[];
    for (final cat in rawCategories) {
      positions.add({"id": cat.category.id!, "pos": cat.category.position});
      final cb = categories.firstWhere((c) => c.categoryId == cat.category.id);
      cb.position = cat.category.position;
    }
    await DatabaseHelper().updatePositions(positions);
    sortRawCategories();
    sortCategories();
    notifyListeners();
    if (sharedDbConnected && !syncInProgress) syncSharedDb();
  }

  double getCategoryBudget(String category) {
    if (category == "__undefined_category_name__") return notAssignedBudget;
    try {
      return categories
          .firstWhere((item) => item.category == category,
              orElse: () => throw Exception('Category not found'))
          .budget;
    } catch (_) {
      return notAssignedBudget;
    }
  }

  // ── Private ───────────────────────────────────────────────────────────────

  void _pushCategoryWidget() => updateTotalSpentWidget();
}
