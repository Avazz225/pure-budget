import 'package:flutter/material.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/helper/free_restrictions.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/services/account_overview.dart';
import 'package:jne_household_app/widgets_mobile/main/upgrade_to_pro.dart';
import 'package:jne_household_app/widgets_shared/dialogs/bank_account_dialog.dart';
import 'package:jne_household_app/widgets_shared/dialogs/money_flow.dart';
import 'package:jne_household_app/widgets_shared/dialogs/money_flow_manual.dart';
import 'package:jne_household_app/widgets_shared/main/money_flows.dart';
import 'package:provider/provider.dart';

/// The accounts for screens that are not built like a page, e.g. the introduction.
Widget bankAccounts(BuildContext context, BudgetState budgetState, Function setState) => const AccountList();

/// Account cards, transfers and monthly money flows. Tapping a card edits the
/// account unless [onSelect] is given.
class AccountList extends StatefulWidget {
  final int? selected;
  final ValueChanged<BankAccount>? onSelect;

  const AccountList({super.key, this.selected, this.onSelect});

  @override
  State<AccountList> createState() => _AccountListState();
}

class _AccountListState extends State<AccountList> {
  late BudgetState _state;
  AccountOverview? _overview;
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
      final overview = await AccountOverview.load(_state);
      if (mounted && request == _request) setState(() => _overview = overview);
    } catch (e, stack) {
      if (!mounted || request != _request) return;
      Logger().error("Could not load the accounts: $e\n$stack", tag: "accounts");
    }
  }

  @override
  Widget build(BuildContext context) {
    final overview = _overview;
    if (overview == null) return const Center(child: CircularProgressIndicator());
    final accounts = overview.accounts;
    final allowMore = _state.proStatusIsSet(simplePro: true) || accounts.length < maxFreeAccounts;
    final several = accounts.length > 1;

    return ListView(
      key: const PageStorageKey("accounts"),
      padding: EdgeInsets.only(top: 8, bottom: 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        for (final account in accounts)
          _AccountCard(
            account: account,
            subtitle: _describe(account, accounts),
            amount: formatMoney(account.isCreditCard ? -(overview.openCardAmounts[account.id] ?? 0.0) : account.balance, _state.settings.currency),
            selected: widget.onSelect != null && account.id == widget.selected,
            onTap: () => widget.onSelect == null ? addOrEditAccountDialog(context, accountId: account.id) : widget.onSelect!(account),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Wrap(spacing: 10, runSpacing: 4, children: [
            if (several) FilledButton.tonalIcon(
              onPressed: () => transferDialog(context, spenderId: widget.selected),
              icon: const Icon(Icons.swap_horiz_rounded, size: 20),
              label: Text(I18n.translate("transferMoney")),
            ),
            if (allowMore) FilledButton.tonalIcon(
              onPressed: () => addOrEditAccountDialog(context),
              icon: const Icon(Icons.add_rounded, size: 20),
              label: Text(I18n.translate("addAccount")),
            ),
          ]),
        ),
        if (!allowMore) Padding(
          padding: const EdgeInsets.only(top: 8),
          child: PBCard(padding: EdgeInsets.zero, child: upgradeToProBtn(context, "addAccountMax", {"count": "$maxFreeAccounts"})),
        ),
        if (several || _state.moneyFlows.isNotEmpty) ...[
          SectionTitle(I18n.translate("monthlyTransfers"), trailing: IconButton(
            tooltip: I18n.translate("addMoneyFlow"),
            color: context.pb.accent,
            onPressed: several ? () => addOrEditMoneyFlowDialog(context, _spender(accounts)) : null,
            icon: const Icon(Icons.add_rounded),
          )),
          MoneyFlowList(flows: _state.moneyFlows, accounts: accounts, currency: _state.settings.currency),
        ],
      ],
    );
  }

  /// The selected account, unless it is a credit card, which only receives money.
  int _spender(List<BankAccount> accounts) {
    final selected = accounts.where((account) => account.id == widget.selected && !account.isCreditCard).firstOrNull;
    return selected?.id ?? accounts.firstWhere((account) => !account.isCreditCard, orElse: () => accounts.first).id!;
  }

  String _describe(BankAccount account, List<BankAccount> accounts) {
    String money(double value) => formatMoney(value, _state.settings.currency, cents: value % 1 != 0);
    String nameOf(int id) => accounts.where((other) => other.id == id).firstOrNull?.displayName ?? I18n.translate("unassignedAccount");
    final senders = {for (final flow in _state.moneyFlows) if (flow.receiverAccountId == account.id) flow.accountId};
    return [
      if (account.description.isNotEmpty) account.description,
      if (account.isCreditCard) ...[
        "${I18n.translate("refillsFrom")}: ${nameOf(account.refillsFrom)}",
        I18n.translate(account.budgetResetPrinciple, placeholders: {"day": "${account.budgetResetDay}"}),
      ] else if (account.income != 0 || senders.isEmpty)
        I18n.translate("incomePerMonth", placeholders: {"value": money(account.income)}),
      if (senders.isNotEmpty)
        I18n.translate("getsTransfers", placeholders: {"value": money(account.transfers), "accounts": senders.map(nameOf).join(", ")}),
    ].join("\n");
  }
}

class _AccountCard extends StatelessWidget {
  final BankAccount account;
  final String subtitle;
  final String amount;
  final bool selected;
  final VoidCallback onTap;

  const _AccountCard({required this.account, required this.subtitle, required this.amount, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final value = Text(amount, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, fontFeatures: tabular));
    // large text needs the width for the name
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? c.soft : c.surface,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(spacing: 10, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                  Text(account.displayName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                  Text(subtitle, style: TextStyle(fontSize: 13, color: c.mute, fontFeatures: tabular)),
                  if (stacked) value,
                ])),
                if (!stacked) value,
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
