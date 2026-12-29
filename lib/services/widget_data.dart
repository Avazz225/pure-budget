import 'dart:convert';

import 'package:jne_household_app/design/category_icons.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/category_budget.dart';

/// Texts and numbers for the home screen widgets. The widgets only draw them,
/// so formatting and language always match the app.
///
/// Widgets of an older version read the older keys, which stay as they are:
/// only add keys here, never rename one.
class WidgetData {
  static String categoryList(List<CategoryBudget> categories, {required double notAssigned, required String currency, required bool showLeft}) =>
    jsonEncode([for (final category in categories) _category(category, notAssigned, currency, showLeft)]);

  static Map<String, Object> _category(CategoryBudget category, double notAssigned, String currency, bool showLeft) {
    final available = category.categoryId == -1 ? notAssigned : category.available;
    final left = available - category.spent;
    final over = left < -0.004;
    return {
      ...category.toWidgetData(notAssigned),
      "icon": category.categoryId == -1 ? "unassigned" : category.icon ?? guessCategoryIcon(category.category) ?? "",
      "fixedOnly": category.fixedOnly,
      "left": I18n.normalizeValueString(left),
      "over": over,
      // whole percent, because old Android JSON turns 1.0 into an integer
      "percent": available <= 0 ? (category.spent > 0 ? 100 : 0) : (category.spent / available * 100).round().clamp(0, 100),
      "amountText": over
        ? I18n.translate("amountOver", placeholders: {"value": formatMoney(-left, currency)})
        : formatMoney(showLeft ? left : category.spent, currency),
      "detailText": _spentOf(category.spent, available, currency),
      "addText": I18n.translate("addExpense", placeholders: {"category": category.displayName}),
    };
  }

  /// The big number and what stands around it.
  static Map<String, String> total({required double budget, required double spent, required String currency, required bool showLeft}) {
    final left = budget - spent;
    return {
      "totalLabel": I18n.translate(showLeft ? "stillLeft" : "alreadySpent"),
      "totalAmount": formatMoney(showLeft ? left : spent, currency),
      "totalDetail": showLeft ? _spentOf(spent, budget, currency) : "${I18n.translate("stillLeft")}: ${formatMoney(left, currency)}",
      "totalPercent": "${budget <= 0 ? (spent > 0 ? 100 : 0) : (spent / budget * 100).round().clamp(0, 100)}",
      "totalOver": "${left < -0.004}",
    };
  }

  static String _spentOf(double spent, double total, String currency) =>
    I18n.translate("spentOf", placeholders: {"spent": formatMoney(spent, currency), "total": formatMoney(total, currency)});
}
