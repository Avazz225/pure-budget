import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:jne_household_app/services/format_date.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';

/// Restores the copy made before the first sync. Hidden while there is none.
class RestoreSyncBackup extends StatefulWidget {
  final BudgetState budgetState;

  const RestoreSyncBackup({super.key, required this.budgetState});

  @override
  State<RestoreSyncBackup> createState() => _RestoreSyncBackupState();
}

class _RestoreSyncBackupState extends State<RestoreSyncBackup> {
  DateTime? _date;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _loadDate();
  }

  Future<void> _loadDate() async {
    final date = await widget.budgetState.sharedDb.backupDate;
    if (mounted) setState(() => _date = date);
  }

  Future<void> _restore(String date) async {
    final shared = widget.budgetState.settings.sharedDbUrl != "none";
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AdaptiveAlertDialog(
        title: Text(I18n.translate("restoreSyncBackup")),
        content: SingleChildScrollView(
          child: Text([
            I18n.translate("restoreSyncBackupInfo", placeholders: {"date": date}),
            if (shared) I18n.translate("restoreSyncBackupShared"),
          ].join("\n\n")),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(I18n.translate("cancel"))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.pb.danger, foregroundColor: context.pb.surface),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(I18n.translate("restoreSyncBackupConfirm")),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _running = true);
    final restored = await widget.budgetState.restoreSyncBackup();
    if (!mounted) return;
    setState(() => _running = false);
    context.showSnackBar(restored ? "restoreSyncBackupDone" : "restoreSyncBackupFailed");
    await _loadDate();
  }

  @override
  Widget build(BuildContext context) {
    if (_date == null) return const SizedBox.shrink();
    final date = DateFormat.yMMMd(locale).add_Hm().format(_date!);
    return SettingsGroup(children: [
      SettingsRow(
        icon: Icons.settings_backup_restore_rounded,
        title: I18n.translate("restoreSyncBackup"),
        subtitle: date,
        trailing: _running ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
        onTap: _running ? null : () => _restore(date),
      ),
    ]);
  }
}
