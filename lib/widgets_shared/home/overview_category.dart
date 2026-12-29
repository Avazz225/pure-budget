import 'package:flutter/material.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/category_budget.dart';

/// A category on the overview in the tile style of the user: 0 is the design of
/// the app, 1 a line at the bottom, 2 a line at the top, 3 without one and 4 a
/// tile that fills up.
class OverviewCategory extends StatelessWidget {
  final CategoryBudget category;
  final String currency;
  final int style;
  final bool showSpent;
  final bool selected;
  final Widget? trailing;
  final VoidCallback? onTap;

  const OverviewCategory({super.key, required this.category, required this.currency, required this.style, this.showSpent = false, this.selected = false, this.trailing, this.onTap});

  @override
  Widget build(BuildContext context) {
    if (style == 0) {
      return CategoryRow(category: category, currency: currency, showSpent: showSpent, selected: selected, trailing: trailing, onTap: onTap);
    }
    final c = context.pb;
    final over = category.left < -0.004;
    final color = over ? c.danger : category.color;
    final share = category.available > 0 ? (category.spent / category.available).clamp(0.0, 1.0) : category.spent > 0 ? 1.0 : 0.0;
    final row = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(14, 12, trailing == null ? 14 : 4, 12),
      child: Row(children: [
        CategoryTile.of(category),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
            Row(children: [
              Expanded(child: Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Text(category.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)))),
              if (category.fixedOnly) Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Tooltip(message: I18n.translate("dynamicPot"), child: Icon(Icons.autorenew_rounded, size: 16, color: c.mute)),
              ),
              if (over) ...[Icon(Icons.error_rounded, size: 16, color: c.danger), const SizedBox(width: 4)],
              Text(
                over ? I18n.translate("amountOver", placeholders: {"value": formatMoney(-category.left, currency)}) : formatMoney(showSpent ? category.spent : category.left, currency),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: tabular, color: over ? c.danger : c.ink),
              ),
            ]),
            Text(
              I18n.translate("spentOf", placeholders: {"spent": formatMoney(category.spent, currency), "total": formatMoney(category.available, currency)}),
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: style == 4 ? c.ink : c.mute, fontFeatures: tabular),
            ),
          ]),
        ),
        ?trailing,
      ]),
    );
    final bar = BudgetBar(value: share, color: color, height: 5);
    return Material(
      color: selected ? c.soft : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: style != 4
          ? Column(mainAxisSize: MainAxisSize.min, children: [if (style == 2) bar, row, if (style == 1) bar])
          : Stack(children: [
              Positioned.fill(child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FractionallySizedBox(widthFactor: share, heightFactor: 1, child: ColoredBox(color: color.withValues(alpha: .24))),
              )),
              row,
            ]),
      ),
    );
  }
}

/// The + of a category: 0 a plain icon, 2 with a label.
class CategoryAddButton extends StatelessWidget {
  final String name;
  final bool labeled;
  final VoidCallback onPressed;

  const CategoryAddButton({super.key, required this.name, required this.labeled, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final tooltip = I18n.translate("bookInto", placeholders: {"category": name});
    if (labeled) {
      return Padding(
        padding: const EdgeInsetsDirectional.only(start: 8, end: 6),
        child: Tooltip(message: tooltip, child: FilledButton.tonal(onPressed: onPressed, style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14)), child: Text(I18n.translate("new")))),
      );
    }
    return IconButton(icon: Icon(Icons.add_rounded, size: 24, color: context.pb.accent), tooltip: tooltip, constraints: const BoxConstraints(minWidth: 44, minHeight: 44), onPressed: onPressed);
  }
}
