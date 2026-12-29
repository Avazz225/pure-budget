import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_mobile/mobile_in_app_purchase.dart';
import 'package:jne_household_app/services/desktop_pro_upgrade_manager.dart';
import 'package:provider/provider.dart';

/// "1. Januar" in the app language.
String planDate(DateTime date, {bool short = false}) =>
  (short ? DateFormat.MMMd(I18n.getLocaleString()) : DateFormat.MMMMd(I18n.getLocaleString())).format(date);

/// Icon, name, details and an amount. With large text the amount moves below
/// the name.
class PlanRow extends StatelessWidget {
  final Widget leading;
  final String title;
  final List<Widget> details;
  final String amount;
  final Widget? handle;
  final VoidCallback? onTap;
  final bool danger;

  const PlanRow({super.key, required this.leading, required this.title, required this.amount, this.details = const [], this.handle, this.onTap, this.danger = false});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final stacked = MediaQuery.textScalerOf(context).scale(16) > 21;
    final value = Text(amount, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: tabular, color: danger ? c.danger : c.ink));
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(14, 12, handle == null ? 16 : 4, 12),
        child: Row(
          spacing: 12,
          children: [
            leading,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                  if (stacked) value,
                  ...details,
                ],
              ),
            ),
            if (!stacked) value,
            ?handle,
          ],
        ),
      ),
    );
  }
}

/// Secondary line of a [PlanRow].
class PlanDetail extends StatelessWidget {
  final String text;
  final IconData? icon;

  const PlanDetail(this.text, {super.key, this.icon});

  @override
  Widget build(BuildContext context) {
    final line = Text(text, style: TextStyle(fontSize: 13, color: context.pb.mute, fontFeatures: tabular));
    if (icon == null) return line;
    return Row(spacing: 4, children: [Icon(icon, size: 16, color: context.pb.mute), Flexible(child: line)]);
  }
}

/// Adds something, or offers Pro when the free limit is reached.
class PlanAddButton extends StatelessWidget {
  final String label;
  final bool allowed;
  final String limitText;
  final VoidCallback onPressed;

  const PlanAddButton({super.key, required this.label, required this.allowed, required this.limitText, required this.onPressed});

  @override
  Widget build(BuildContext context) => allowed
    ? FilledButton.tonalIcon(onPressed: onPressed, icon: const Icon(Icons.add_rounded, size: 20), label: Text(label, textAlign: TextAlign.center))
    : ProHint(limitText);
}

/// Says what Pro adds and opens the purchase.
class ProHint extends StatelessWidget {
  final String text;

  const ProHint(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    return Material(
      color: c.soft,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          if (Platform.isAndroid || Platform.isIOS) {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InAppPurchaseScreen()));
          } else {
            final state = context.read<BudgetState>();
            ProUpgradeManager().ensureProUpgrade(isProLocally: state.settings.isDesktopPro, budgetState: state);
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            spacing: 12,
            children: [
              Icon(Icons.lock_open_rounded, color: c.onSoft),
              Expanded(child: Text(text, style: TextStyle(fontSize: 14, color: c.onSoft))),
              Icon(Icons.chevron_right_rounded, color: c.onSoft),
            ],
          ),
        ),
      ),
    );
  }
}

/// Delete, cancel and save at the bottom of a sheet.
class SheetActions extends StatelessWidget {
  final VoidCallback? onDelete;
  final VoidCallback? onSave;

  const SheetActions({super.key, this.onDelete, required this.onSave});

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 20, 12),
      child: SizedBox(
        width: double.infinity,
        child: OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 8,
          children: [
            if (onDelete != null)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: context.pb.danger),
                onPressed: onDelete,
                child: Text(I18n.translate("delete")),
              ),
            TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(I18n.translate("cancel"))),
            FilledButton(onPressed: onSave, child: Text(I18n.translate("save"))),
          ],
        ),
      ),
    ),
  );
}
