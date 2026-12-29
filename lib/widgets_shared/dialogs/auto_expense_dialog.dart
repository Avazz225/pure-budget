import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/booking_principles.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/services/followed_ids.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/decimal_amount_field.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:jne_household_app/widgets_shared/main/datepicker.dart';
import 'package:jne_household_app/widgets_shared/main/plan_widgets.dart';
import 'package:provider/provider.dart';

/// Adds a fixed cost, with [categoryId] preselected, or edits the one with
/// [expenseId]. Choosing another category moves it.
void addOrEditAutoExpenseDialog(BuildContext context, int categoryId, {int? expenseId}) {
  final existing = expenseId == null ? null : context.read<BudgetState>().autoExpenses.where((e) => e.id == expenseId).firstOrNull;
  showPBSheet(context, (_) => _FixedCostEditor(categoryId: categoryId, existing: existing));
}

class _FixedCostEditor extends StatefulWidget {
  final int categoryId;
  final AutoExpense? existing;

  const _FixedCostEditor({required this.categoryId, this.existing});

  @override
  State<_FixedCostEditor> createState() => _FixedCostEditorState();
}

class _FixedCostEditorState extends State<_FixedCostEditor> {
  final _form = GlobalKey<FormState>();
  final _description = TextEditingController();
  final _amount = TextEditingController();
  final _day = TextEditingController(text: "1");
  final _rateCount = TextEditingController();
  final _firstRate = TextEditingController();
  final _lastRate = TextEditingController();
  late final BudgetState _state = context.read<BudgetState>();

  late final FollowedIds _ids = FollowedIds(_state);
  late int _category;
  late int _account;
  String _mode = "monthly";
  String _principle = availablePrinciples.first;
  bool _rates = false;
  bool _firstDifferent = false;
  bool _lastDifferent = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ids;
    final filter = int.tryParse(_state.settings.filterBudget);
    _category = widget.categoryId;
    _account = filter ?? _state.bankAccounts.first.id!;
    final existing = widget.existing;
    if (existing != null) {
      _category = existing.categoryId;
      _account = existing.accountId;
      _description.text = existing.description;
      _amount.text = I18n.normalizeValueString(existing.amount);
      _day.text = "${existing.bookingDay}";
      _mode = existing.principleMode;
      _principle = existing.bookingPrinciple;
      _rates = existing.ratePayment;
      _rateCount.text = "${existing.rateCount ?? ""}";
      _firstDifferent = existing.firstRateAmount != null;
      _lastDifferent = existing.lastRateAmount != null;
      if (_firstDifferent) _firstRate.text = I18n.normalizeValueString(existing.firstRateAmount!);
      if (_lastDifferent) _lastRate.text = I18n.normalizeValueString(existing.lastRateAmount!);
    }
    if (!_state.categories.any((c) => c.categoryId == _category)) _category = -1;
    if (!_state.bankAccounts.any((a) => a.id == _account)) _account = -1;
  }

  @override
  void dispose() {
    _ids.dispose();
    for (final controller in [_description, _amount, _day, _rateCount, _firstRate, _lastRate]) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Null for a new rule, and for one another device has deleted meanwhile: it
  /// is saved as a new one then.
  int? get _currentId {
    final existing = widget.existing;
    if (existing == null) return null;
    final id = _ids.current("autoexpenses", existing.id!);
    return _state.autoExpenses.any((e) => e.id == id) ? id : null;
  }

  AutoExpense _edited() => AutoExpense(
    id: _currentId,
    categoryId: _ids.current("categories", _category),
    amount: parseAmount(_amount.text) ?? 0,
    description: _description.text.trim(),
    bookingPrinciple: _principle,
    bookingDay: _needsDay ? int.tryParse(_day.text) ?? 1 : 1,
    principleMode: _mode,
    accountId: _ids.current("bankaccounts", _account),
    moneyFlow: false,
    receiverAccountId: -1,
    ratePayment: _rates,
    rateCount: _rates ? int.tryParse(_rateCount.text) : null,
    firstRateAmount: _rates && _firstDifferent ? parseAmount(_firstRate.text) : null,
    lastRateAmount: _rates && _lastDifferent ? parseAmount(_lastRate.text) : null,
  );

  bool get _needsDay => _mode == "monthly" && !principleWithoutDay.contains(_principle);

  Future<void> _save() async {
    if (_saving || !(_form.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    try {
      final edited = _edited();
      final existing = widget.existing;
      if (existing == null || edited.id == null) {
        await _state.addAutoExpense(edited);
      } else {
        if (existing.categoryId != _category) {
          // takes the booking of today along, saving the rule only replaces later ones
          await DatabaseHelper().moveAutoExpense(edited.id!, edited.categoryId, edited.accountId);
        }
        await _state.updateOrDeleteAutoExpense(edited);
      }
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
        content: Text(I18n.translate("confirmDeleteAutoExpense")),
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
    // an amount of 0 deletes the rule
    final edited = _edited()..amount = 0;
    if (edited.id != null) await _state.updateOrDeleteAutoExpense(edited);
    navigator.pop();
  }

  String? _amountRequired(String? value) => (parseAmount(value) ?? 0) == 0 ? I18n.translate("numberRequired") : null;

  Widget _switch(String key, bool value, ValueChanged<bool> onChanged) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(I18n.translate(key)),
    value: value,
    onChanged: (value) => setState(() => onChanged(value)),
  );

  Widget _dropdown<T>({required String label, required T value, required Map<T, String> items, required ValueChanged<T> onChanged}) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        value: value,
        isExpanded: true,
        isDense: true,
        items: [for (final item in items.entries) DropdownMenuItem(value: item.key, child: Text(item.value, overflow: TextOverflow.ellipsis))],
        onChanged: (value) {
          if (value != null) setState(() => onChanged(value));
        },
      ),
    ),
  );

  Widget _yearlyDate() => InkWell(
    borderRadius: BorderRadius.circular(14),
    onTap: () async {
      final date = await pickMonthDayWithDatePicker(context, providedDate: DateTime.tryParse(_principle));
      if (mounted) setState(() => _principle = date.toIso8601String());
    },
    child: InputDecorator(
      decoration: InputDecoration(labelText: I18n.translate("date"), suffixIcon: const Icon(Icons.calendar_month_rounded)),
      child: Text(planDate(DateTime.tryParse(_principle) ?? DateTime.now())),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 8, 8),
        child: Row(
          children: [
            Expanded(child: Text(I18n.translate(widget.existing == null ? "planAddFixed" : "planEditFixed"), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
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
              spacing: 12,
              children: [
                TextFormField(
                  controller: _description,
                  textInputAction: TextInputAction.next,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(labelText: I18n.translate("descriptionMand")),
                  validator: (value) => value == null || value.trim().isEmpty ? I18n.translate("descRequired") : null,
                ),
                DecimalAmountField(
                  controller: _amount,
                  labelKey: _rates ? "rate" : "moneyAmount",
                  textInputAction: TextInputAction.done,
                  setState: setState,
                  validator: _amountRequired,
                ),
                _dropdown(
                  label: I18n.translate("planCategory"),
                  value: _category,
                  items: {for (final c in _state.categories) c.categoryId: c.displayName},
                  onChanged: (value) => _category = value,
                ),
                _dropdown(
                  label: I18n.translate("interval"),
                  value: _mode,
                  items: {for (final mode in principleModes) mode: I18n.translate(mode)},
                  onChanged: (value) {
                    if (value == _mode) return;
                    _mode = value;
                    _principle = switch (value) {
                      "weekly" => availableWeekDays.first,
                      "yearly" => DateTime.now().toIso8601String(),
                      _ => availablePrinciples.first,
                    };
                  },
                ),
                if (_mode == "weekly" || _mode == "monthly")
                  _dropdown(
                    label: I18n.translate("principle"),
                    value: _principle,
                    items: {for (final p in _mode == "monthly" ? availablePrinciples : availableWeekDays) p: I18n.translate(p, placeholders: {"day": "x"})},
                    onChanged: (value) => _principle = value,
                  ),
                if (_needsDay)
                  TextFormField(
                    controller: _day,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(labelText: I18n.translate("bookingDay")),
                    validator: (value) {
                      final day = int.tryParse(value ?? "") ?? 0;
                      return day < 1 || day > 31 ? I18n.translate("planDayRange") : null;
                    },
                  ),
                if (_mode == "yearly") _yearlyDate(),
                if (_state.settings.filterBudget == "*" && _state.bankAccounts.length > 1)
                  _dropdown(
                    label: I18n.translate("filterBankAccount"),
                    value: _account,
                    items: {for (final a in _state.bankAccounts) a.id!: a.name},
                    onChanged: (value) => _account = value,
                  ),
                _switch("ratePayment", _rates, (value) => _rates = value),
                if (_rates) ...[
                  TextFormField(
                    controller: _rateCount,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(labelText: I18n.translate("rateCount")),
                    validator: (value) => (int.tryParse(value ?? "") ?? 0) < 1 ? I18n.translate("numberRequired") : null,
                  ),
                  _switch("firstRateDifferent", _firstDifferent, (value) => _firstDifferent = value),
                  if (_firstDifferent) DecimalAmountField(controller: _firstRate, labelKey: "firstRate", setState: setState, validator: _amountRequired),
                  _switch("lastRateDifferent", _lastDifferent, (value) => _lastDifferent = value),
                  if (_lastDifferent) DecimalAmountField(controller: _lastRate, labelKey: "lastRate", setState: setState, validator: _amountRequired),
                ],
              ],
            ),
          ),
        ),
      ),
      SheetActions(onDelete: widget.existing == null ? null : _delete, onSave: _saving ? null : _save),
    ],
  );
}
