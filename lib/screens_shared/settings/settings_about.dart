import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jne_household_app/consent_manager.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:jne_household_app/widgets_shared/dialogs/debug_import_file_dialog.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> openPrivacyPolicy() async {
  final url = Uri.parse(privacyNoticeUrl);
  if (await canLaunchUrl(url)) await launchUrl(url);
}

class SettingsAboutScreen extends StatefulWidget {
  /// Whether the user can change the consent for ads. Asks Google unless given.
  final Future<bool> Function()? adOptionsRequired;

  const SettingsAboutScreen({super.key, this.adOptionsRequired});

  @override
  State<SettingsAboutScreen> createState() => _SettingsAboutScreenState();
}

class _SettingsAboutScreenState extends State<SettingsAboutScreen> {
  bool _showAdOptions = false;

  @override
  void initState() {
    super.initState();
    _checkAdOptions();
  }

  Future<void> _checkAdOptions() async {
    final check = widget.adOptionsRequired ?? (Platform.isAndroid || Platform.isIOS ? ConsentManager().isPrivacyOptionsRequired : null);
    if (check == null) return;
    try {
      final required = await check();
      if (mounted) setState(() => _showAdOptions = required);
    } catch (e) {
      Logger().warning("Could not read the ad consent status: $e", tag: "consent");
    }
  }

  void _openAdOptions() => ConsentManager().showPrivacyOptionsForm((error) {
    if (error != null) Logger().warning("Ad privacy options: ${error.errorCode} ${error.message}", tag: "consent");
    _checkAdOptions();
  });

  @override
  Widget build(BuildContext context) {
    final budgetState = Provider.of<BudgetState>(context);

    return SettingsPage(
      title: I18n.translate("settingsCategoryAbout"),
      children: [
        SettingsGroup(children: [
          SettingsRow(icon: Icons.info_rounded, title: I18n.translate("appVersion", placeholders: {"version": appVersion})),
          SettingsRow(
            icon: Icons.privacy_tip_rounded,
            title: I18n.translate("privacyPolicy"),
            trailing: const Icon(Icons.open_in_new_rounded, size: 20),
            onTap: openPrivacyPolicy,
          ),
          if (_showAdOptions)
            SettingsRow(icon: Icons.ads_click_rounded, title: I18n.translate("adPrivacyOptions"), onTap: _openAdOptions),
        ]),
        if (kDebugMode)
          SettingsGroup(children: [
            SettingsRow(title: "DEBUG: Toggle pro", subtitle: "Current: ${budgetState.settings.isPro}", onTap: () => budgetState.updateIsPro(!budgetState.settings.isPro)),
            SettingsRow(title: "DEBUG: Fast import pbstate lang file", onTap: () => showDummyImportDialog(context, budgetState)),
          ]),
      ],
    );
  }
}
