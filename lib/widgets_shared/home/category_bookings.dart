import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_budget.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/pages/quick_add.dart';
import 'package:jne_household_app/widgets_shared/dialogs/expense_dialog.dart';
import 'package:provider/provider.dart';

/// The categories with the budget they show: the unassigned one has the money
/// that no other category plans.
List<CategoryBudget> overviewCategories(BudgetState state) => [
  for (final c in state.categories)
    c.categoryId != -1 ? c : CategoryBudget(
      category: c.category, categoryId: -1, budget: state.notAssignedBudget, spent: c.spent, position: c.position, color: c.color, overrideBankAccount: c.overrideBankAccount,
    ),
];

/// What was booked into a category in the selected period: the detail pane of
/// the overview, or a sheet where there is no room for one.
class CategoryBookings extends StatefulWidget {
  final int categoryId;
  final bool inSheet;

  const CategoryBookings({super.key, required this.categoryId, this.inSheet = false});

  @override
  State<CategoryBookings> createState() => _CategoryBookingsState();
}

class _CategoryBookingsState extends State<CategoryBookings> {
  List<Expense>? _expenses;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.watch<BudgetState>();
    _load();
  }

  @override
  void didUpdateWidget(CategoryBookings old) {
    super.didUpdateWidget(old);
    if (old.categoryId != widget.categoryId) {
      _expenses = null;
      _load();
    }
  }

  Future<void> _load() async {
    final state = context.read<BudgetState>();
    final request = ++_request;
    final expenses = state.budgetRanges.isEmpty ? <Expense>[] :
      await DatabaseHelper().getExpenses(widget.categoryId, state.settings.filterBudget, state.budgetRanges[state.range], state.bankAccounts);
    if (mounted && request == _request) setState(() => _expenses = expenses.reversed.toList());
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final c = context.pb;
    final category = overviewCategories(state).where((c) => c.categoryId == widget.categoryId).firstOrNull;
    if (category == null) return const SizedBox.shrink();
    final currency = state.settings.currency;
    final now = DateTime.now();
    final expenses = _expenses;
    final planned = expenses?.where((e) => e.date.isAfter(now)).toList() ?? [];
    final booked = expenses?.where((e) => !e.date.isAfter(now)).toList() ?? [];
    final left = category.left;

    Widget row(Expense e) => InkWell(
      onTap: () => showExpenseDialog(context: context, expense: e, accountId: "${e.accountId}", bankAccounts: state.bankAccounts, bankAccoutCount: state.bankAccounts.length),
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
        child: Row(spacing: 8, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 1, children: [
            Text(e.description.isEmpty ? I18n.translate("expense") : e.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
            Text(
              [
                DateFormat.MMMd(I18n.getLocaleString()).format(e.date),
                if (state.bankAccounts.length > 1) ?state.bankAccounts.where((a) => a.id == e.accountId).firstOrNull?.name,
                if (e.auto) I18n.translate("automaticBlank"),
              ].join(" · "),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.mute),
            ),
          ])),
          Text(formatMoney(e.amount, currency), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, fontFeatures: tabular)),
        ]),
      ),
    );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
        child: Row(spacing: 12, children: [
          CategoryTile.of(category),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(category.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            Text(
              I18n.translate(left < -0.004 ? "amountOver" : "amountLeft", placeholders: {"value": formatMoney(left.abs(), currency)}),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: left < -0.004 ? c.danger : c.mute, fontFeatures: tabular),
            ),
          ])),
          if (widget.inSheet) IconButton(icon: const Icon(Icons.close_rounded), tooltip: I18n.translate("close"), onPressed: () => Navigator.of(context).pop()),
        ]),
      ),
      Expanded(
        child: expenses == null ? const SizedBox.shrink() : expenses.isEmpty
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(I18n.translate("noExpenses"), textAlign: TextAlign.center, style: TextStyle(color: c.mute))))
          : CustomScrollView(slivers: [
              if (planned.isNotEmpty) ...[
                SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(18, 4, 18, 6), child: Text(I18n.translate("planned"), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.mute)))),
                SliverList.builder(itemCount: planned.length, itemBuilder: (_, i) => row(planned[i])),
                const SliverToBoxAdapter(child: SizedBox(height: 14)),
              ],
              SliverList.builder(itemCount: booked.length, itemBuilder: (_, i) => row(booked[i])),
            ]),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(18, 12, 18, 6 + MediaQuery.paddingOf(context).bottom),
        child: category.fixedOnly
          ? Text(I18n.translate("dynamicPotNoManual"), style: TextStyle(fontSize: 13, color: c.mute))
          : FilledButton.tonalIcon(
              onPressed: () {
                final navigator = Navigator.of(context);
                // the undo hint would be hidden behind the sheet
                if (widget.inSheet) navigator.pop();
                showQuickAdd(widget.inSheet ? navigator.context : context, categoryId: category.categoryId);
              },
              icon: const Icon(Icons.add_rounded, size: 20),
              label: Text(I18n.translate("bookInto", placeholders: {"category": category.displayName}), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
      ),
    ]);
  }
}
