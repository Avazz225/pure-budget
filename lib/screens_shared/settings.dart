import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_mobile/mobile_in_app_purchase.dart';
import 'package:jne_household_app/screens_shared/customization_screen.dart';
import 'package:jne_household_app/screens_shared/settings/settings_about.dart';
import 'package:jne_household_app/screens_shared/settings/settings_accounts.dart';
import 'package:jne_household_app/screens_shared/settings/settings_general.dart';
import 'package:jne_household_app/screens_shared/settings/settings_notifications.dart';
import 'package:jne_household_app/screens_shared/settings/settings_support.dart';
import 'package:jne_household_app/screens_shared/settings/settings_sync.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:jne_household_app/services/desktop_pro_upgrade_manager.dart';
import 'package:provider/provider.dart';

typedef _Section = ({String key, IconData icon, WidgetBuilder builder});

/// The list of settings. Wide windows show the chosen section next to it.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static final _mobile = Platform.isAndroid || Platform.isIOS;
  /// One navigator per section, so that a section starts at its first screen.
  final _panes = <String, GlobalKey<NavigatorState>>{};
  String _selected = "settingsCategoryGeneral";

  List<_Section> _sections(BudgetState budgetState) => [
    (key: "settingsCategoryGeneral", icon: Icons.tune_rounded, builder: (_) => const SettingsGeneralScreen()),
    if (budgetState.bankAccounts.length > 1 || _mobile)
      (key: "settingsCategoryAccounts", icon: Icons.account_balance_rounded, builder: (_) => const SettingsAccountsScreen()),
    (key: "settingsCategoryAppearance", icon: Icons.palette_rounded, builder: (_) => const CustomizationScreen()),
    if (!Platform.isWindows)
      (key: "settingsCategoryNotifications", icon: Icons.notifications_rounded, builder: (_) => const SettingsNotificationsScreen()),
    (key: "settingsCategorySync", icon: Icons.sync_rounded, builder: (_) => const SettingsSyncScreen()),
    (key: "settingsCategorySupport", icon: Icons.help_rounded, builder: (_) => const SettingsSupportScreen()),
    (key: "settingsCategoryAbout", icon: Icons.info_rounded, builder: (_) => const SettingsAboutScreen()),
  ];

  void _upgrade(BudgetState budgetState) {
    if (_mobile) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InAppPurchaseScreen()));
    } else {
      ProUpgradeManager().ensureProUpgrade(isProLocally: budgetState.settings.isDesktopPro, budgetState: budgetState);
    }
  }

  @override
  Widget build(BuildContext context) {
    final budgetState = Provider.of<BudgetState>(context);
    final wide = context.isWide;
    final sections = _sections(budgetState);
    // a section can disappear, e.g. with the second account
    final current = sections.firstWhere((s) => s.key == _selected, orElse: () => sections.first);
    final isPro = _mobile ? budgetState.settings.isPro : budgetState.settings.isDesktopPro;

    final list = SettingsPage(
      title: I18n.translate("settings"),
      children: [
        // Linux has no store
        if (!isPro && !Platform.isLinux)
          SettingsGroup(children: [
            SettingsRow(icon: Icons.workspace_premium_rounded, title: I18n.translate("upgradeToPro"), onTap: () => _upgrade(budgetState)),
          ]),
        SettingsGroup(children: [
          for (final section in sections)
            SettingsRow(
              icon: section.icon,
              title: I18n.translate(section.key),
              selected: wide && section.key == current.key,
              onTap: () => wide
                ? setState(() => _selected = section.key)
                : Navigator.of(context).push(MaterialPageRoute(builder: section.builder)),
            ),
        ]),
      ],
    );
    if (!wide) return list;

    final pane = _panes.putIfAbsent(current.key, GlobalKey<NavigatorState>.new);
    return Material(
      color: context.pb.bg,
      child: Row(
        children: [
          SizedBox(width: 340, child: list),
          const VerticalDivider(),
          Expanded(
            child: NavigatorPopHandler(
              onPopWithResult: (_) => pane.currentState?.maybePop(),
              child: ClipRect(
                child: Navigator(key: pane, onGenerateRoute: (_) => MaterialPageRoute(builder: current.builder)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
