import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/screens_mobile/mobile_in_app_purchase.dart';

/// Row that names a limit of the free version and leads to the upgrade.
Widget upgradeToProBtn(BuildContext context, String key, Map<String, String> placeholders) => ListTile(
  leading: Icon(Icons.workspace_premium_rounded, color: context.pb.accent),
  title: Text(I18n.translate(key, placeholders: placeholders)),
  trailing: const Icon(Icons.chevron_right_rounded),
  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InAppPurchaseScreen())),
);
