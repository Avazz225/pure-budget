import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:home_widget/home_widget.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/models/export_import.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/models/settings.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/category.dart';
import 'package:jne_household_app/models/category_budget.dart';
import 'package:jne_household_app/models/category_options.dart';
import 'package:jne_household_app/models/category_rule.dart';
import 'package:flutter/material.dart';
import 'package:jne_household_app/helper/free_restrictions.dart';
import 'package:jne_household_app/models/mixins/auto_expense_mixin.dart';
import 'package:jne_household_app/models/mixins/bank_account_mixin.dart';
import 'package:jne_household_app/models/mixins/category_mixin.dart';
import 'package:jne_household_app/models/mixins/expense_mixin.dart';
import 'package:jne_household_app/models/mixins/settings_mutations_mixin.dart';
import 'package:jne_household_app/models/mixins/sync_mixin.dart';
import 'package:jne_household_app/services/background_jobs.dart';
import 'package:jne_household_app/services/category_budgets.dart';
import 'package:jne_household_app/services/dynamic_pots.dart';
import 'package:jne_household_app/services/widget_data.dart';
import 'package:jne_household_app/shared_database/storage_backend.dart';
import 'package:jne_household_app/shared_database/encryption_handler.dart';
import 'package:jne_household_app/shared_database/shared_database.dart';

class BudgetState extends ChangeNotifier
    with SyncMixin, SettingsMutationsMixin, BankAccountMixin, AutoExpenseMixin, CategoryMixin, ExpenseMixin {
  // Fields that satisfy abstract getter contracts declared in the mixins
  @override double totalBudget;
  @override double notAssignedBudget;
  Map<String, dynamic> resetInfo;
  @override List<CategoryBudget> categories;
  @override List<Category> rawCategories;
  @override List<AutoExpense> autoExpenses;
  @override List<AutoExpense> moneyFlows;
  @override List<PBInterval> budgetRanges;
  @override List<BankAccount> bankAccounts;
  @override int range;
  int selectedStatisticIndex;
  bool isSetupComplete;
  @override bool sharedDbConnected;
  @override SharedDatabase sharedDb;
  @override bool syncInProgress;
  @override Settings settings;
  @override Map<int, CategoryOptions> categoryOptions = {};
  @override List<CategoryRule> categoryRules = [];

  BudgetState._({
    required this.totalBudget,
    required this.rawCategories,
    required this.categories,
    required this.notAssignedBudget,
    required this.autoExpenses,
    required this.budgetRanges,
    required this.range,
    required this.selectedStatisticIndex,
    required this.isSetupComplete,
    required this.bankAccounts,
    required this.moneyFlows,
    required this.sharedDbConnected,
    required this.sharedDb,
    required this.syncInProgress,
    required this.resetInfo,
    required this.settings
  });

  factory BudgetState({
    required double totalBudget,
    required List<Category> rawCategories,
    required Map<String, dynamic> resetInfo,
    required List<AutoExpense> autoExpenses,
    required bool isSetupComplete,
    required List<BankAccount> bankAccounts,
    required List<AutoExpense> moneyFlows,
    required Settings settings
  }) {
    return BudgetState._(
      totalBudget: totalBudget,
      rawCategories: rawCategories,
      categories: [],
      budgetRanges: [],
      range: 0,
      notAssignedBudget: totalBudget,
      autoExpenses: autoExpenses,
      selectedStatisticIndex: 0, 
      isSetupComplete: isSetupComplete,
      bankAccounts: bankAccounts,
      moneyFlows: moneyFlows,
      sharedDbConnected: false,
      sharedDb: SharedDatabase(DatabaseHelper()),
      syncInProgress: false,
      resetInfo: resetInfo,
      settings: settings
    );
  }

  static Future<BudgetState> initialize({
    required double totalBudget,
    required List<Category> rawCategories,
    required Map<String, dynamic> resetInfo,
    required List<AutoExpense> autoExpenses,
    required bool isSetupComplete,
    required List<BankAccount> bankAccounts,
    required List<AutoExpense> moneyFlows,
    required Settings settings
  }) async {
    final instance = BudgetState(
      totalBudget: totalBudget,
      rawCategories: rawCategories,
      resetInfo: resetInfo,
      autoExpenses: autoExpenses,
      isSetupComplete: isSetupComplete,
      bankAccounts: bankAccounts,
      moneyFlows: moneyFlows,
      settings: settings
    );

    await instance.sharedDb.initialize();

    instance.saveWidgetData("currency", settings.currency);
    instance.saveWidgetData("totalConnector", (settings.showAvailableBudget) ? I18n.translate("availableStr") : I18n.translate("spentStr"));
    instance.saveWidgetData("totalFrom", I18n.translate("from"));
    instance.saveWidgetData("language", I18n.language);

    await instance.loadRanges();
    await instance.loadBankAccounts();
    await instance.loadBudgets();
    instance.saveWidgetData("totalBudget", instance.totalBudget);
    return instance;
  }

  // initSharedDb, syncSharedDb, getRegisteredRemoteDevices,
  // updateRemoteDeviceMetadata, changeBlockStatus → SyncMixin

  void setSetupComplete() {
    isSetupComplete = true;
    notifyListeners();
  }

  Future<void>? _upkeep;

  /// Brings the app up to date after a start and on every resume: starts new
  /// intervals that are due and syncs. Calls while one is still going join it.
  ///
  /// The sync comes first, so what another device already booked is known here.
  Future<void> syncAndRunJobs({DateTime? now}) =>
    _upkeep ??= _syncAndRunJobs(now).whenComplete(() => _upkeep = null);

  Future<void> _syncAndRunJobs(DateTime? now) async {
    final shared = settings.sharedDbUrl != "none";

    // without a new interval only late credit card bookings can be left to do
    if (shared) await syncSharedDb(manual: await checkNewInterval(now: now));
    bool changed;
    try {
      changed = await backgroundJobs(now: now);
    } catch (e, stack) {
      // other accounts may have been processed
      Logger().error("Background jobs failed: $e\n$stack", tag: "background jobs");
      changed = true;
    }
    if (!changed) return;
    await reloadData();
    if (shared && sharedDbConnected) await syncSharedDb(manual: true);
  }

  /// Replaces all data with a backup, chosen by the user unless [path] is given.
  Future<ImportResult> importBackup({String? path}) async {
    final result = await BackupManager.importDataFromFile(path: path);
    if (result == ImportResult.success) await reloadAfterImport();
    return result;
  }

  /// Brings back the data from before the first sync and ends the connection,
  /// because the next sync would undo it. Nothing has changed if it fails.
  Future<bool> restoreSyncBackup() async {
    final url = settings.sharedDbUrl;
    // From here on no sync starts any more, a running one is waited for.
    settings.sharedDbUrl = "none";
    try {
      await settings.save();
      await sharedDb.restoreBackup();
    } catch (e) {
      Logger().error("Restoring the copy failed: $e", tag: "sharedDatabase");
      settings.sharedDbUrl = url;
      await settings.save();
      notifyListeners();
      return false;
    }
    try {
      if (url != "none") await disconnectSharedDb();
      await reloadAfterImport();
    } catch (e) {
      Logger().error("Reloading after restoring failed: $e", tag: "sharedDatabase");
    }
    return true;
  }

  /// Ends the connection to the shared database and forgets its credentials.
  Future<void> disconnectSharedDb() async {
    await updateSharedDbUrl("none");
    try {
      await EncryptionHelper.clearPendingKey();
    } catch (_) {
      // The connection is already removed; a leftover key is harmless.
    }
    resetStorageConnections();
  }

  Future<void> reloadAfterImport() async {
    settings = await DatabaseHelper().getSettings();
    try {
      // backups may be old or come from a version without intervals
      await backgroundJobs();
    } catch (e) {
      Logger().error("Background jobs after import failed: $e", tag: "import");
    }
    final accounts = await DatabaseHelper().getBankAccounts(null);
    if (settings.filterBudget != "*" && !accounts.any((acc) => acc.id.toString() == settings.filterBudget)) {
      settings.filterBudget = "*";
      await settings.save();
    }
    await reloadData();
  }

  // state loading
  @override
  Future<void> reloadData() async {
    DatabaseHelper db = DatabaseHelper();
    rawCategories = await db.getCategories(settings.filterBudget);
    moneyFlows = await db.getMoneyFlows();
    bankAccounts = await db.getBankAccounts(moneyFlows);
    autoExpenses = await db.getAutoExpenses();
    if (bankAccounts.isEmpty) {
      resetInfo = {"principle": "monthStart", "day": 1};
    } else if (settings.filterBudget == "*") {
      resetInfo = {"principle": bankAccounts[0].budgetResetPrinciple, "day":bankAccounts[0].budgetResetDay};
    } else {
      final match = bankAccounts.where((acc) => acc.id == int.tryParse(settings.filterBudget));
      if (match.isEmpty) {
        resetInfo = {"principle": bankAccounts[0].budgetResetPrinciple, "day":bankAccounts[0].budgetResetDay};
      } else {
        resetInfo = {"principle": match.first.budgetResetPrinciple, "day": match.first.budgetResetDay};
      }
    }

    await loadMoneyFlows();
    await loadRanges();        // must come before loadBankAccounts (which needs budgetRanges)
    await loadBankAccounts();
    await loadBudgets();

    notifyListeners();
    
    if (kDebugMode) {
      for (final r in budgetRanges) {
        Logger().debug("Rangeid: ${r.id}, start: ${r.start}, end: ${r.end}", tag: "PresentRanges");
      }
    }
    saveWidgetData("totalBudget", totalBudget);
  }

  @override
  Future<void> loadBudgets({int? overrideRange}) async {
    final cats = await DatabaseHelper().getCategories(settings.filterBudget);

    // no interval yet, e.g. right after a reset
    final Map<int, double> spent = budgetRanges.isEmpty ? {} :
      await DatabaseHelper().getSpentByCategory(settings.filterBudget, budgetRanges[overrideRange ?? range], settings.includePlanned, bankAccounts);
    final Map<int, double> budgets = budgetRanges.isEmpty ? {} :
      await DatabaseHelper().getBudgetsForInterval(budgetRanges[range].id!, settings.filterBudget);

    final helper = CategoryBudgets();
    categoryOptions = await helper.loadOptions();
    await storePotBudgets(bankAccounts, categoryOptions.values);
    final List rules = await DatabaseHelper().genericSelect("categoryRules", order: "position, id");
    categoryRules = rules.map((rule) => CategoryRule.fromMap(rule)).toList();
    Map<int, double> carried = {};
    if (budgetRanges.isNotEmpty) {
      final current = budgetRanges[overrideRange ?? range];
      budgets.addAll(await helper.fixedTotals(settings.filterBudget, current, bankAccounts, categoryOptions.values));
      carried = await helper.carriedOver(settings.filterBudget, current, bankAccounts, categoryOptions.values);
    }

    categories = cats.map((cat) => CategoryBudget(
      categoryId: cat.category.id!,
      category: cat.category.name,
      budget: budgets[cat.category.id] ?? 0.0,
      spent: spent[cat.category.id] ?? 0.0,
      color: colorFromHex(cat.category.color)!,
      position: cat.category.position,
      overrideBankAccount: cat.budgetFor(settings.filterBudget)?.overrideBankAccount,
      icon: categoryOptions[cat.category.id]?.icon,
      fixedOnly: categoryOptions[cat.category.id]?.fixedOnly ?? false,
      carriedOver: carried[cat.category.id] ?? 0.0,
    )).toList();

    calcNotAssignedBudget();
    updateTotalSpentWidget();
  }

  @override
  Future<void> loadRanges() async {
    int maxRange = (proStatusIsSet(simplePro: true, inverted: true)) ? maxFreeRanges : maxProRanges;

    budgetRanges = await DatabaseHelper().getIntervals(limit: maxRange, filter: "accountId = ?", filterArgs: [settings.filterBudget == "*" ? -1 : settings.filterBudget], order: "start DESC");
    if (budgetRanges.length - 1 < range){
      range = budgetRanges.length - 1;
    }

    if (range < 0) {
      range = 0;
    }
  }

  @override
  Future<void> loadBankAccounts() async {
    final intervalId = budgetRanges.isNotEmpty
        ? budgetRanges[range.clamp(0, budgetRanges.length - 1)].id
        : null;
    bankAccounts = await DatabaseHelper().getBankAccounts(moneyFlows, intervalId: intervalId);
    double available(BankAccount acc) => acc.income + (settings.useBalance ? acc.balance : 0.0);
    if (settings.filterBudget == "*") {
      totalBudget = bankAccounts.fold(0.0, (sum, acc) => sum + available(acc));
    } else {
      // For a single account, money from the other accounts is income as well
      totalBudget = bankAccounts
        .where((acc) => acc.id.toString() == settings.filterBudget)
        .fold(0.0, (sum, acc) => sum + available(acc) + acc.transfers);
    }
  }

  @override
  Future<void> loadMoneyFlows() async {
    moneyFlows = await DatabaseHelper().getMoneyFlows();
  }

  @override
  void calcNotAssignedBudget() {
    notAssignedBudget = totalBudget - categories.fold(0.0, (sum, cat) => sum + cat.budget);
  }

  // updateFrequency … updateSharedDbUrl, getRegisteredRemoteDevices,
  // updateRemoteDeviceMetadata → SettingsMutationsMixin
  // updateRangeSelection, moneyFlowOnce → BankAccountMixin
  // addBankAccount, updateOrDeleteBankAccount, getTransfers → BankAccountMixin

  // addBankAccount … getTransfers → BankAccountMixin
  // addRateAutoExpense … updateOrDeleteAutoExpense → AutoExpenseMixin
  // insertCategory … getCategoryBudget → CategoryMixin
  // saveExpense … moveItem → ExpenseMixin

  @override
  void updateTotalSpentWidget() {
    // the widgets always show the current interval
    if (range != 0 || !Platform.isAndroid && !Platform.isIOS) return;
    final spent = categories.fold(0.0, (sum, cat) => sum + cat.spent);
    final showLeft = settings.showAvailableBudget;
    saveWidgetData("fractionTotalBudget", showLeft ? totalBudget - spent : spent);
    WidgetData.total(budget: totalBudget, spent: spent, currency: settings.currency, showLeft: showLeft).forEach(saveWidgetData);
    saveWidgetData("categoryList", WidgetData.categoryList(categories, notAssigned: notAssignedBudget, currency: settings.currency, showLeft: showLeft));
  }

  final Map<String, dynamic> _widgetData = {};
  bool _widgetRefreshPending = false;

  @override
  Future<void> saveWidgetData(String id, dynamic data) async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    if (data is double) {
      data = I18n.normalizeValueString(data);
    }
    if (data is! String) {
      Logger().error("Unknown data type for widget", tag: "widgetData");
      return;
    }
    if (_widgetData[id] == data) return;
    _widgetData[id] = data;
    await HomeWidget.saveWidgetData<String>(id, data);
    Logger().debug("Saved widget data '$data' to '$id'", tag: "widgetData");
    _refreshWidgets();
  }

  /// Several values usually change together, so they share one refresh.
  Future<void> _refreshWidgets() async {
    if (_widgetRefreshPending) return;
    _widgetRefreshPending = true;
    await Future.delayed(const Duration(milliseconds: 100));
    _widgetRefreshPending = false;

    if (Platform.isAndroid) {
      await HomeWidget.updateWidget(qualifiedAndroidName: '$androidQualifiedName.glance.TotalBudgetReceiver');
      await HomeWidget.updateWidget(qualifiedAndroidName: '$androidQualifiedName.glance.CategoriesReceiver');
    } else {
      await HomeWidget.updateWidget(iOSName: 'TotalBudgetWidget');
      await HomeWidget.updateWidget(iOSName: 'CategoriesWidget');
    }
  }

  bool proStatusIsSet({bool desktop=false, bool mobileOnly=false, bool simplePro = false, bool inverted = false, bool ignoreDebugMode = false}) {
    bool result;
    if (!ignoreDebugMode) {
      if (kDebugMode && mobileOnly) {
        result = true && (Platform.isAndroid || Platform.isIOS);
        Logger().debug("Pro status returned $result; DEBUGMODE - MOBILE", tag: "proStatus");
        return result;
      } else if (kDebugMode) {
        result = true;
        Logger().debug("Pro status returned $result; DEBUGMODE", tag: "proStatus");
        return result;
      }
    }

    if (simplePro && !(Platform.isAndroid || Platform.isIOS)) {
      result = (desktopIsDefaultPro || settings.isDesktopPro);
      Logger().debug("Pro status returned $result; SIMPLE - DESKTOP", tag: "proStatus");
      return result;
    }

    if (desktop) {
      result = (desktopIsDefaultPro || settings.isDesktopPro);
      Logger().debug("Pro status returned $result; DESKTOP ONLY", tag: "proStatus");
    } else if (mobileOnly && inverted) {
      result = !settings.isPro && (Platform.isAndroid || Platform.isIOS);
      Logger().debug("Pro status returned $result; MOBILE ONLY - INVERTED", tag: "proStatus");
    } else if (mobileOnly) {
      result = settings.isPro && (Platform.isAndroid || Platform.isIOS);
      Logger().debug("Pro status returned $result; MOBILE ONLY", tag: "proStatus");
    } else if (inverted) {
      result = !settings.isPro;
      Logger().debug("Pro status returned $result; INVERTED", tag: "proStatus");
    } else {
      result = settings.isPro;
      Logger().debug("Pro status returned $result; DEFAULT", tag: "proStatus");
    }

    return result;
  }
}
