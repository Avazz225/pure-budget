import 'package:flutter/material.dart';
import 'package:jne_household_app/helper/free_restrictions.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/pages/category_editor.dart';
import 'package:jne_household_app/widgets_shared/main/plan_widgets.dart';

class AddCategory extends StatelessWidget {
  final BudgetState budgetState;
  final bool pro;
  const AddCategory({super.key, required this.budgetState, required this.pro});

  @override
  Widget build(BuildContext context) => PlanAddButton(
    label: I18n.translate("newCategory"),
    allowed: budgetState.rawCategories.length <= maxCategories || pro,
    limitText: I18n.translate("moreCat", placeholders: {"count": maxCategories.toString()}),
    onPressed: () => showCategoryEditor(context),
  );
}
