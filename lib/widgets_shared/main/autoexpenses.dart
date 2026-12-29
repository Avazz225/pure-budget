import 'package:flutter/material.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/helper/free_restrictions.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_budget.dart';
import 'package:jne_household_app/services/forecast.dart';
import 'package:jne_household_app/widgets_shared/dialogs/auto_expense_dialog.dart';
import 'package:jne_household_app/widgets_shared/main/plan_widgets.dart';
import 'package:provider/provider.dart';

/// When a rule books, in words.
String ruleText(AutoExpense rule) {
  switch (rule.principleMode) {
    case "daily":
      return I18n.translate("daily");
    case "weekly":
      return "${I18n.translate("weekly")}, ${I18n.translate(rule.bookingPrinciple)}";
    case "yearly":
      final date = DateTime.tryParse(rule.bookingPrinciple);
      return "${I18n.translate("yearly")}, ${date == null ? I18n.translate("invalidDate") : planDate(date)}";
    default:
      final day = {"day": "${rule.bookingPrinciple == "monthStart" ? 1 : rule.bookingDay}"};
      final fixedDay = const ["monthStart", "nthDayOfMonth"].contains(rule.bookingPrinciple);
      return I18n.translate(fixedDay ? "planMonthlyOn" : rule.bookingPrinciple, placeholders: day);
  }
}

CategoryBudget? categoryOf(BudgetState state, int id) =>
  state.categories.where((c) => c.categoryId == id).firstOrNull ?? state.categories.where((c) => c.categoryId == -1).firstOrNull;

class AddFixedCost extends StatelessWidget {
  const AddFixedCost({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    return PlanAddButton(
      label: I18n.translate("planAddFixed"),
      allowed: state.autoExpenses.length < maxAutoExpenses || state.proStatusIsSet(simplePro: true),
      limitText: I18n.translate("planMoreFixed", placeholders: {"count": "$maxAutoExpenses"}),
      onPressed: () => addOrEditAutoExpenseDialog(context, -1),
    );
  }
}

/// All fixed costs of the shown accounts, the next one first.
class FixedCostList extends StatefulWidget {
  const FixedCostList({super.key});

  @override
  State<FixedCostList> createState() => _FixedCostListState();
}

class _FixedCostListState extends State<FixedCostList> {
  late BudgetState _state;
  Future<Map<int, int>>? _counts;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _state = context.watch<BudgetState>();
    _counts = bookedBefore(DateTime.now());
  }

  Widget _rates(AutoExpense rule, int booked, Color color) {
    final total = rule.rateCount ?? 0;
    if (total < 1) return PlanDetail(I18n.translate("ratePayment"));
    if (booked >= total) return PlanDetail(I18n.translate("planRatesOver", placeholders: {"total": "$total"}), icon: Icons.info_outline_rounded);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        PlanDetail(I18n.translate("planRates", placeholders: {"done": "$booked", "total": "$total"})),
        BudgetBar(value: booked / total, color: color),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final rules = fixedCostRules(_state);
    if (rules.isEmpty) return EmptyHint(icon: Icons.event_repeat_rounded, text: I18n.translate("planNoFixed"));

    final showAccount = _state.bankAccounts.length > 1 && rules.any((r) => "${r.accountId}" != _state.settings.filterBudget);
    return FutureBuilder(
      future: _counts,
      builder: (context, counts) {
        final booked = counts.data ?? const <int, int>{};
        final next = {for (final rule in rules) rule: nextBooking(rule, now, booked: booked[rule.id] ?? 0)};
        final last = DateTime(9999);
        rules.sort((a, b) => (next[a] ?? last).compareTo(next[b] ?? last));
        return PBCard(child: Column(
          children: [
            for (final rule in rules)
              Builder(builder: (context) {
                final category = categoryOf(_state, rule.categoryId);
                final date = next[rule];
                final account = _state.bankAccounts.where((a) => a.id == rule.accountId).firstOrNull;
                return PlanRow(
                  key: ValueKey(rule.id),
                  leading: category == null ? const SizedBox(width: 40) : CategoryTile.of(category),
                  title: rule.description,
                  amount: formatMoney(rule.amountAfter(booked[rule.id] ?? 0) ?? rule.amount, _state.settings.currency),
                  onTap: () => addOrEditAutoExpenseDialog(context, rule.categoryId, expenseId: rule.id),
                  details: [
                    PlanDetail([
                      ruleText(rule),
                      // a rule by day of the month says its date already
                      if (date != null && rule.principleMode == "monthly" && !const ["monthStart", "nthDayOfMonth"].contains(rule.bookingPrinciple)) planDate(date, short: true),
                      if (showAccount && account != null) account.name,
                    ].join(" · ")),
                    if (rule.ratePayment) _rates(rule, booked[rule.id] ?? 0, category?.color ?? context.pb.accent),
                  ],
                );
              }),
          ],
        ));
      },
    );
  }
}

Widget autoExpenseList(dynamic budgetState) => Expanded(
  child: ListView(
    padding: const EdgeInsets.only(bottom: 24),
    children: const [Padding(padding: EdgeInsets.all(12), child: AddFixedCost()), FixedCostList()],
  ),
);
