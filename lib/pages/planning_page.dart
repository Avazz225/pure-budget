import 'package:flutter/material.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/pages/shell.dart';
import 'package:jne_household_app/services/forecast.dart';
import 'package:jne_household_app/widgets_shared/main/add_category.dart';
import 'package:jne_household_app/widgets_shared/main/autoexpenses.dart';
import 'package:jne_household_app/widgets_shared/main/category_list.dart';
import 'package:jne_household_app/widgets_shared/main/plan_widgets.dart';
import 'package:provider/provider.dart';

class PlanningPage extends StatefulWidget {
  const PlanningPage({super.key});

  @override
  State<PlanningPage> createState() => _PlanningPageState();
}

class _PlanningPageState extends State<PlanningPage> {
  bool _fixedCosts = false;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final pro = state.proStatusIsSet(simplePro: true);
    final past = state.range != 0 && state.budgetRanges.length > state.range;
    final pane = context.hasDetailPane && !past;
    final bottom = MediaQuery.paddingOf(context).bottom;

    final header = PageHeader(title: I18n.translate("planTitle"));
    final list = CustomScrollView(
      slivers: [
        if (!context.isWide) SliverToBoxAdapter(child: header),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: PBSegments(
              items: {false: I18n.translate("categories"), true: I18n.translate("fixedCost")},
              value: _fixedCosts,
              onChanged: (value) => setState(() => _fixedCosts = value),
            ),
          ),
        ),
        SliverToBoxAdapter(child: past ? const _PastPeriod() : _fixedCosts ? const _FixedCostsHeader() : const _CategoriesHeader()),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: _fixedCosts ? const AddFixedCost() : AddCategory(budgetState: state, pro: pro),
          ),
        ),
        if (_fixedCosts) ...[
          const SliverToBoxAdapter(child: FixedCostList()),
          if (!pane && !past) SliverToBoxAdapter(child: ForecastView(pro: pro)),
        ] else
          const PlannedCategories(),
        SliverPadding(padding: EdgeInsets.only(bottom: 12 + bottom)),
      ],
    );
    if (!context.isWide) return list;
    return Column(
      children: [
        header,
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Align(alignment: AlignmentDirectional.topStart, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: list))),
              if (pane) SizedBox(width: 360, child: SingleChildScrollView(padding: EdgeInsets.only(bottom: 24 + bottom), child: ForecastView(pro: pro))),
            ],
          ),
        ),
      ],
    );
  }
}

const _headerPadding = EdgeInsets.fromLTRB(20, 22, 20, 18);

/// Budgets are planned in the running period, an earlier one is only shown.
class _PastPeriod extends StatelessWidget {
  const _PastPeriod();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    return Padding(
      padding: _headerPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(I18n.translate("planPast", placeholders: {"name": createLabel(state.budgetRanges[state.range])}), style: TextStyle(color: context.pb.mute)),
          OutlinedButton.icon(onPressed: () => state.updateRangeSelection(0), icon: const Icon(Icons.today_rounded, size: 20), label: Text(I18n.translate("currentRange"))),
        ],
      ),
    );
  }
}

/// How much of the income is planned.
class _CategoriesHeader extends StatelessWidget {
  const _CategoriesHeader();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final c = context.pb;
    final currency = state.settings.currency;
    final total = state.totalBudget;
    final open = state.notAssignedBudget;
    final tooMuch = open < -0.004;
    return Padding(
      padding: _headerPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 8,
            children: [
              if (tooMuch) Padding(padding: const EdgeInsets.only(bottom: 10), child: Icon(Icons.error_rounded, color: c.danger, size: 28)),
              Flexible(child: BigAmount(label: I18n.translate(tooMuch ? "planTooMuch" : "planUnplanned"), amount: formatMoney(open.abs(), currency))),
            ],
          ),
          const SizedBox(height: 10),
          BudgetBar(value: total <= 0 ? (tooMuch ? 1 : 0) : (total - open) / total, color: tooMuch ? c.danger : c.accent, height: 8),
          const SizedBox(height: 8),
          Text(
            I18n.translate("planPlannedOf", placeholders: {"part": formatMoney(total - open, currency), "total": formatMoney(total, currency)}),
            style: TextStyle(fontSize: 14, color: c.mute, fontFeatures: tabular),
          ),
        ],
      ),
    );
  }
}

/// The next debit and the share of the budget that is fixed.
class _FixedCostsHeader extends StatefulWidget {
  const _FixedCostsHeader();

  @override
  State<_FixedCostsHeader> createState() => _FixedCostsHeaderState();
}

class _FixedCostsHeaderState extends State<_FixedCostsHeader> {
  /// Bookings per rule until now and until the start of the running period.
  Future<(Map<int, int>, Map<int, int>)>? _counts;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final range = context.watch<BudgetState>().budgetRanges.firstOrNull;
    _counts = (bookedBefore(DateTime.now()), range == null ? Future.value(const <int, int>{}) : bookedBefore(range.start)).wait;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _counts,
    builder: (context, counts) => _header(context, counts.data ?? const ({}, {})),
  );

  Widget _header(BuildContext context, (Map<int, int>, Map<int, int>) counts) {
    final state = context.watch<BudgetState>();
    final now = DateTime.now();
    final (booked, bookedAtStart) = counts;
    final rules = fixedCostRules(state);
    final dates = {for (final rule in rules) rule: nextBooking(rule, now, booked: booked[rule.id] ?? 0)};
    final next = dates.values.nonNulls.fold<DateTime?>(null, (first, date) => first == null || date.isBefore(first) ? date : first);
    if (next == null) return const SizedBox(height: 16);

    final amount = rules.where((rule) => dates[rule] == next).fold(0.0, (sum, rule) => sum + (rule.amountAfter(booked[rule.id] ?? 0) ?? 0));
    final fixed = state.budgetRanges.isEmpty ? 0.0 : fixedCostsIn(state.budgetRanges.first, rules, booked: bookedAtStart);
    return Padding(
      padding: _headerPadding,
      child: BigAmount(
        label: I18n.translate("planNextDebit", placeholders: {"date": planDate(next)}),
        amount: formatMoney(amount, state.settings.currency),
        hint: state.totalBudget <= 0 ? null : I18n.translate("planFixedShare", placeholders: {"percent": "${(fixed / state.totalBudget * 100).round()}"}),
      ),
    );
  }
}

/// What will be debited, and what is left at the end of the period. Pro only,
/// others see what it is about.
class ForecastView extends StatefulWidget {
  final bool pro;

  const ForecastView({super.key, required this.pro});

  @override
  State<ForecastView> createState() => _ForecastViewState();
}

class _ForecastViewState extends State<ForecastView> {
  static const _short = 6;

  late BudgetState _state;
  Future<Forecast?>? _forecast;

  /// Days to look ahead, 0 for the running period.
  int _days = 0;
  bool _all = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _state = context.watch<BudgetState>();
    if (widget.pro) _forecast = Forecast.load(_state);
  }

  String _money(double value) => formatMoney(value, _state.settings.currency);

  Widget _line(String key, double value, {bool strong = false}) {
    final over = strong && value < -0.004;
    final style = TextStyle(fontSize: strong ? 16 : 14, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, fontFeatures: tabular, color: over ? context.pb.danger : null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(spacing: 8, children: [
        Expanded(child: Text(I18n.translate(key), style: style)),
        if (over) Icon(Icons.error_rounded, size: 16, color: context.pb.danger),
        Text(_money(value), style: style),
      ]),
    );
  }

  Widget _content(Forecast forecast) {
    final c = context.pb;
    final bookings = _days == 0 ? forecast.period : forecast.within(_days);
    final shown = _all ? bookings : bookings.take(_short).toList();
    final lastDay = DateTime(forecast.end.year, forecast.end.month, forecast.end.day - 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
          child: PBSegments(
            items: {
              0: I18n.translate("planPeriod"),
              for (final days in const [30, Forecast.maxDays]) days: I18n.translate("planDays", placeholders: {"count": "$days"}),
            },
            value: _days,
            onChanged: (value) => setState(() {
              _days = value;
              _all = false;
            }),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _days == 0
                  ? I18n.translate("planUntil", placeholders: {"date": planDate(lastDay)})
                  : I18n.translate("planInDays", placeholders: {"days": "$_days"}),
                style: TextStyle(fontSize: 14, color: c.mute),
              ),
              Text(_money(Forecast.sum(bookings)), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, fontFeatures: tabular)),
              if (_days == 0) ...[
                const SizedBox(height: 10),
                _line("planLeftToday", forecast.left),
                _line("fixedCost", -Forecast.sum(forecast.period)),
                if (forecast.other.abs() > 0.004) _line("planOther", -forecast.other),
                const Divider(height: 12),
                _line("planProjected", forecast.projected, strong: true),
              ],
            ],
          ),
        ),
        if (bookings.isEmpty)
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 14), child: Text(I18n.translate("planNothing"), style: TextStyle(color: c.mute))),
        for (final booking in shown)
          PlanRow(
            leading: switch (categoryOf(_state, booking.categoryId)) {
              final category? => CategoryTile.of(category),
              null => const SizedBox(width: 40),
            },
            title: booking.description,
            details: [PlanDetail(planDate(booking.date))],
            amount: _money(booking.amount),
          ),
        if (bookings.length > shown.length)
          Center(child: TextButton(onPressed: () => setState(() => _all = true), child: Text(I18n.translate("planShowAll", placeholders: {"count": "${bookings.length}"})))),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          I18n.translate("planForecast"),
          trailing: widget.pro
            ? Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: c.soft, borderRadius: BorderRadius.circular(10)),
                child: Text(I18n.translate("planEstimate"), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.onSoft)),
              )
            : null,
        ),
        if (!widget.pro)
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: ProHint(I18n.translate("planTeaser")))
        else
          FutureBuilder(
            future: _forecast,
            builder: (context, snapshot) => switch (snapshot.data) {
              final forecast? => PBCard(child: _content(forecast)),
              null => const SizedBox.shrink(),
            },
          ),
      ],
    );
  }
}
