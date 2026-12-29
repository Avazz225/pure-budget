import 'package:flutter/material.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_budget.dart';
import 'package:jne_household_app/pages/category_editor.dart';
import 'package:jne_household_app/widgets_shared/main/plan_widgets.dart';
import 'package:provider/provider.dart';

/// All categories with their budget, in the order of the overview.
class PlannedCategories extends StatelessWidget {
  const PlannedCategories({super.key});

  void _move(BudgetState state, int from, int to) {
    final order = state.categories.map((c) => c.categoryId).toList();
    order.insert(to, order.removeAt(from));
    int position(int id) => order.length - 1 - order.indexOf(id);
    for (final category in state.categories) {
      category.position = position(category.categoryId);
    }
    for (final raw in state.rawCategories) {
      raw.category.position = position(raw.category.id!);
    }
    state.sortCategories();
    state.sortRawCategories();
    state.saveCategoryOrder();
  }

  List<Widget> _details(BudgetState state, CategoryBudget category) {
    String money(double value) => formatMoney(value, state.settings.currency);
    final all = state.settings.filterBudget == "*" && !category.fixedOnly
      ? state.rawCategories.where((c) => c.category.id == category.categoryId).firstOrNull
      : null;
    final elsewhere = all == null ? 0.0 : all.budget - (all.budgetFor("*")?.budget ?? 0.0);
    return [
      if (category.fixedOnly) PlanDetail(I18n.translate("dynamicPot"), icon: Icons.autorenew_rounded),
      if (state.categoryOptions[category.categoryId]?.rolloverSince != null)
        PlanDetail(
          category.carriedOver > 0 ? I18n.translate("planCarried", placeholders: {"value": money(category.carriedOver)}) : I18n.translate("planRollover"),
          icon: Icons.redo_rounded,
        ),
      if (elsewhere > 0) PlanDetail(I18n.translate("planElsewhere", placeholders: {"value": money(elsewhere)})),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final c = context.pb;
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(20)),
        sliver: SliverReorderableList(
          itemCount: state.categories.length,
          onReorderItem: (from, to) => _move(state, from, to),
          proxyDecorator: (child, _, _) => Material(color: c.surface, elevation: 6, borderRadius: BorderRadius.circular(14), child: child),
          itemBuilder: (context, index) {
            final category = state.categories[index];
            return Material(
              key: ValueKey(category.categoryId),
              type: MaterialType.transparency,
              child: PlanRow(
                leading: CategoryTile.of(category),
                title: category.displayName,
                details: _details(state, category),
                amount: formatMoney(category.categoryId == -1 ? state.notAssignedBudget : category.budget, state.settings.currency),
                danger: category.categoryId == -1 && state.notAssignedBudget < -0.004,
                onTap: () => showCategoryEditor(context, categoryId: category.categoryId),
                handle: ReorderableDragStartListener(
                  index: index,
                  child: Tooltip(
                    message: I18n.translate("planReorder"),
                    child: SizedBox.square(dimension: 44, child: Icon(Icons.drag_handle_rounded, color: c.mute)),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

Widget categoryList(BudgetState budgetState, Function setState) => const Expanded(
  child: CustomScrollView(slivers: [PlannedCategories(), SliverPadding(padding: EdgeInsets.only(bottom: 24))]),
);
