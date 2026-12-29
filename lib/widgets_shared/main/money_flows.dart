import 'package:flutter/material.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/autoexpenses.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/widgets_shared/dialogs/money_flow.dart';

/// Icon in the colors of selected surfaces, the size of a category tile.
class NeutralTile extends StatelessWidget {
  final IconData icon;

  const NeutralTile(this.icon, {super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(color: context.pb.soft, borderRadius: BorderRadius.circular(12)),
    child: Icon(icon, size: 22, color: context.pb.onSoft),
  );
}

/// Money that goes from one account to another every month. Tapping edits it.
class MoneyFlowList extends StatelessWidget {
  final List<AutoExpense> flows;
  final List<BankAccount> accounts;
  final String currency;

  const MoneyFlowList({super.key, required this.flows, required this.accounts, required this.currency});

  @override
  Widget build(BuildContext context) {
    final mute = TextStyle(fontSize: 13, color: context.pb.mute);
    String name(int id) => accounts.where((account) => account.id == id).firstOrNull?.displayName ?? I18n.translate("unassignedAccount");

    return PBCard(child: Column(children: [
      if (flows.isEmpty)
        Padding(padding: const EdgeInsets.all(18), child: Text(I18n.translate("monthlyFlowsHint"), style: TextStyle(color: context.pb.mute))),
      for (final flow in flows)
        InkWell(
          onTap: () => addOrEditMoneyFlowDialog(context, flow.accountId, expenseId: flow.id),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 16, 12),
            child: Row(spacing: 12, children: [
              const NeutralTile(Icons.arrow_forward_rounded),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                Text(flow.description, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                Text("${name(flow.accountId)} → ${name(flow.receiverAccountId)}", style: mute),
                Text(I18n.translate(flow.bookingPrinciple, placeholders: {"day": "${flow.bookingDay}"}), style: mute),
              ])),
              Text(formatMoney(flow.amount, currency), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: tabular)),
            ]),
          ),
        ),
    ]));
  }
}

extension AccountName on BankAccount {
  String get displayName => name == "__undefined_account_name__" ? I18n.translate("unassignedAccount") : name;
}
