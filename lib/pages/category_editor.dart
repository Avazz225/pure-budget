import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart' hide colorToHex;
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/design/category_icons.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category.dart';
import 'package:jne_household_app/models/category_budget_plain.dart';
import 'package:jne_household_app/models/category_plain.dart';
import 'package:jne_household_app/services/dynamic_pots.dart';
import 'package:jne_household_app/services/followed_ids.dart';
import 'package:jne_household_app/services/forecast.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/decimal_amount_field.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:jne_household_app/widgets_shared/dialogs/color_picker_dialog.dart';
import 'package:jne_household_app/widgets_shared/main/plan_widgets.dart';
import 'package:provider/provider.dart';

/// Edits the category with [categoryId], or creates a new one without it.
Future<void> showCategoryEditor(BuildContext context, {int? categoryId}) async {
  Category? category;
  if (categoryId != null) {
    // the rows of all accounts, whatever the filter is
    final all = await DatabaseHelper().getCategories("*");
    category = all.where((c) => c.category.id == categoryId).firstOrNull;
    if (category == null || !context.mounted) return;
  }
  await showPBSheet(context, (_) => _CategoryEditor(category: category), maxWidth: 520);
}

/// Stands for "leave the manual bookings where they are".
const _keep = -99;

class _CategoryEditor extends StatefulWidget {
  final Category? category;

  const _CategoryEditor({this.category});

  @override
  State<_CategoryEditor> createState() => _CategoryEditorState();
}

class _CategoryEditorState extends State<_CategoryEditor> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _budget = TextEditingController();
  late final BudgetState _state = context.read<BudgetState>();
  late final FollowedIds _ids = FollowedIds(_state);
  late final int? _id = widget.category?.category.id;
  late final bool _unassigned = _id == -1;

  Color _color = availableColors.first;
  String? _icon;
  bool _iconChosen = false;
  bool _pot = false;
  bool _wasPot = false;
  bool _rollover = false;
  int? _account;
  double _elsewhere = 0;

  List<PlannedBooking> _fixed = [];

  /// Bookings per rule until now.
  Map<int, int> _booked = const {};
  List<({int id, double amount})> _manual = [];
  int? _moveTo;
  bool _saving = false;

  String get _filter => _state.settings.filterBudget;
  String _money(double value) => formatMoney(value, _state.settings.currency);

  @override
  void initState() {
    super.initState();
    _ids;
    final category = widget.category;
    if (category == null) return;
    final options = _state.categoryOptions[_id];
    final row = category.budgetFor(_filter);
    _name.text = _unassigned ? I18n.translate("unassigned") : category.category.name;
    if ((row?.budget ?? 0) > 0) _budget.text = I18n.normalizeValueString(row!.budget);
    _elsewhere = category.budget - (row?.budget ?? 0);
    _account = row?.overrideBankAccount;
    if (!_state.bankAccounts.any((a) => a.id == _account)) _account = null;
    _color = colorFromHex(category.category.color) ?? _color;
    _iconChosen = options?.icon != null;
    _icon = options?.icon ?? guessCategoryIcon(category.category.name);
    _pot = _wasPot = options?.fixedOnly ?? false;
    _rollover = options?.rolloverSince != null;
    if (!_unassigned) _loadBookings();
  }

  @override
  void dispose() {
    _ids.dispose();
    _name.dispose();
    _budget.dispose();
    super.dispose();
  }

  Future<void> _loadBookings() async {
    final manual = await manualBookings(_id!);
    final counts = await bookedBefore(DateTime.now());
    final booked = _state.budgetRanges.isEmpty
      ? <PlannedBooking>[]
      : await bookingsIn(_state.budgetRanges.first, _filter, _state.bankAccounts);
    if (!mounted) return;
    setState(() {
      _manual = manual;
      _booked = counts;
      // -2 marks the settlement of a credit card
      _fixed = booked.where((b) => b.categoryId == _id && (b.auto || b.ruleId == -2)).toList();
    });
  }

  Category _changed(Category? current) {
    final category = current ?? Category(
      budget: 0,
      category: CategoryPlain({"name": "", "color": "", "position": _state.categories.length}),
      categoryBudgetsPlain: [
        for (final account in _state.bankAccounts) CategoryBudgetPlain({"categoryId": -1, "accountId": account.id, "budget": 0.0, "overrideBankAccount": _account}),
      ],
    );
    if (!_unassigned) category.category.name = _name.text.trim();
    category.category.color = colorToHex(_color);
    if (!_pot || _unassigned) {
      category.setBudget(_filter, _unassigned ? category.budgetFor(_filter)?.budget ?? 0 : parseAmount(_budget.text)!, _account);
    } else if (current == null) {
      // keeps the pot alive until its size is stored
      category.setBudget("*", 0.01, null);
    }
    return category;
  }

  /// The edited category as it is now, a sync may have changed it meanwhile.
  Future<Category?> _current() async {
    if (_id == null) return null;
    final id = _ids.current("categories", _id);
    return (await DatabaseHelper().getCategories("*")).where((c) => c.category.id == id).firstOrNull ?? widget.category;
  }

  Future<void> _save() async {
    if (_saving || !(_form.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    try {
      final current = await _current();
      final account = _account;
      if (account != null) _account = _ids.current("bankaccounts", account);
      final moveTo = _moveTo;
      await saveCategory(
        _state,
        _changed(current),
        icon: _icon,
        fixedOnly: _pot,
        rollover: _rollover && !_pot,
        moveManualTo: _pot && moveTo != null && moveTo != _keep ? _ids.current("categories", moveTo) : null,
      );
      navigator.pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final navigator = Navigator.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AdaptiveAlertDialog(
        title: Text(I18n.translate("delete")),
        content: Text(I18n.translate("confirmDeleteCategory")),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(I18n.translate("cancel"))),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: context.pb.danger),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(I18n.translate("delete")),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final current = (await _current())!;
    // a pot belongs to all accounts, whatever the filter is
    if (_wasPot) current.clearBudget("*");
    await _state.deleteCategory(current);
    navigator.pop();
  }

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Semantics(header: true, child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
  );

  Widget _budgetField() => DecimalAmountField(
    controller: _budget,
    labelKey: "budget",
    textInputAction: TextInputAction.done,
    setState: setState,
    validator: (value) {
      final budget = parseAmount(value);
      // without a budget on any account the category would count as deleted
      return budget == null || budget < 0 || (budget < 0.005 && _elsewhere <= 0) ? I18n.translate("numberRequired") : null;
    },
  );

  List<Widget> _potFields() {
    final booked = <int?, (String, double, int)>{};
    for (final b in _fixed) {
      final before = booked[b.ruleId];
      booked[b.ruleId] = (b.description, (before?.$2 ?? 0) + b.amount, (before?.$3 ?? 0) + 1);
    }
    final now = DateTime.now();
    final later = [
      for (final rule in _id == null ? const [] : fixedCostRules(_state))
        if (rule.categoryId == _id && !booked.containsKey(rule.id))
          // paid off installments are not coming any more
          if (rule.amountAfter(_booked[rule.id] ?? 0) case final double amount) (rule, amount, nextBooking(rule, now, booked: _booked[rule.id] ?? 0)),
    ];
    final mute = context.pb.mute;
    Widget line(String name, String value, {Color? color}) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(spacing: 12, children: [
        Expanded(child: Text(name, style: TextStyle(color: color))),
        Text(value, style: TextStyle(color: color, fontFeatures: tabular, fontWeight: FontWeight.w600)),
      ]),
    );
    return [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: context.pb.bg, borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_money(_fixed.fold(0.0, (sum, b) => sum + b.amount)), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, fontFeatures: tabular)),
            const SizedBox(height: 4),
            Text(I18n.translate("planPotExplain"), style: TextStyle(fontSize: 14, color: mute)),
            const SizedBox(height: 6),
            if (booked.isEmpty) Text(I18n.translate("planPotEmpty"), style: TextStyle(fontSize: 14, color: mute)),
            for (final (name, amount, count) in booked.values) line(count > 1 ? "$name ($count ×)" : name, _money(amount)),
            for (final (rule, amount, date) in later)
              line(date == null ? rule.description : "${rule.description}, ${I18n.translate("planDueFrom", placeholders: {"date": planDate(date, short: true)})}", _money(amount), color: mute),
          ],
        ),
      ),
      if (_manual.isNotEmpty) ..._manualFields(),
    ];
  }

  List<Widget> _manualFields() => [
    const SizedBox(height: 12),
    Text(I18n.translate("planManualInPot", placeholders: {
      "count": "${_manual.length}",
      "value": _money(_manual.fold(0.0, (sum, b) => sum + b.amount)),
    })),
    const SizedBox(height: 8),
    DropdownButtonFormField<int>(
      initialValue: _moveTo,
      isExpanded: true,
      decoration: InputDecoration(labelText: I18n.translate("planMoveManual")),
      validator: (value) => value == null && !_wasPot ? I18n.translate("planChoose") : null,
      items: [
        for (final category in _state.bookableCategories.where((c) => c.categoryId != _id))
          DropdownMenuItem(value: category.categoryId, child: Text(I18n.translate("planMoveTo", placeholders: {"name": category.displayName}), overflow: TextOverflow.ellipsis)),
        DropdownMenuItem(value: _keep, child: Text(I18n.translate("planKeepInPot"), overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (value) => setState(() => _moveTo = value),
    ),
  ];

  Widget _colors() {
    final custom = !availableColors.any((c) => c.toARGB32() == _color.toARGB32());
    Widget dot({required Color color, required bool selected, required String label, required VoidCallback onTap, IconData icon = Icons.check_rounded, bool showIcon = false}) => Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: SizedBox.square(
          dimension: 44,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: selected ? Border.all(color: context.pb.ink, width: 2) : null),
              child: selected || showIcon ? Icon(icon, size: 20, color: ThemeData.estimateBrightnessForColor(color) == Brightness.dark ? Colors.white : Colors.black) : null,
            ),
          ),
        ),
      ),
    );
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final (i, color) in availableColors.indexed)
          dot(color: color, selected: color.toARGB32() == _color.toARGB32(), label: I18n.translate("color", placeholders: {"index": "${i + 1}"}), onTap: () => setState(() => _color = color)),
        dot(
          color: custom ? _color : context.pb.track,
          selected: custom,
          showIcon: true,
          icon: Icons.palette_rounded,
          label: I18n.translate("planCustomColor"),
          onTap: () async {
            final color = await openColorPickerDialog(context, _color);
            if (mounted) setState(() => _color = color);
          },
        ),
      ],
    );
  }

  Widget _icons() => Wrap(
    spacing: 4,
    runSpacing: 4,
    children: [
      for (final (i, entry) in categoryIcons.entries.indexed)
        Semantics(
          button: true,
          selected: entry.key == _icon,
          label: "${I18n.translate("planIcon")} ${i + 1}",
          child: InkWell(
            key: ValueKey("icon ${entry.key}"),
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() {
              _icon = entry.key;
              _iconChosen = true;
            }),
            child: SizedBox.square(
              dimension: 46,
              child: entry.key == _icon
                ? CategoryTile(color: _color, icon: entry.value, size: 46)
                : Icon(entry.value, color: context.pb.mute),
            ),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 8, 8),
          child: Row(
            spacing: 12,
            children: [
              CategoryTile(color: _color, icon: categoryIcon(_icon, unassigned: _unassigned)),
              Expanded(child: Text(I18n.translate(_id == null ? "newCategory" : "editCategory"), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
              IconButton(onPressed: () => Navigator.of(context).pop(), tooltip: I18n.translate("close"), icon: const Icon(Icons.close_rounded)),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Form(
              key: _form,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_unassigned) ...[
                    TextFormField(
                      controller: _name,
                      textInputAction: TextInputAction.next,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(labelText: I18n.translate("name")),
                      validator: (value) => value == null || value.trim().isEmpty ? I18n.translate("nameRequired") : null,
                      onChanged: (value) {
                        if (!_iconChosen) setState(() => _icon = guessCategoryIcon(value));
                      },
                    ),
                    const SizedBox(height: 12),
                    // larger text would break the words apart on small phones
                    MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.25,
                      child: PBSegments(
                        items: {false: I18n.translate("planFixedBudget"), true: I18n.translate("dynamicPot")},
                        value: _pot,
                        onChanged: (value) => setState(() => _pot = value),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_pot) ..._potFields() else _budgetField(),
                    const SizedBox(height: 4),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(I18n.translate("planRollover")),
                      subtitle: Text(I18n.translate("planRolloverHint"), style: TextStyle(color: c.mute)),
                      value: _rollover && !_pot,
                      onChanged: _pot ? null : (value) => setState(() => _rollover = value),
                    ),
                  ],
                  if (_state.bankAccounts.length > 1 && !_pot) ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int?>(
                      initialValue: _account,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: I18n.translate("overrideAccount")),
                      items: [
                        DropdownMenuItem(value: null, child: Text(I18n.translate("defaultAccount"))),
                        for (final account in _state.bankAccounts)
                          DropdownMenuItem(value: account.id, child: Text(account.name, overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (value) => setState(() => _account = value),
                    ),
                  ],
                  _title(I18n.translate("planColor")),
                  _colors(),
                  if (!_unassigned) ...[_title(I18n.translate("planIcon")), _icons()],
                ],
              ),
            ),
          ),
        ),
        SheetActions(
          onDelete: _id == null || _unassigned ? null : _delete,
          onSave: _saving ? null : _save,
        ),
      ],
    );
  }
}
