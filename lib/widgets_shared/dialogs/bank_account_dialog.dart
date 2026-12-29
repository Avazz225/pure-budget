import 'package:flutter/material.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/booking_principles.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/services/followed_ids.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/decimal_amount_field.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:jne_household_app/widgets_shared/main/money_flows.dart';
import 'package:provider/provider.dart';

/// Adds an account, or edits the one with [accountId].
Future<void> addOrEditAccountDialog(BuildContext context, {int? accountId}) async {
  final state = context.read<BudgetState>();
  final account = accountId == null ? null : await state.getCurrentBankAccount(accountId);
  if (!context.mounted) return;
  await showDialog<void>(context: context, builder: (context) => _AccountDialog(state: state, account: account));
}

/// The highest day a rule can count to in a month.
int maxDayFor(String principle) => principle.contains("Business") ? 23 : 31;

/// Checks the day of a rule like "{day}-th day of the month".
String? validateDay(String? value, String principle) {
  final day = int.tryParse(value ?? "");
  final max = maxDayFor(principle);
  return day == null || day < 1 || day > max ? I18n.translate("dayBetween", placeholders: {"max": "$max"}) : null;
}

/// Asks before something is deleted for good.
Future<bool> confirmDelete(BuildContext context, String messageKey) async => await showDialog<bool>(
  context: context,
  builder: (context) => AdaptiveAlertDialog(
    title: Text(I18n.translate("delete")),
    content: Text(I18n.translate(messageKey)),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(I18n.translate("cancel"))),
      TextButton(
        style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
        onPressed: () => Navigator.of(context).pop(true),
        child: Text(I18n.translate("delete")),
      ),
    ],
  ),
) ?? false;

class _AccountDialog extends StatefulWidget {
  final BudgetState state;
  final BankAccount? account;

  const _AccountDialog({required this.state, required this.account});

  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  final _form = GlobalKey<FormState>();
  late final BankAccount? _account = widget.account;
  late final _name = TextEditingController(text: _account?.displayName);
  late final _description = TextEditingController(text: _account?.description);
  late final _income = TextEditingController(text: _account == null ? null : I18n.normalizeValueString(_account.income));
  late final _balance = TextEditingController(text: _account == null ? "0" : I18n.normalizeValueString(_account.balance));
  late final _day = TextEditingController(text: "${_account?.budgetResetDay ?? 1}");
  late final FollowedIds _ids = FollowedIds(widget.state);
  late String _principle = _account?.budgetResetPrinciple ?? availablePrinciples.first;
  late bool _isCreditCard = _account?.isCreditCard ?? false;
  bool _busy = false;

  /// The accounts that can settle this one.
  late final List<BankAccount> _others = widget.state.bankAccounts.where((other) => other.id != _account?.id).toList();
  late int? _refillsFrom = _others.any((other) => other.id == _account?.refillsFrom) ? _account!.refillsFrom : _others.firstOrNull?.id;

  /// The default account always exists and always is a normal one.
  bool get _isDefault => _account?.id == -1;

  @override
  void initState() {
    super.initState();
    _ids;
  }

  @override
  void dispose() {
    _ids.dispose();
    for (final controller in [_name, _description, _income, _balance, _day]) {
      controller.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> _values() => {
    // the name of the default account stays translated until it is changed
    "name": _account != null && _name.text == _account.displayName ? _account.name : _name.text,
    "description": _description.text,
    "income": _isCreditCard ? 0.0 : parseAmount(_income.text) ?? 0.0,
    "balance": parseAmount(_balance.text) ?? 0.0,
    "budgetResetPrinciple": _principle,
    "budgetResetDay": principleWithoutDay.contains(_principle) ? 1 : int.tryParse(_day.text) ?? 1,
    "lastSavingRun": _account?.lastSavingRun ?? "none",
    "isCreditCard": _isCreditCard,
    "refillsFrom": _ids.current("bankaccounts", (_isCreditCard ? _refillsFrom : _account?.refillsFrom) ?? -1),
    "refillPrincipleMode": _account?.refillPrincipleMode ?? "monthly",
  };

  /// An account that another device has deleted meanwhile is added again.
  Future<void> _save({bool delete = false}) async {
    final id = _account == null ? null : _ids.current("bankaccounts", _account.id!);
    if (id != null && widget.state.bankAccounts.any((account) => account.id == id)) {
      await widget.state.updateOrDeleteBankAccount(_values(), id, delete);
    } else if (!delete) {
      await widget.state.addBankAccount(_values());
    }
  }

  Future<void> _run(Future<void> Function() change) async {
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    try {
      await change();
      if (mounted) navigator.pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = _account;
    return AdaptiveAlertDialog(
      title: Text(I18n.translate(account == null ? "addAccount" : "editAccount")),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(child: Form(
          key: _form,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
            if (!_isDefault && _others.isNotEmpty)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(I18n.translate("isCreditCard")),
                value: _isCreditCard,
                onChanged: (value) => setState(() => _isCreditCard = value),
              ),
            TextFormField(
              controller: _name,
              decoration: InputDecoration(labelText: I18n.translate("nameMand")),
              textInputAction: TextInputAction.next,
              validator: (value) => value == null || value.trim().isEmpty ? I18n.translate("nameRequired") : null,
            ),
            TextFormField(
              controller: _description,
              decoration: InputDecoration(labelText: I18n.translate("description")),
              textInputAction: TextInputAction.next,
            ),
            if (_isCreditCard)
              DropdownButtonFormField<int>(
                initialValue: _refillsFrom,
                isExpanded: true,
                decoration: InputDecoration(labelText: I18n.translate("refillsFrom")),
                items: [for (final other in _others) DropdownMenuItem(value: other.id, child: Text(other.displayName, overflow: TextOverflow.ellipsis))],
                onChanged: (value) => _refillsFrom = value,
              )
            else ...[
              DecimalAmountField(
                controller: _income, labelKey: "income", setState: setState,
                validator: (value) => parseAmount(value) == null ? I18n.translate("numberRequired") : null,
              ),
              DecimalAmountField(
                controller: _balance, labelKey: "balance", setState: setState,
                validator: (value) => value != null && value.isNotEmpty && parseAmount(value) == null ? I18n.translate("numberRequired") : null,
              ),
            ],
            DropdownButtonFormField<String>(
              initialValue: _principle,
              isExpanded: true,
              decoration: InputDecoration(labelText: I18n.translate(_isCreditCard ? "principle" : "selectPrinciple")),
              items: [
                for (final principle in availablePrinciples)
                  DropdownMenuItem(value: principle, child: Text(I18n.translate(principle, placeholders: {"day": "x"}), overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (value) => setState(() => _principle = value!),
            ),
            if (!principleWithoutDay.contains(_principle))
              TextFormField(
                controller: _day,
                decoration: InputDecoration(labelText: I18n.translate("bookingDay")),
                keyboardType: TextInputType.number,
                validator: (value) => validateDay(value, _principle),
              ),
          ]),
        )),
      ),
      actions: [
        if (account != null && !_isDefault)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: _busy ? null : () async {
              if (!await confirmDelete(context, "confirmDeleteAccount") || !mounted) return;
              await _run(() => _save(delete: true));
            },
            child: Text(I18n.translate("delete")),
          ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(I18n.translate("cancel"))),
        FilledButton(
          onPressed: _busy ? null : () {
            if (_form.currentState!.validate()) _run(_save);
          },
          child: Text(I18n.translate("save")),
        ),
      ],
    );
  }
}
