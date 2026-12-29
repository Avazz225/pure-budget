import 'dart:math';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_budget.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/pages/quick_add.dart';
import 'package:jne_household_app/pages/shell.dart';
import 'package:jne_household_app/services/app_tour.dart';
import 'package:jne_household_app/widgets_shared/glass_surface.dart';
import 'package:jne_household_app/widgets_shared/home/category_bookings.dart';
import 'package:jne_household_app/widgets_shared/home/overview_category.dart';
import 'package:jne_household_app/widgets_shared/home/overview_chart.dart';
import 'package:jne_household_app/widgets_shared/home/period.dart';
import 'package:provider/provider.dart';

class OverviewPage extends StatefulWidget {
  const OverviewPage({super.key});

  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage> {
  /// Category in the detail pane.
  int? _selected;

  void _open(CategoryBudget category) {
    if (context.hasDetailPane) {
      setState(() => _selected = category.categoryId);
      return;
    }
    showPBSheet<void>(context, (context) => SizedBox(
      height: MediaQuery.sizeOf(context).height * .75,
      child: CategoryBookings(categoryId: category.categoryId, inSheet: true),
    ));
  }

  Future<void> _showMenu(CategoryBudget category, Offset at) async {
    if (category.fixedOnly) return;
    final add = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [PopupMenuItem(value: true, child: Text(I18n.translate("bookInto", placeholders: {"category": category.displayName})))],
    );
    if (add == true && mounted) showQuickAdd(context, categoryId: category.categoryId);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final design = context.watch<DesignState>();
    final wide = context.isWide;
    final categories = overviewCategories(state);
    final currency = state.settings.currency;
    final compactPeriod = design.intervalStyle == 1;
    final figures = _Figures.of(state);

    final list = _CategoryList(
      categories: categories, state: state, design: design,
      selected: context.hasDetailPane ? (_selected ?? categories.firstOrNull?.categoryId) : null,
      onOpen: _open, onMenu: _showMenu,
    );
    final bottom = SizedBox(height: MediaQuery.paddingOf(context).bottom);

    Widget tour(Widget child) => AppTour.step(stepKey: AppTour().keyBudgetSummary, titleKey: "tourBudgetTitle", descKey: "tourBudgetDesc", child: child);

    final Widget content;
    if (wide && !design.layoutMainVertical) {
      content = Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: 330, child: SingleChildScrollView(
          padding: const EdgeInsetsDirectional.only(start: 22, top: 8),
          child: tour(_Hero(figures: figures, categories: categories, currency: currency, design: design, layout: _HeroLayout.aside)),
        )),
        Expanded(child: ListView(padding: const EdgeInsets.only(top: 8), children: [list, bottom])),
      ]);
    } else {
      content = ListView(padding: EdgeInsets.zero, children: [
        if (!wide && !compactPeriod) const _PeriodSwitcher(),
        tour(_Hero(figures: figures, categories: categories, currency: currency, design: design, layout: wide ? _HeroLayout.wide : _HeroLayout.phone)),
        SizedBox(height: wide ? 10 : 12),
        list,
        bottom,
      ]);
    }

    final page = Column(children: [
      PageHeader(
        title: I18n.translate("start"),
        leading: wide ? (compactPeriod ? null : const _PeriodSwitcher()) : (state.bankAccounts.length > 1 ? const _AccountSwitcher() : null),
        actions: [
          if (compactPeriod) IconButton(
            icon: Icon(state.range == 0 ? Icons.calendar_month_outlined : Icons.history_rounded, color: context.pb.mute),
            tooltip: I18n.translate("selectInterval"),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onPressed: () => _pickPeriod(context),
          ),
        ],
      ),
      // the compact choice has no label, but another period than the current one has to be named
      if (compactPeriod && state.range != 0 && state.budgetRanges.isNotEmpty)
        Text(state.budgetRanges[state.range].label(), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
      Expanded(child: content),
    ]);
    if (!context.hasDetailPane || categories.isEmpty) return page;

    final selected = categories.any((c) => c.categoryId == _selected) ? _selected! : categories.first.categoryId;
    return Row(children: [
      Expanded(child: page),
      VerticalDivider(width: 1, color: context.pb.line),
      SizedBox(width: 312, child: Material(color: context.pb.surface, child: CategoryBookings(categoryId: selected))),
    ]);
  }
}

class _AccountSwitcher extends StatelessWidget {
  const _AccountSwitcher();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final filter = state.settings.filterBudget;
    final name = state.bankAccounts.where((a) => "${a.id}" == filter).firstOrNull?.name ?? I18n.translate("allAcc");
    return PopupMenuButton<String>(
      tooltip: I18n.translate("filterBankAccount"),
      initialValue: filter,
      position: PopupMenuPosition.under,
      borderRadius: BorderRadius.circular(22),
      onSelected: state.updateFilter,
      itemBuilder: (_) => [
        PopupMenuItem(value: "*", child: Text(I18n.translate("allAcc"))),
        for (final account in state.bankAccounts) PopupMenuItem(value: "${account.id}", child: Text(account.name)),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsetsDirectional.only(start: 13, end: 9),
        decoration: BoxDecoration(color: context.pb.surface, borderRadius: BorderRadius.circular(22)),
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
          const Icon(Icons.account_balance_wallet_outlined, size: 18),
          Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
          const Icon(Icons.expand_more_rounded, size: 20),
        ]),
      ),
    );
  }
}

class _PeriodSwitcher extends StatelessWidget {
  const _PeriodSwitcher();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    if (state.budgetRanges.isEmpty) return const SizedBox.shrink();
    Widget arrow(IconData icon, String key, int target) => IconButton(
      icon: Icon(icon, size: 26),
      tooltip: I18n.translate(key),
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      onPressed: target < 0 || target >= state.budgetRanges.length ? null : () => state.updateRangeSelection(target),
    );
    return Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      arrow(Icons.chevron_left_rounded, "previousPeriod", state.range + 1),
      Flexible(
        child: Tooltip(
          message: I18n.translate("selectInterval"),
          child: TextButton(
            style: TextButton.styleFrom(foregroundColor: context.pb.ink, padding: const EdgeInsets.symmetric(horizontal: 8)),
            onPressed: () => _pickPeriod(context),
            child: FittedBox(fit: BoxFit.scaleDown, child: Text(state.budgetRanges[state.range].label(), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
          ),
        ),
      ),
      arrow(Icons.chevron_right_rounded, "nextPeriod", state.range - 1),
    ]);
  }
}

/// All periods to choose from: 6 without Pro, 24 with it.
Future<void> _pickPeriod(BuildContext context) async {
  final state = context.read<BudgetState>();
  final index = await showPBSheet<int>(context, (context) => ListView(
    shrinkWrap: true,
    padding: EdgeInsets.only(bottom: 12 + MediaQuery.paddingOf(context).bottom),
    children: [
      SectionTitle(I18n.translate("selectInterval")),
      for (final (i, range) in state.budgetRanges.indexed)
        ListTile(
          title: Text(range.label(), style: TextStyle(fontWeight: i == state.range ? FontWeight.w600 : FontWeight.w400)),
          subtitle: i == 0 ? Text(I18n.translate("currentRange"), style: TextStyle(color: context.pb.mute)) : null,
          selected: i == state.range,
          trailing: i == state.range ? const Icon(Icons.check_rounded) : null,
          onTap: () => Navigator.of(context).pop(i),
        ),
    ],
  ));
  if (index != null && index != state.range) await state.updateRangeSelection(index);
}

/// The numbers of the selected period.
class _Figures {
  final double total;
  final double spent;
  final bool showSpent;

  /// The big number and what it means.
  final String label;
  final double amount;
  final bool over;

  /// Value and explanation.
  final List<(String, String)> facts;

  const _Figures({required this.total, required this.spent, required this.showSpent, required this.label, required this.amount, required this.over, required this.facts});

  factory _Figures.of(BudgetState state) {
    final currency = state.settings.currency;
    final showSpent = !state.settings.showAvailableBudget;
    final total = state.totalBudget;
    final spent = state.categories.fold(0.0, (sum, c) => sum + c.spent);
    final left = total - spent;
    final over = left < -0.004;
    final now = DateTime.now();
    final range = state.budgetRanges.elementAtOrNull(state.range);
    String days(int count) => count == 1 ? I18n.translate("oneDay") : I18n.translate("daysCount", placeholders: {"count": "$count"});

    return _Figures(
      total: total,
      spent: spent,
      showSpent: showSpent,
      label: I18n.translate(showSpent ? "labelSpent" : over ? "overBudget" : "leftOver"),
      amount: showSpent ? spent : left.abs(),
      over: over,
      facts: [
        if (range != null && range.contains(now)) ...[
          (formatMoney(max(0, left) / max(1, range.daysLeft(now)), currency), I18n.translate("perDay")),
          (days(range.daysLeft(now)), I18n.translate("untilDay", placeholders: {"date": DateFormat.MMMd(I18n.getLocaleString()).format(range.lastDay)})),
        ] else if (range != null) ...[
          (formatMoney(spent / max(1, range.days), currency), I18n.translate("perDayAverage")),
          (days(range.days), I18n.translate("inPeriod")),
        ],
        showSpent ? (formatMoney(left, currency), I18n.translate("availableStr")) : (formatMoney(spent, currency), I18n.translate("spentStr")),
      ],
    );
  }
}

enum _HeroLayout { phone, wide, aside }

/// The answer of the page: what is left, with the chart the user chose.
class _Hero extends StatelessWidget {
  final _Figures figures;
  final List<CategoryBudget> categories;
  final String currency;
  final DesignState design;
  final _HeroLayout layout;

  const _Hero({required this.figures, required this.categories, required this.currency, required this.design, required this.layout});

  @override
  Widget build(BuildContext context) {
    final wide = layout == _HeroLayout.wide;
    // 0 follows the design of the app: the arc, or the bar where a row of numbers fits
    final chart = design.arcStyle == 0 ? (wide ? 1 : 3) : design.arcStyle;
    final facts = _Facts(figures.facts);

    if (chart == 3) {
      return LayoutBuilder(builder: (context, constraints) => Column(children: [
        SizedBox(height: wide ? 0 : 4),
        OverviewArc(
          categories: categories, total: figures.total,
          width: min(wide ? 440 : 480, constraints.maxWidth * design.arcWidth.clamp(.2, .94)),
          portion: design.arcPercent / 100, rounded: design.arcSegmentsRounded,
          child: _BigNumber(figures: figures, currency: currency, center: true),
        ),
        const SizedBox(height: 16),
        facts,
      ]));
    }

    if (wide) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 8),
        child: Column(spacing: 14, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(flex: 2, child: _BigNumber(figures: figures, currency: currency)),
            const SizedBox(width: 20),
            Expanded(flex: 3, child: facts),
          ]),
          if (chart == 1) OverviewBar(categories: categories, total: figures.total),
        ]),
      );
    }

    final aside = layout == _HeroLayout.aside;
    final number = _BigNumber(figures: figures, currency: currency, center: !aside);
    if (aside && chart == 1) {
      return SizedBox(
        height: max(320, MediaQuery.sizeOf(context).height - 180),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 18, children: [
          OverviewBar(categories: categories, total: figures.total, axis: Axis.vertical),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 20, children: [
            number,
            for (final (value, label) in figures.facts) _Fact(value: value, label: label, center: false),
          ])),
        ]),
      );
    }
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: aside ? 0 : 16, vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
        number,
        if (chart == 1) OverviewBar(categories: categories, total: figures.total),
        facts,
      ]),
    );
  }
}

class _BigNumber extends StatelessWidget {
  final _Figures figures;
  final String currency;
  final bool center;

  const _BigNumber({required this.figures, required this.currency, this.center = false});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final state = context.read<BudgetState>();
    final whole = (figures.total - figures.total.roundToDouble()).abs() < .005;
    final mute = TextStyle(fontSize: 15, color: c.mute, fontFeatures: tabular);
    final over = figures.over && !figures.showSpent;
    return Tooltip(
      message: I18n.translate("toggleLeftSpent"),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => state.updateAvailableBudget(figures.showSpent),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
              if (over) Icon(Icons.error_rounded, size: 17, color: c.danger),
              Flexible(child: Text(figures.label, style: mute.copyWith(color: over ? c.danger : c.mute))),
            ]),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatMoney(figures.amount, currency),
                style: TextStyle(fontSize: 44, height: 1.15, fontWeight: FontWeight.w700, letterSpacing: -1.1, fontFeatures: tabular, color: over ? c.danger : c.ink),
              ),
            ),
            Text(I18n.translate("ofTotal", placeholders: {"total": formatMoney(figures.total, currency, cents: !whole)}), style: mute),
          ],
        ),
      ),
    );
  }
}

class _Facts extends StatelessWidget {
  final List<(String, String)> facts;

  const _Facts(this.facts);

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: context.isWide ? 0 : 16),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
      for (final (value, label) in facts) Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: _Fact(value: value, label: label, center: true))),
    ]),
  );
}

class _Fact extends StatelessWidget {
  final String value;
  final String label;
  final bool center;

  const _Fact({required this.value, required this.label, required this.center});

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.start, children: [
      FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: tabular))),
      FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: TextStyle(fontSize: 13, color: context.pb.mute))),
    ]),
  );
}

class _CategoryList extends StatelessWidget {
  final List<CategoryBudget> categories;
  final BudgetState state;
  final DesignState design;
  final int? selected;
  final ValueChanged<CategoryBudget> onOpen;
  final void Function(CategoryBudget category, Offset at) onMenu;

  const _CategoryList({required this.categories, required this.state, required this.design, required this.selected, required this.onOpen, required this.onMenu});

  @override
  Widget build(BuildContext context) {
    final wide = context.isWide;
    // 1 follows the design of the app: a + per row on the iPhone only, everywhere else one button is enough
    final addStyle = design.addExpenseStyle;
    final showAdd = addStyle != 1 || (!wide && Theme.of(context).platform == TargetPlatform.iOS);

    Widget item(CategoryBudget category) => GestureDetector(
      onLongPress: category.fixedOnly || !state.proStatusIsSet(mobileOnly: true) ? null : () => scanReceipt(context, categoryId: category.categoryId),
      onSecondaryTapUp: (details) => onMenu(category, details.globalPosition),
      child: OverviewCategory(
        category: category, currency: state.settings.currency, style: design.categoryMainStyle,
        showSpent: !state.settings.showAvailableBudget,
        selected: category.categoryId == selected,
        onTap: () => onOpen(category),
        trailing: !showAdd ? null : category.fixedOnly
          ? SizedBox(width: addStyle == 2 ? 10 : 48)
          : CategoryAddButton(name: category.displayName, labeled: addStyle == 2, onPressed: () => showQuickAdd(context, categoryId: category.categoryId)),
      ),
    );

    final items = [for (final category in categories) item(category)];
    final addCategory = categories.length > 1 ? null : TextButton.icon(
      onPressed: () => AppShell.maybeOf(context)?.go(ShellPage.planning),
      icon: const Icon(Icons.add_rounded),
      label: Text(I18n.translate("newCategory")),
    );

    if (!wide) {
      final rows = Column(children: [...items, ?addCategory]);
      if (!glassCardActive(context)) return PBCard(child: rows);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: glassSurface(context, borderRadius: 20, child: Material(color: Colors.transparent, child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: rows))),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
      child: LayoutBuilder(builder: (context, constraints) {
        const gap = 10.0;
        final columns = (constraints.maxWidth / (290 * max(1, MediaQuery.textScalerOf(context).scale(1)))).floor().clamp(1, 4);
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns - .01;
        return Wrap(spacing: gap, runSpacing: gap, children: [
          for (final (i, child) in items.indexed) SizedBox(width: width, child: _card(context, child, categories[i].categoryId == selected)),
          ?addCategory,
        ]);
      }),
    );
  }

  Widget _card(BuildContext context, Widget child, bool selected) {
    if (glassCardActive(context)) return glassSurface(context, borderRadius: 14, child: Material(color: Colors.transparent, child: child));
    final c = context.pb;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: selected ? null : Border.all(color: c.line)),
      child: Material(color: c.surface, borderRadius: BorderRadius.circular(14), child: child),
    );
  }
}
