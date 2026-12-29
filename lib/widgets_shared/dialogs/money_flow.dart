import 'package:flutter/material.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/booking_principles.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/services/followed_ids.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/decimal_amount_field.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:jne_household_app/widgets_shared/dialogs/bank_account_dialog.dart';
import 'package:jne_household_app/widgets_shared/main/money_flows.dart';
import 'package:provider/provider.dart';

/// Adds a monthly money flow from [spenderId], or edits the one with [expenseId].
void addOrEditMoneyFlowDialog(BuildContext context, int spenderId, {int? expenseId}) {
  final state = context.read<BudgetState>();
  final flow = expenseId == null ? null : state.moneyFlows.where((flow) => flow.id == expenseId).firstOrNull;
  showDialog<void>(context: context, builder: (context) => _MoneyFlowDialog(state: state, spenderId: spenderId, flow: flow));
}

/// Sender and receiver of a transfer. Credit cards only receive money.
class AccountPairFields extends StatelessWidget {
  final List<BankAccount> accounts;
  final int? from;
  final int? to;
  final void Function(int? from, int? to) onChanged;

  const AccountPairFields({super.key, required this.accounts, required this.from, required this.to, required this.onChanged});

  static List<BankAccount> senders(List<BankAccount> accounts, int? keep) => accounts.where((account) => !account.isCreditCard || account.id == keep).toList();

  /// Another account than [from], [to] if that is possible.
  static int? receiver(List<BankAccount> accounts, int? from, int? to) {
    final others = accounts.where((account) => account.id != from);
    return others.any((account) => account.id == to) ? to : others.firstOrNull?.id;
  }

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
    _field("fromAccount", from, senders(accounts, from), (value) => onChanged(value, receiver(accounts, value, to))),
    _field("toAccount", to, accounts.where((account) => account.id != from).toList(), (value) => onChanged(from, value)),
  ]);

  // not a form field: the receiver also changes with the sender
  Widget _field(String label, int? value, List<BankAccount> choices, ValueChanged<int?> onChanged) => InputDecorator(
    decoration: InputDecoration(labelText: I18n.translate(label)),
    child: DropdownButtonHideUnderline(child: DropdownButton<int>(
      value: value,
      isExpanded: true,
      isDense: true,
      items: [for (final account in choices) DropdownMenuItem(value: account.id, child: Text(account.displayName, overflow: TextOverflow.ellipsis))],
      onChanged: onChanged,
    )),
  );
}

class _MoneyFlowDialog extends StatefulWidget {
  final BudgetState state;
  final int spenderId;
  final AutoExpense? flow;

  const _MoneyFlowDialog({required this.state, required this.spenderId, required this.flow});

  @override
  State<_MoneyFlowDialog> createState() => _MoneyFlowDialogState();
}

class _MoneyFlowDialogState extends State<_MoneyFlowDialog> {
  final _form = GlobalKey<FormState>();
  late final AutoExpense? _flow = widget.flow;
  late final _description = TextEditingController(text: _flow?.description);
  late final _amount = TextEditingController(text: _flow == null ? null : I18n.normalizeValueString(_flow.amount));
  late final _day = TextEditingController(text: "${_flow?.bookingDay ?? 1}");
  late final List<BankAccount> _accounts = widget.state.bankAccounts.toList();
  late final FollowedIds _ids = FollowedIds(widget.state);
  late String _principle = _flow?.bookingPrinciple ?? availablePrinciples.first;
  late int? _from = _accounts.any((account) => account.id == widget.spenderId) ? widget.spenderId : _accounts.firstOrNull?.id;
  late int? _to = AccountPairFields.receiver(_accounts, _from, _flow?.receiverAccountId);
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ids;
  }

  @override
  void dispose() {
    _ids.dispose();
    for (final controller in [_description, _amount, _day]) {
      controller.dispose();
    }
    super.dispose();
  }

  /// An amount of 0 deletes the flow. One that another device has deleted
  /// meanwhile is added again.
  Future<void> _save({bool delete = false}) async {
    final navigator = Navigator.of(context);
    final currentId = _flow == null ? null : _ids.current("autoexpenses", _flow.id!);
    final id = widget.state.moneyFlows.any((flow) => flow.id == currentId) ? currentId : null;
    if (delete && id == null) return navigator.pop();
    final flow = AutoExpense(
      id: id,
      categoryId: -1,
      amount: delete ? 0.0 : parseAmount(_amount.text)!,
      description: _description.text,
      bookingPrinciple: _principle,
      bookingDay: principleWithoutDay.contains(_principle) ? 1 : int.tryParse(_day.text) ?? 1,
      principleMode: _flow?.principleMode ?? "monthly",
      receiverAccountId: _ids.current("bankaccounts", _to!),
      moneyFlow: true,
      accountId: _ids.current("bankaccounts", _from!),
      ratePayment: false,
    );
    setState(() => _busy = true);
    try {
      await (id == null ? widget.state.addAutoExpense(flow) : widget.state.updateOrDeleteAutoExpense(flow));
      if (mounted) navigator.pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = !_busy && _from != null && _to != null;
    return AdaptiveAlertDialog(
      title: Text(I18n.translate(_flow == null ? "addMoneyFlow" : "editMoneyFlow")),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(child: Form(
          key: _form,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
            TextFormField(
              controller: _description,
              decoration: InputDecoration(labelText: I18n.translate("descriptionMand")),
              textInputAction: TextInputAction.next,
              validator: (value) => value == null || value.trim().isEmpty ? I18n.translate("descRequired") : null,
            ),
            DecimalAmountField(
              controller: _amount, labelKey: "moneyAmount", setState: setState, textInputAction: TextInputAction.done,
              validator: (value) => (parseAmount(value) ?? 0) == 0 ? I18n.translate("numberRequired") : null,
            ),
            AccountPairFields(accounts: _accounts, from: _from, to: _to, onChanged: (from, to) => setState(() {
              _from = from;
              _to = to;
            })),
            DropdownButtonFormField<String>(
              initialValue: _principle,
              isExpanded: true,
              decoration: InputDecoration(labelText: I18n.translate("principle")),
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
        if (_flow != null)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: !ready ? null : () async {
              if (await confirmDelete(context, "confirmDeleteMoneyFlow") && mounted) await _save(delete: true);
            },
            child: Text(I18n.translate("delete")),
          ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(I18n.translate("cancel"))),
        FilledButton(
          onPressed: !ready ? null : () {
            if (_form.currentState!.validate()) _save();
          },
          child: Text(I18n.translate("save")),
        ),
      ],
    );
  }
}
