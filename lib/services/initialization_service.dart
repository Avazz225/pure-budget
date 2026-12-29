import 'package:flutter/foundation.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:jne_household_app/logger.dart';

import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/models/settings.dart';
import 'package:jne_household_app/services/background_jobs.dart';

class InitializationData {
  final BudgetState budgetState;
  final DesignState designState;

  InitializationData({required this.budgetState, required this.designState});
}

class InitializationService {
  /// A failing job must never keep the app from starting.
  static Future<bool> _runJobs(DatabaseHelper dbHelper) async {
    try {
      return await backgroundJobs(dbHelper: dbHelper);
    } catch (e, stack) {
      Logger().error("Background jobs failed: $e\n$stack", tag: "initialization Service");
      return false;
    }
  }

  static Future<InitializationData> initializeApp() async {
    // set language
    final defaultLocale = PlatformDispatcher.instance.locale;

    await I18n.load(defaultLocale.toString(), locale: defaultLocale);

    // create database connector
    DatabaseHelper dbHelper = DatabaseHelper();

    // get settings
    Settings settings = await dbHelper.getSettings();

    if (settings.sharedDbUrl == "none" && await checkNewInterval(dbHelper: dbHelper)) {
      // execute asnyc jobs
      Logger().debug("Processing background jobs", tag: "initialization Service");
      await _runJobs(dbHelper);
      Logger().debug("Processing background jobs done.", tag: "initialization Service");
    }

    // refresh settings
    settings = await dbHelper.getSettings();

    // Load language settings (if set manually), before the widget texts are built
    if (settings.language != "auto") {
      await I18n.load(settings.language);
    }

    // update filter
    String filter = settings.filterBudget;

    // read money flows
    final moneyFlows = await dbHelper.getMoneyFlows();

    // read rest of data
    final bankAccounts = await dbHelper.getBankAccounts(moneyFlows);
    if (bankAccounts.where((acc) => acc.id.toString() == filter).isEmpty){
      filter = "*";
      if (settings.filterBudget != filter) {
        // The filtered account no longer exists
        settings.filterBudget = filter;
        await settings.save();
      }
    }
    final categories = await dbHelper.getCategories(filter);
    final autoExpenses = await dbHelper.getAutoExpenses();
    
    Map<String, dynamic> resetInfo;

    // read resetInfo — guard against empty list (e.g. after a failed import)
    if (bankAccounts.isEmpty) {
      resetInfo = {"principle": "monthStart", "day": 1};
    } else if (filter == "*") {
      resetInfo = {"principle": bankAccounts[0].budgetResetPrinciple, "day": bankAccounts[0].budgetResetDay};
    } else {
      final match = bankAccounts.where((acc) => acc.id == int.tryParse(filter));
      final src = match.isEmpty ? bankAccounts[0] : match.first;
      resetInfo = {"principle": src.budgetResetPrinciple, "day": src.budgetResetDay};
    }

    // determine whether app has been set up
    final bool isSetupComplete = bankAccounts.isNotEmpty &&
        (bankAccounts[0].balance != 0.00 || bankAccounts[0].income != 0.00 || categories.length != 1);

    // Initialize BudgetState
    final budgetState = await BudgetState.initialize(
      totalBudget: 0, // calculated by initialize
      rawCategories: categories,
      resetInfo: resetInfo,
      autoExpenses: autoExpenses,
      isSetupComplete: isSetupComplete,
      bankAccounts: bankAccounts,
      moneyFlows: moneyFlows,
      settings: settings
    );

    // With a shared database, BudgetState.syncAndRunJobs starts the new interval
    // after the first frame: it has to sync before, and the network may be slow.

    Map<String, dynamic> designData = await dbHelper.genericSelect("design", onlyFirst: true);

    final designState = DesignState.initialize(
      layoutMainVertical: designData["layoutMainVertical"] == 1,
      categoryMainStyle: designData["categoryMainStyle"] as int,
      addExpenseStyle: designData["addExpenseStyle"] as int,
      arcStyle: designData["arcStyle"] as int,
      arcSegmentsRounded: designData["arcSegmentsRounded"] == 1,
      arcWidth: designData["arcWidth"] as double,
      arcPercent: designData["arcPercent"] as double,
      dialogSolidBackground: designData["dialogSolidBackground"] == 1,
      appBackgroundSolid: designData["appBackgroundSolid"] == 1,
      appBackground: designData["appBackground"] as int,
      customBackgroundPath: designData["customBackgroundPath"] as String,
      customBackgroundBlur: designData["customBackgroundBlur"] == 1,
      mainMenuStyle: designData["mainMenuStyle"] as int,
      blurIntensity: designData["blurIntensity"] as double,
      customGradient: designData["customGradient"] as String,
      intervalStyle: designData["intervalStyle"] as int,
      goMobileBannerDismissed: designData["goMobileBannerDismissed"] == 1,
      liquidGlassMode: designData["liquidGlassMode"] == 1,
      navBarStyle: designData["navBarStyle"] as int,
      themeMode: designData["themeMode"] as int? ?? 0,
    );

    // Initialize date formatting
    await initializeDateFormatting(defaultLocale.toString());

    return InitializationData(budgetState: budgetState, designState: designState);
  }
}