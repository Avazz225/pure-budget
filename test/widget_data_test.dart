import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/design/category_icons.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/category_budget.dart';
import 'package:jne_household_app/services/format_date.dart' as dates;
import 'package:jne_household_app/services/widget_data.dart';

CategoryBudget category({int id = 1, double budget = 100, double spent = 40, String? icon, bool fixedOnly = false, double carriedOver = 0}) => CategoryBudget(
  category: "Food", categoryId: id, budget: budget, spent: spent, position: 0, color: const Color(0xff2e8b57), overrideBankAccount: null,
  icon: icon, fixedOnly: fixedOnly, carriedOver: carriedOver,
);

Map<String, dynamic> widgetRow(CategoryBudget category, {double notAssigned = 0, bool showLeft = true}) =>
  (jsonDecode(WidgetData.categoryList([category], notAssigned: notAssigned, currency: "€", showLeft: showLeft)) as List).single as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => I18n.load("de"));

  test("a category keeps every key that widgets before 5.0 read", () {
    final row = widgetRow(category(icon: "basket"));
    for (final key in ["id", "colorR", "colorG", "colorB", "colorA", "textColorR", "textColorG", "textColorB", "textColorA"]) {
      expect(row[key], isA<int>(), reason: key);
    }
    expect([row["name"], row["total"], row["fraction"]], ["Food", "100,00", "40,00"]);
  });

  test("a category says what is left, leftovers included", () {
    final row = widgetRow(category(icon: "basket", carriedOver: 20));
    expect(row["left"], "80,00");
    expect(row["amountText"], "80,00\u00A0€");
    expect(row["percent"], 33);
    expect([row["icon"], row["fixedOnly"], row["over"]], ["basket", false, false]);
    expect(widgetRow(category(), showLeft: false)["amountText"], "40,00\u00A0€");
  });

  test("overspending is said in words and fills the bar", () {
    final row = widgetRow(category(spent: 107.98));
    expect(row["amountText"], "7,98\u00A0€ drüber");
    expect([row["over"], row["percent"]], [true, 100]);
    expect(widgetRow(category(budget: 0, spent: 0))["percent"], 0);
    expect(widgetRow(category(budget: 0, spent: 5))["percent"], 100);
  });

  test("the unassigned slot uses what is not assigned, dynamic pots are marked", () {
    final row = widgetRow(category(id: -1, budget: 0, spent: 10), notAssigned: 50);
    expect([row["left"], row["icon"]], ["40,00", "unassigned"]);
    expect(widgetRow(category(fixedOnly: true))["fixedOnly"], true);
  });

  test("the total follows the setting for the big number", () {
    final left = WidgetData.total(budget: 2400, spent: 1688.45, currency: "€", showLeft: true);
    expect([left["totalLabel"], left["totalAmount"], left["totalPercent"], left["totalOver"]], ["Noch übrig", "711,55\u00A0€", "70", "false"]);
    final spent = WidgetData.total(budget: 100, spent: 120, currency: "€", showLeft: false);
    expect([spent["totalLabel"], spent["totalAmount"], spent["totalPercent"], spent["totalOver"]], ["Ausgegeben", "120,00\u00A0€", "100", "true"]);
  });

  test("Android and iOS know every category icon", () {
    final kotlin = File("android/app/src/main/kotlin/com/jne_solutions/jne_household_app/glance/CategoryIcons.kt").readAsStringSync();
    final swift = File("ios/PureBudgetWidgets/CategoryListWidget.swift").readAsStringSync();
    for (final key in [...categoryIcons.keys, "unassigned"]) {
      expect(kotlin, contains('"$key" -> R.drawable.category_$key'));
      expect(File("android/app/src/main/res/drawable/category_$key.xml").existsSync(), isTrue, reason: key);
      expect(swift, contains('"$key": "'));
    }
    expect(File("android/app/src/main/res/drawable/category_default.xml").existsSync(), isTrue);
  });

  test("the locale follows the app language and keeps a matching region", () async {
    addTearDown(() => I18n.defaultLocale = const Locale("en"));
    I18n.defaultLocale = const Locale("en", "GB");
    await I18n.load("de");
    expect(dates.locale, "de");
    await I18n.load("en");
    expect(I18n.locale, const Locale("en", "GB"));
    await I18n.load("pt");
    expect(I18n.locale, const Locale("pt", "PT"));
    await I18n.load("klingon");
    expect(I18n.locale.languageCode, "en");
  });

  test("Brazilian systems get Brazilian texts, in any order of the list", () async {
    I18n.getProvidedLangs();
    await I18n.load("pt_BR");
    expect(I18n.language, "pt_br");
    expect(I18n.locale, const Locale("pt", "BR"));
    await I18n.load("pt_PT");
    expect(I18n.language, "pt");
    await I18n.load("xx");
    expect(I18n.language, "en");
  });
}
