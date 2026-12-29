import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:jne_household_app/services/notification_service.dart';
import 'package:jne_household_app/widgets_shared/settings/reminder.dart';

class SettingsNotificationsScreen extends StatelessWidget {
  const SettingsNotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: I18n.translate("settingsCategoryNotifications"),
    children: [
      const ReminderSettingsWidget(),
      if (kDebugMode)
        SettingsGroup(children: [
          SettingsRow(title: "DEBUG: Show test notification", onTap: () => NotificationService().showTestNotification()),
          SettingsRow(title: "DEBUG: List scheduled notifications", onTap: () => NotificationService().listScheduledNotification()),
        ]),
    ],
  );
}
