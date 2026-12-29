import 'package:flutter/material.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/reminder_settings.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:jne_household_app/services/notification_service.dart';

class ReminderSettingsWidget extends StatefulWidget {
  const ReminderSettingsWidget({super.key});

  @override
  State<ReminderSettingsWidget> createState() => _ReminderSettingsWidgetState();
}

class _ReminderSettingsWidgetState extends State<ReminderSettingsWidget> {
  bool _enabled = false;
  TimeOfDay _time = const TimeOfDay(hour: 20, minute: 0);
  Set<WeekDay> _days = {};

  final _service = NotificationService();

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final loaded = await _service.loadReminder();
    if (!mounted) return;
    setState(() {
      if (loaded != null) {
        _enabled = loaded.enabled;
        _time = loaded.time;
        _days = loaded.days;
      } else {
        final def = ReminderSettings.defaultDaily();
        _enabled = def.enabled;
        _time = def.time;
        _days = def.days;
      }
    });
  }

  Future<void> _pickTime() async {
    final newTime = await showTimePicker(
      context: context,
      initialTime: _time,
    );
    if (newTime != null) {
      setState(() => _time = newTime);
    }
  }

  Future<void> _saveSettings() async {
    final settings = ReminderSettings(
      enabled: _enabled,
      time: _time,
      days: _days,
    );
    await _service.scheduleReminder(settings);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(I18n.translate("reminderSaved"))),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      SettingsGroup(children: [
        SettingsSwitch(title: I18n.translate("activateReminder"), value: _enabled, onChanged: (value) => setState(() => _enabled = value)),
        SettingsRow(
          icon: Icons.schedule_rounded,
          title: I18n.translate("time", placeholders: {"time": _time.format(context)}),
          onTap: _enabled ? _pickTime : null,
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final day in WeekDay.values)
                  PBChip(
                    label: _dayToText(day),
                    selected: _days.contains(day),
                    onTap: _enabled ? () => setState(() => _days.contains(day) ? _days.remove(day) : _days.add(day)) : null,
                  ),
              ],
            ),
          ),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: FilledButton(onPressed: _saveSettings, child: Text(I18n.translate("save"))),
      ),
    ],
  );

  String _dayToText(WeekDay d) {
    switch (d) {
      case WeekDay.monday:
        return I18n.translate("mon");
      case WeekDay.tuesday:
        return I18n.translate("tue");
      case WeekDay.wednesday:
        return I18n.translate("wed");
      case WeekDay.thursday:
        return I18n.translate("thu");
      case WeekDay.friday:
        return I18n.translate("fri");
      case WeekDay.saturday:
        return I18n.translate("sat");
      case WeekDay.sunday:
        return I18n.translate("sun");
    }
  }
}
