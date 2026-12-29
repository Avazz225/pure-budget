import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jne_household_app/helper/app_lock.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:provider/provider.dart';

class SettingsAccountsScreen extends StatelessWidget {
  const SettingsAccountsScreen({super.key});

  Map<String, String> _filters(BudgetState budgetState) => {
    "*": I18n.translate("allAcc"),
    for (final account in budgetState.bankAccounts)
      if (!account.isCreditCard)
        "${account.id}": account.name == "__undefined_account_name__" ? I18n.translate("unassignedAccount") : account.name,
  };

  Future<void> _pickFilter(BuildContext context, BudgetState budgetState) async {
    final filter = await showChoice(
      context,
      title: I18n.translate("filterBankAccount"),
      items: _filters(budgetState),
      value: budgetState.settings.filterBudget,
    );
    if (filter != null) await budgetState.updateFilter(filter);
  }

  /// Only someone who can unlock the device may change the lock.
  Future<void> _setLock(BuildContext context, BudgetState budgetState, bool value) async {
    if (await confirmIdentity()) await budgetState.updateLockApp(value);
  }

  @override
  Widget build(BuildContext context) {
    final budgetState = Provider.of<BudgetState>(context);

    return SettingsPage(
      title: I18n.translate("settingsCategoryAccounts"),
      children: [
        SettingsGroup(children: [
          if (budgetState.bankAccounts.length > 1)
            SettingsRow(
              icon: Icons.account_balance_wallet_rounded,
              title: I18n.translate("filterBankAccount"),
              subtitle: _filters(budgetState)[budgetState.settings.filterBudget],
              onTap: () => _pickFilter(context, budgetState),
            ),
          if (Platform.isAndroid || Platform.isIOS)
            SettingsSwitch(
              title: I18n.translate("lockApp"),
              value: budgetState.settings.lockApp,
              onChanged: (value) => _setLock(context, budgetState, value),
            ),
        ]),
      ],
    );
  }
}
