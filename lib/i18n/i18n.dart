import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

class I18n {
  static Locale defaultLocale = const Locale("en");
  static String language = "";
  static bool commaAsSeparator = false;
  static Map<String, String> _localizedStrings = {};
  static List<String> moneyVars = ["amount", "planned", "actual"];
  // variants have to be listed before the base language is
  static List<String> providedLanguages = [
    "de",
    "en",
    "es",
    "fr",
    "hi",
    "it",
    "ja",
    "ko",
    "pl",
    "pt_br",
    "pt",
    "ru",
    "tr",
    "zh",
    "klingon",
    "elbian"
  ];
  
  static List<String> commaLang = [
    "de",
    "es",
    "fr",
    "hi",
    "it",
    "pl",
    "pt",
    "ru",
    "tr"
  ];

  static Future<void> load(String languageCode, {Locale ?locale, Function? saveWidgetData}) async {
    if (locale != null) {
      defaultLocale = locale;
    }

    // systems say "pt_BR"; the longest match wins, so that is not taken for "pt"
    final code = languageCode.toLowerCase();
    language = providedLanguages.where(code.startsWith).fold("", (best, lang) => lang.length > best.length ? lang : best);
    if (language.isEmpty) language = "en";
    
    commaAsSeparator = commaLang.contains(language);
    String jsonString = await rootBundle.loadString('lib/i18n/$language.json');
    Map<String, dynamic> jsonMap = json.decode(jsonString);
    _localizedStrings = jsonMap.map((key, value) => MapEntry(key, value.toString()));
    if ((Platform.isIOS || Platform.isAndroid) && saveWidgetData != null) {
      saveWidgetData("language", language);
    }
  }

  static bool comma() {
    return commaAsSeparator;
  }

  static List<String> getProvidedLangs() {
    providedLanguages.sort();
    return providedLanguages;
  }

  static List<String> getProvidedRealLangs() {
    providedLanguages.sort();
    return providedLanguages
      .where((lang) => lang != 'elbian' && lang != 'klingon')
      .toList();
  }

  static String translate(String key, {Map<String, String>? placeholders}) {
    String translation = _localizedStrings[key] ?? key;

    if (placeholders != null) {
      placeholders.forEach((placeholder, value) {
        if (commaAsSeparator && moneyVars.contains(placeholder)){
          value = value.replaceAll(".", ",");
        }
        translation = translation.replaceAll('{$placeholder}', value);
      });
    }
    return translation;
  }

  static String getLocaleString() {
    if (language == "klingon" || language == "elbian") return "en";
    return language.substring(0, 2);
  }

  /// Locale of the app language, for dates and the texts of Flutter itself. The
  /// region of the system is kept when it belongs to the same language.
  static Locale get locale {
    final wanted = switch (language) {
      "" || "klingon" || "elbian" => const Locale("en"),
      "pt" => const Locale("pt", "PT"),
      "pt_br" => const Locale("pt", "BR"),
      _ => Locale(language),
    };
    final sameLanguage = wanted.countryCode == null && defaultLocale.languageCode == wanted.languageCode;
    return sameLanguage ? defaultLocale : wanted;
  }

  static List<Locale> getLocales() {
    List<Locale> localeList = [];

    for (String lang in providedLanguages) {
      if (lang != "klingon" && lang != "elbian" && !lang.contains("_")) localeList.add(Locale(lang));
    }

    return localeList;
  }

  static String normalizeValueString(double data) {
    String value = data.toStringAsFixed(2);
    if (commaAsSeparator) {
      return value.replaceAll(".", ",");
    } else {
      return value;
    }
  }
}