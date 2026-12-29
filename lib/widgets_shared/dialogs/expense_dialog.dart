import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_budget.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/pages/quick_add.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/decimal_amount_field.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

/// Edits [expense]. Without one it opens the quick entry sheet.
///
/// The result says whether the caller should open the receipt scanner. The entry
/// sheet has its own button for it, so this is always false.
Future<bool> showExpenseDialog({
  required BuildContext context,
  String? category,
  int? categoryId,
  Expense? expense,
  required String accountId,
  required List<BankAccount> bankAccounts,
  required int bankAccoutCount,
  String? defaultVal,
  bool allowCamera = false,
  int? overrideBankAccount,
}) async {
  if (expense == null) {
    await showQuickAdd(context, categoryId: categoryId, amount: parseAmount(defaultVal));
  } else {
    await showPBSheet<void>(context, (_) => _ExpenseEditor(expense: expense));
  }
  return false;
}

class _ExpenseEditor extends StatefulWidget {
  final Expense expense;

  const _ExpenseEditor({required this.expense});

  @override
  State<_ExpenseEditor> createState() => _ExpenseEditorState();
}

class _ExpenseEditorState extends State<_ExpenseEditor> {
  final _formKey = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: I18n.normalizeValueString(widget.expense.amount));
  late final _note = TextEditingController(text: widget.expense.description);
  late DateTime _date = widget.expense.date;
  late int _categoryId = widget.expense.categoryId;
  late int _accountId = widget.expense.accountId;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _toggleSign() {
    final text = _amount.text;
    _amount.text = text.startsWith("-") ? text.substring(1) : "-$text";
    _amount.selection = TextSelection.collapsed(offset: _amount.text.length);
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      cancelText: I18n.translate("cancel"),
      helpText: I18n.translate("selectDate"),
      confirmText: I18n.translate("ok"),
      locale: Locale(I18n.getLocaleString()),
    );
    if (picked != null && mounted && !DateUtils.isSameDay(picked, _date)) setState(() => _date = picked);
  }

  Future<void> _run(Future<void> Function(BudgetState state) action) async {
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    try {
      await action(context.read<BudgetState>());
      if (mounted) navigator.pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    if (_busy || !(_formKey.currentState?.validate() ?? false)) return;
    widget.expense
      ..amount = parseAmount(_amount.text)!
      ..description = _note.text.trim()
      ..date = _date
      ..categoryId = _categoryId
      ..accountId = _accountId;
    _run((state) => state.saveExpense(widget.expense));
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AdaptiveAlertDialog(
        title: Text(I18n.translate("delete")),
        content: Text(I18n.translate("confirmDeleteExpense")),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(I18n.translate("cancel"))),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(I18n.translate("delete")),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _run((state) => state.deleteExpense(widget.expense));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final c = context.pb;
    final categories = widget.expense.auto ? state.categories : state.bookableCategories;
    final accounts = state.bankAccounts;
    CategoryBudget? current;
    for (final category in state.categories) {
      if (category.categoryId == _categoryId) current = category;
    }

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 20, 16, 16 + MediaQuery.paddingOf(context).bottom),
      child: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Row(children: [
              if (current != null) ...[CategoryTile.of(current), const SizedBox(width: 12)],
              Expanded(child: Text(I18n.translate("editExpense"), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
              IconButton(icon: const Icon(Icons.close_rounded), tooltip: I18n.translate("close"), onPressed: () => Navigator.of(context).pop()),
            ]),
            Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
              Expanded(
                child: DecimalAmountField(
                  controller: _amount,
                  labelKey: "moneyAmount",
                  setState: setState,
                  validator: (value) => (parseAmount(value) ?? 0) == 0 ? I18n.translate("validAmount") : null,
                ),
              ),
              // the decimal keyboard of iOS has no minus
              IconButton(
                onPressed: _toggleSign,
                tooltip: I18n.translate("changeSign"),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: const Text("±", textScaler: TextScaler.noScaling, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w500)),
              ),
            ]),
            TextField(
              controller: _note,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(labelText: I18n.translate("description")),
              onSubmitted: (_) => _save(),
            ),
            DropdownButtonFormField<int>(
              // a manual expense may still sit in a pot from before it became dynamic
              initialValue: categories.any((cat) => cat.categoryId == _categoryId) ? _categoryId : null,
              hint: Text(current?.displayName ?? I18n.translate("chooseCategory"), maxLines: 1, overflow: TextOverflow.ellipsis),
              isExpanded: true,
              decoration: InputDecoration(labelText: I18n.translate("planCategory")),
              items: [
                for (final category in categories)
                  DropdownMenuItem(value: category.categoryId, child: Text(category.displayName, maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (id) => setState(() => _categoryId = id ?? _categoryId),
            ),
            if (accounts.length > 1)
              DropdownButtonFormField<int>(
                initialValue: accounts.any((a) => a.id == _accountId) ? _accountId : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: I18n.translate("filterBankAccount")),
                items: [for (final a in accounts) DropdownMenuItem(value: a.id, child: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis))],
                onChanged: (id) => setState(() => _accountId = id ?? _accountId),
              ),
            Material(
              color: c.bg,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: _pickDate,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(spacing: 10, children: [
                    Icon(Icons.today_rounded, size: 20, color: c.mute),
                    Expanded(child: Text(DateFormat.yMMMMd(I18n.getLocaleString()).format(_date), style: const TextStyle(fontSize: 16))),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 4),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _busy ? null : _save,
              child: Text(I18n.translate("save")),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: c.danger),
              onPressed: _busy ? null : _delete,
              child: Text(I18n.translate("delete")),
            ),
          ],
        ),
      ),
    );
  }
}
