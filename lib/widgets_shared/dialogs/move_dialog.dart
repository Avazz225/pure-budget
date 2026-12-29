import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:provider/provider.dart';

/// Moves a booking, or with [autoExpense] a rule, to another category. Dynamic
/// pots are offered for fixed costs only: set [fixedCost] for a booked one.
Future<void> showMoveDialog({
  required BuildContext context,
  required int categoryId,
  required int targetId,
  required bool autoExpense,
  required int accountId,
  bool fixedCost = false,
}) async {
  final state = context.read<BudgetState>();
  final target = await showCategoryPicker(context, title: I18n.translate("moveExpense"), without: categoryId, includePots: autoExpense || fixedCost);
  if (target != null) await state.moveItem(targetId, target, accountId, autoExpense);
}

/// Lets the user pick a category and returns its id. Dynamic pots are left out
/// unless [includePots] is set, as manual bookings cannot use them.
Future<int?> showCategoryPicker(BuildContext context, {required String title, int? selected, int? without, bool withUnassigned = true, bool includePots = false}) {
  final state = context.read<BudgetState>();
  final categories = (includePots ? state.categories : state.bookableCategories)
    .where((c) => c.categoryId != without && (withUnassigned || c.categoryId != -1)).toList();
  return showPBSheet<int>(context, (context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SheetTitle(title),
      Flexible(
        child: ListView.builder(
          shrinkWrap: true,
          padding: EdgeInsets.only(bottom: 12 + MediaQuery.paddingOf(context).bottom),
          itemCount: categories.length,
          itemBuilder: (context, index) {
            final category = categories[index];
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: CategoryTile.of(category),
              title: Text(category.displayName),
              selected: category.categoryId == selected,
              trailing: category.categoryId == selected ? const Icon(Icons.check_rounded)
                : category.fixedOnly ? Tooltip(message: I18n.translate("dynamicPot"), child: const Icon(Icons.autorenew_rounded, size: 18)) : null,
              onTap: () => Navigator.of(context).pop(category.categoryId),
            );
          },
        ),
      ),
    ],
  ));
}

/// First line of a sheet, with a close button.
class SheetTitle extends StatelessWidget {
  final String text;

  const SheetTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(20, 12, 8, 4),
    child: Row(
      children: [
        Expanded(child: Semantics(header: true, child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)))),
        IconButton(onPressed: () => Navigator.of(context).pop(), icon: Icon(Icons.close_rounded, color: context.pb.mute), tooltip: I18n.translate("close")),
      ],
    ),
  );
}
