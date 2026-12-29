import 'dart:math';

import 'package:flutter/material.dart';
import 'package:jne_household_app/design/category_icons.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/category_budget.dart';

/// Digits of equal width, so amounts do not jump while they change.
const tabular = [FontFeature.tabularFigures()];

/// Icon of a category on a light tint of its color.
class CategoryTile extends StatelessWidget {
  final Color color;
  final IconData icon;
  final double size;

  const CategoryTile({super.key, required this.color, required this.icon, this.size = 40});

  CategoryTile.of(CategoryBudget category, {super.key, this.size = 40})
    : color = category.color,
      icon = categoryIcon(category.icon, name: category.category, unassigned: category.categoryId == -1);

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final dark = Theme.brightnessOf(context) == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Color.lerp(c.surface, color, dark ? .3 : .15),
        borderRadius: BorderRadius.circular(size * .3),
      ),
      child: Icon(icon, size: size * .56, color: dark ? Color.lerp(Colors.white, color, .45) : Color.lerp(c.ink, color, .88)),
    );
  }
}

/// Thin rounded progress bar. [value] may exceed 1.
class BudgetBar extends StatelessWidget {
  final double value;
  final Color color;
  final double height;

  const BudgetBar({super.key, required this.value, required this.color, this.height = 6});

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height / 2),
    child: SizedBox(
      height: height,
      child: ColoredBox(
        color: context.pb.track,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value.isNaN ? 0 : value.clamp(0.0, 1.0)),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 600),
          curve: Curves.easeOutCubic,
          builder: (context, v, _) => Align(
            alignment: AlignmentDirectional.centerStart,
            child: FractionallySizedBox(widthFactor: v, heightFactor: 1, child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(height / 2)))),
          ),
        ),
      ),
    ),
  );
}

/// One category with what is left of it. Overspending is said with an icon and
/// words, never by color alone.
class CategoryRow extends StatelessWidget {
  final CategoryBudget category;
  final String currency;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool selected;

  /// Shows what was spent instead of what is left.
  final bool showSpent;

  const CategoryRow({super.key, required this.category, required this.currency, this.onTap, this.trailing, this.selected = false, this.showSpent = false});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final over = category.left < -0.004;
    final available = category.available;
    return Material(
      color: selected ? c.soft : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(14, 10, trailing == null ? 14 : 4, 10),
          child: Row(
            children: [
              CategoryTile.of(category),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Text(category.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)))),
                        if (category.fixedOnly) ...[
                          Tooltip(message: I18n.translate("dynamicPot"), child: Icon(Icons.autorenew_rounded, size: 16, color: c.mute)),
                          const SizedBox(width: 6),
                        ],
                        if (over) ...[Icon(Icons.error_rounded, size: 16, color: c.danger), const SizedBox(width: 4)],
                        Text(
                          over
                            ? I18n.translate("amountOver", placeholders: {"value": formatMoney(-category.left, currency)})
                            : formatMoney(showSpent ? category.spent : category.left, currency),
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: tabular, color: over ? c.danger : c.ink),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    BudgetBar(value: available <= 0 ? (category.spent > 0 ? 1 : 0) : category.spent / available, color: over ? c.danger : category.color),
                    const SizedBox(height: 4),
                    Text(
                      I18n.translate("spentOf", placeholders: {"spent": formatMoney(category.spent, currency), "total": formatMoney(available, currency)}),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: c.mute, fontFeatures: tabular),
                    ),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// White rounded group on the page background.
class PBCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;

  const PBCard({super.key, required this.child, this.padding = const EdgeInsets.symmetric(vertical: 4), this.margin = const EdgeInsets.symmetric(horizontal: 12)});

  @override
  Widget build(BuildContext context) => Padding(
    padding: margin,
    child: Material(color: context.pb.surface, borderRadius: BorderRadius.circular(20), clipBehavior: Clip.antiAlias, child: Padding(padding: padding, child: child)),
  );
}

class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;

  const SectionTitle(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(20, 24, 12, 8),
    child: Row(children: [Expanded(child: Semantics(header: true, child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)))), ?trailing]),
  );
}

/// A label, a large amount and a line below it.
class BigAmount extends StatelessWidget {
  final String label;
  final String amount;
  final String? hint;
  final bool center;

  const BigAmount({super.key, required this.label, required this.amount, this.hint, this.center = false});

  @override
  Widget build(BuildContext context) {
    final mute = TextStyle(fontSize: 14, color: context.pb.mute);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(label, style: mute),
        FittedBox(fit: BoxFit.scaleDown, child: Text(amount, style: const TextStyle(fontSize: 40, height: 1.15, fontWeight: FontWeight.w700, letterSpacing: -1, fontFeatures: tabular))),
        if (hint != null) Text(hint!, style: mute),
      ],
    );
  }
}

/// Two or three views of one page.
class PBSegments<T> extends StatelessWidget {
  final Map<T, String> items;
  final T value;
  final ValueChanged<T> onChanged;

  const PBSegments({super.key, required this.items, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.track, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          for (final item in items.entries)
            Expanded(
              child: Semantics(
                selected: item.key == value,
                button: true,
                child: Material(
                  color: item.key == value ? c.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(9),
                    onTap: () => onChanged(item.key),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 38),
                      child: Center(child: Text(item.value, textAlign: TextAlign.center, style: TextStyle(fontSize: 15, fontWeight: item.key == value ? FontWeight.w600 : FontWeight.w500, color: item.key == value ? c.ink : c.mute))),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Friendly note for a page without content, with the one action that helps.
class EmptyHint extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;

  const EmptyHint({super.key, required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            Icon(icon, size: 48, color: context.pb.mute),
            Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: context.pb.mute)),
            ?action,
          ],
        ),
      ),
    ),
  );
}

/// Shows [builder] as a sheet on phones and as a dialog on wide windows.
Future<T?> showPBSheet<T>(BuildContext context, WidgetBuilder builder, {double maxWidth = 460}) {
  if (context.isWide) {
    return showDialog<T>(
      context: context,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: min(760, MediaQuery.sizeOf(context).height - 48)), child: builder(context)),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    clipBehavior: Clip.antiAlias,
    builder: (context) => Padding(padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom), child: builder(context)),
  );
}
