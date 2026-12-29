import 'package:flutter/material.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/services/followed_ids.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/decimal_amount_field.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:jne_household_app/widgets_shared/dialogs/money_flow.dart';
import 'package:jne_household_app/widgets_shared/main/money_flows.dart';
import 'package:provider/provider.dart';

/// Moves money once from one account to another, from [spenderId] if possible.
void transferDialog(BuildContext context, {int? spenderId}) {
  final state = context.read<BudgetState>();
  showDialog<void>(context: context, builder: (context) => _TransferDialog(state: state, spenderId: spenderId));
}

class _TransferDialog extends StatefulWidget {
  final BudgetState state;
  final int? spenderId;

  const _TransferDialog({required this.state, required this.spenderId});

  @override
  State<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends State<_TransferDialog> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  late final List<BankAccount> _accounts = widget.state.bankAccounts.toList();
  late int? _from = () {
    final senders = AccountPairFields.senders(_accounts, null);
    return senders.any((account) => account.id == widget.spenderId) ? widget.spenderId : senders.firstOrNull?.id;
  }();
  late int? _to = AccountPairFields.receiver(_accounts, _from, null);
  late final FollowedIds _ids = FollowedIds(widget.state);
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ids;
  }

  @override
  void dispose() {
    _ids.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _transfer() async {
    if (!_form.currentState!.validate()) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final amount = parseAmount(_amount.text)!;
    String name(int? id) => _accounts.firstWhere((account) => account.id == id).displayName;
    setState(() => _busy = true);
    try {
      await widget.state.moneyFlowOnce(_ids.current("bankaccounts", _from!), name(_from), _ids.current("bankaccounts", _to!), name(_to), amount);
      if (!mounted) return;
      navigator.pop();
      messenger?.showSnackBar(SnackBar(content: Text(I18n.translate("transferDone", placeholders: {"value": formatMoney(amount, widget.state.settings.currency)}))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AdaptiveAlertDialog(
    title: Text(I18n.translate("transferMoney")),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(child: Form(
        key: _form,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
          DecimalAmountField(
            controller: _amount, labelKey: "moneyAmount", setState: setState, textInputAction: TextInputAction.done,
            validator: (value) => (parseAmount(value) ?? 0) <= 0 ? I18n.translate("numberRequired") : null,
          ),
          AccountPairFields(accounts: _accounts, from: _from, to: _to, onChanged: (from, to) => setState(() {
            _from = from;
            _to = to;
          })),
        ]),
      )),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(I18n.translate("cancel"))),
      FilledButton(onPressed: _busy || _from == null || _to == null ? null : _transfer, child: Text(I18n.translate("transferMoney"))),
    ],
  );
}
