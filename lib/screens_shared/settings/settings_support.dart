import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jne_household_app/helper/report_mail.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_shared/help_screen.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:jne_household_app/widgets_shared/dialogs/report_issue_dialog.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

class SettingsSupportScreen extends StatelessWidget {
  const SettingsSupportScreen({super.key});

  Future<void> _replayTour(BuildContext context, BudgetState budgetState) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    await budgetState.updateTourCompleted(false);
    navigator.popUntil((route) => route.isFirst);
  }

  Future<void> _showLogs() async {
    final path = p.join((await getApplicationDocumentsDirectory()).path, 'PureBudget');
    final command = Platform.isWindows ? 'explorer' : Platform.isMacOS ? 'open' : 'xdg-open';
    await Process.run(command, [path]);
  }

  Future<void> _report(BuildContext context, BudgetState budgetState) async {
    final data = await showReportIssueDialog(context, budgetState);
    if (data.length == 2 && (Platform.isAndroid || Platform.isIOS)) await sendReportMail(data[0], data[1]);
  }

  @override
  Widget build(BuildContext context) {
    final budgetState = Provider.of<BudgetState>(context, listen: false);
    final mobile = Platform.isAndroid || Platform.isIOS;

    return SettingsPage(
      title: I18n.translate("settingsCategorySupport"),
      children: [
        SettingsGroup(children: [
          SettingsRow(
            icon: Icons.help_rounded,
            title: I18n.translate("help"),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HelpScreen())),
          ),
          if (mobile)
            SettingsRow(icon: Icons.tour_rounded, title: I18n.translate("replayTour"), onTap: () => _replayTour(context, budgetState)),
        ]),
        SettingsGroup(children: [
          SettingsRow(icon: Icons.bug_report_rounded, title: I18n.translate("report"), onTap: () => _report(context, budgetState)),
          if (!mobile)
            SettingsRow(icon: Icons.folder_open_rounded, title: I18n.translate("showLogs"), onTap: _showLogs),
        ]),
      ],
    );
  }
}
