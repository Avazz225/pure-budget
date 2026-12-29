import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/export_import.dart';
import 'package:jne_household_app/screens_mobile/mobile_in_app_purchase.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:jne_household_app/services/csv_export.dart';
import 'package:jne_household_app/services/format_date.dart';
import 'package:jne_household_app/services/pdf_export.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:provider/provider.dart';

class ExportImport extends StatelessWidget {
  /// Export and import of all data.
  final bool showBackup;

  const ExportImport({super.key, this.showBackup = true});

  Future<void> _import(BuildContext context, BudgetState budgetState) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AdaptiveAlertDialog(
        title: Text(I18n.translate("importData")),
        content: SingleChildScrollView(child: Text(I18n.translate("importInformation"))),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(I18n.translate("abortImportData"))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.pb.danger, foregroundColor: context.pb.surface),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(I18n.translate("confirmImportData")),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final result = await budgetState.importBackup();
    if (result == ImportResult.failed && context.mounted) context.showSnackBar("importFailed");
  }

  Future<void> _exportPdf(BuildContext context, BudgetState budgetState) async {
    String date(DateTime date) => formatDate(date.toIso8601String(), context, short: true);

    final interval = await showChoice(
      context,
      title: I18n.translate("exportPdfSelectPeriod"),
      items: {
        for (final (index, range) in budgetState.budgetRanges.indexed)
          range: index == 0 ? I18n.translate("currentRange") : "${date(range.start)} \u2013 ${date(range.end)}",
      },
    );
    if (interval == null) return;
    await PdfExportService.exportReport(
      interval: interval,
      currency: budgetState.settings.currency,
      filterBudget: budgetState.settings.filterBudget,
      appTitle: I18n.translate("appTitle"),
    );
  }

  @override
  Widget build(BuildContext context) {
    final budgetState = Provider.of<BudgetState>(context, listen: false);
    final isPro = budgetState.proStatusIsSet(simplePro: true);
    final canBuyHere = Platform.isAndroid || Platform.isIOS;

    return Column(
      spacing: 12,
      children: [
        if (showBackup)
          SettingsGroup(children: [
            SettingsRow(icon: Icons.upload_rounded, title: I18n.translate("exportData"), onTap: () => BackupManager.exportData()),
            SettingsRow(icon: Icons.download_rounded, title: I18n.translate("importData"), onTap: () => _import(context, budgetState)),
          ]),
        SettingsGroup(children: [
          SettingsRow(
            icon: Icons.table_chart_rounded,
            title: I18n.translate("exportCsv"),
            onTap: () => CsvExportService.exportExpenses(currency: budgetState.settings.currency, filterBudget: budgetState.settings.filterBudget),
          ),
          SettingsRow(
            icon: Icons.picture_as_pdf_rounded,
            title: I18n.translate("exportPdf"),
            subtitle: isPro ? null : I18n.translate("proFeature"),
            onTap: isPro
              ? () => _exportPdf(context, budgetState)
              : canBuyHere ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InAppPurchaseScreen())) : null,
          ),
        ]),
      ],
    );
  }
}
