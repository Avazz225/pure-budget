import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jne_household_app/helper/app_lock.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/main.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/screens_mobile/mobile_receipt_scanner.dart';
import 'package:jne_household_app/widgets_shared/dialogs/expense_dialog.dart';

class UriHandler {
  static const platform = MethodChannel('com.jne_solutions/uri');
  final Logger _logger = Logger();

  void setupListener(BudgetState state, DesignState designState) {
    platform.setMethodCallHandler((call) async {
      if (call.method == 'addExpense') {
        final categoryId = int.tryParse(call.arguments.toString());
        _logger.debug("Called addExpense with '$categoryId'", tag: "methodChannel");
        await whenUnlocked();
        _logger.debug("Total ${state.rawCategories.length} categories available", tag: "methodChannel");
        final category = state.rawCategories.where((c) => c.category.id == categoryId).firstOrNull;
        final context = navigatorKey.currentContext;
        if (categoryId == null || category == null || context == null || !context.mounted) {
          // Links can come from anywhere, e.g. from a widget showing a deleted category.
          _logger.info("Ignored addExpense for an unknown category", tag: "methodChannel");
          return;
        }
        final categoryName = category.category.name;
        _logger.debug("Called addExpense for '$categoryName'", tag: "methodChannel");

        bool res = await showExpenseDialog(
          context: context, 
          categoryId: categoryId, 
          category: categoryName, 
          accountId: state.settings.filterBudget, 
          bankAccounts: state.bankAccounts, 
          bankAccoutCount: state.bankAccounts.length,
          allowCamera: state.proStatusIsSet(mobileOnly: true),
          overrideBankAccount: state.categories.where((c) => c.categoryId == categoryId).firstOrNull?.overrideBankAccount,
        );
        if (res) {
          Navigator.of(navigatorKey.currentContext!).push(
            MaterialPageRoute(
              builder: (context) => ReceiptPage(
                baseCurrency: state.settings.currency, 
                budgetState: state, 
                designState: designState, 
                overrideCatId: categoryId, 
                closeAfterSuccess: true
              ),
            ),
          );
        }
      }
    });
  }
}