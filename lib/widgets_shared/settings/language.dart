import 'package:flutter/material.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';

class Language extends StatelessWidget {
  final BudgetState budgetState;
  Language({super.key, required this.budgetState});

  final Map<String, String> availableLanguages = {
    "auto": I18n.translate("automaticBlank"),
    "de": "Deutsch",
    "en": "English",
    "es": "Español",
    "fr": "Français",
    "it": "Italiano",
    "pl": "Polski",
    "pt_br": "Português (Brasil)",
    "pt": "Português (Portugal)",
    "ru": "Русский",
    "tr": "Türkçe",
    "hi": "हिन्दी",
    "ja": "日本語",
    "ko": "한국어",
    "zh": "中文",
    "klingon": "tlhIngan Hol",
    "elbian": "Edhellen (Sindarin)"
  };

  Future<void> _pick(BuildContext context) async {
    final code = await showChoice(context, title: I18n.translate("language"), items: availableLanguages, value: budgetState.settings.language);
    if (code != null) await budgetState.updateLanguage(code);
  }

  @override
  Widget build(BuildContext context) => SettingsRow(
    icon: Icons.language_rounded,
    title: I18n.translate("language"),
    subtitle: availableLanguages[budgetState.settings.language],
    onTap: () => _pick(context),
  );
}
