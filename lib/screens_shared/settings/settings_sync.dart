import 'package:flutter/material.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_shared/remote_database.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:jne_household_app/widgets_shared/settings/export_import.dart';
import 'package:jne_household_app/widgets_shared/settings/restore_sync_backup.dart';
import 'package:provider/provider.dart';

class SettingsSyncScreen extends StatelessWidget {
  const SettingsSyncScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final budgetState = Provider.of<BudgetState>(context);

    return SettingsPage(
      title: I18n.translate("settingsCategorySync"),
      children: [
        SettingsGroup(children: [
          SettingsRow(
            icon: Icons.cloud_sync_rounded,
            title: I18n.translate("sharedDB"),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RemoteDatabase(budgetState: budgetState))),
          ),
        ]),
        RestoreSyncBackup(budgetState: budgetState),
        // replacing all data is only possible while nothing is shared
        ExportImport(showBackup: budgetState.settings.sharedDbUrl == "none"),
      ],
    );
  }
}
