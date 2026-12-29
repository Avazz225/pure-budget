import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:jne_household_app/widgets_shared/settings/language.dart';
import 'package:provider/provider.dart';

class SettingsGeneralScreen extends StatelessWidget {
  const SettingsGeneralScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final budgetState = Provider.of<BudgetState>(context);
    final settings = budgetState.settings;

    return SettingsPage(
      title: I18n.translate("settingsCategoryGeneral"),
      children: [
        SettingsGroup(children: [
          Language(budgetState: budgetState),
          SettingsRow(
            icon: Icons.payments_rounded,
            title: I18n.translate("currency"),
            subtitle: settings.currency,
            onTap: () => CurrencyDialog.show(context),
          ),
        ]),
        SettingsGroup(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Text(I18n.translate("bigNumberShows"), style: TextStyle(fontSize: 16, color: context.pb.ink)),
                PBSegments<bool>(
                  items: {true: I18n.translate("stillLeft"), false: I18n.translate("alreadySpent")},
                  value: settings.showAvailableBudget,
                  onChanged: budgetState.updateAvailableBudget,
                ),
              ],
            ),
          ),
          SettingsSwitch(title: I18n.translate("includePlannedSpendings"), value: settings.includePlanned, onChanged: budgetState.updateInclude),
          SettingsSwitch(title: I18n.translate("considerBalance"), value: settings.useBalance, onChanged: budgetState.updateUseBalance),
        ]),
      ],
    );
  }
}
