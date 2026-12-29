import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/pages/shell.dart';
import 'package:jne_household_app/services/account_overview.dart';
import 'package:jne_household_app/widgets_shared/dialogs/bank_account_dialog.dart';
import 'package:jne_household_app/widgets_shared/main/bank_accounts.dart';
import 'package:jne_household_app/widgets_shared/main/money_flows.dart';
import 'package:provider/provider.dart';

/// Balances, transfers and monthly money flows. Wide windows show the latest
/// bookings of the selected account next to them.
class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key});

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  int? _selected;

  @override
  Widget build(BuildContext context) {
    final accounts = context.watch<BudgetState>().bankAccounts;
    final pane = context.hasDetailPane;
    final selected = accounts.where((account) => account.id == _selected).firstOrNull ?? accounts.firstOrNull;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PageHeader(title: I18n.translate("bankaccount")),
      Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: AccountList(
          selected: pane ? selected?.id : null,
          onSelect: pane ? (account) => setState(() => _selected = account.id) : null,
        )),
        if (pane && selected != null)
          Container(
            width: 360,
            decoration: BoxDecoration(color: context.pb.surface, border: BorderDirectional(start: BorderSide(color: context.pb.line))),
            child: _AccountDetails(key: ValueKey(selected.id), account: selected),
          ),
      ])),
    ]);
  }
}

class _AccountDetails extends StatefulWidget {
  final BankAccount account;

  const _AccountDetails({super.key, required this.account});

  @override
  State<_AccountDetails> createState() => _AccountDetailsState();
}

class _AccountDetailsState extends State<_AccountDetails> {
  late BudgetState _state;
  List<Expense>? _bookings;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _state = Provider.of<BudgetState>(context);
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    try {
      final bookings = await AccountOverview.latestBookings(widget.account.id!);
      if (mounted && request == _request) setState(() => _bookings = bookings);
    } catch (e, stack) {
      if (!mounted || request != _request) return;
      Logger().error("Could not load the bookings: $e\n$stack", tag: "accounts");
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final bookings = _bookings;
    final date = DateFormat.yMMMd(I18n.getLocaleString());
    return ListView(padding: const EdgeInsets.fromLTRB(16, 18, 16, 24), children: [
      Text(widget.account.displayName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      FilledButton.tonalIcon(
        onPressed: () => addOrEditAccountDialog(context, accountId: widget.account.id),
        icon: const Icon(Icons.edit_rounded, size: 18),
        label: Text(I18n.translate("editAccount")),
      ),
      const SizedBox(height: 20),
      Semantics(header: true, child: Text(I18n.translate("latestBookings"), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
      const SizedBox(height: 8),
      if (bookings != null && bookings.isEmpty)
        EmptyHint(icon: Icons.receipt_long_rounded, text: I18n.translate("noExpenses")),
      for (final booking in bookings ?? const <Expense>[])
        MergeSemantics(child: Container(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(spacing: 12, children: [
            if (_state.categories.where((category) => category.categoryId == booking.categoryId).firstOrNull case final category?)
              CategoryTile.of(category, size: 36)
            else
              const SizedBox(width: 36),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(booking.description.isEmpty ? I18n.translate("noDesc") : booking.description, style: const TextStyle(fontWeight: FontWeight.w500)),
              Text(date.format(booking.date), style: TextStyle(fontSize: 13, color: c.mute)),
            ])),
            Text(formatMoney(booking.amount, _state.settings.currency), style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: tabular)),
          ]),
        )),
    ]);
  }
}
