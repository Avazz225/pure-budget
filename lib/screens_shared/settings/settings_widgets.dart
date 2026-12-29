import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/helper/default_values.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:provider/provider.dart';

/// One settings screen: a title and groups below each other.
class SettingsPage extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const SettingsPage({super.key, required this.title, required this.children});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 8, bottom: 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: children),
          ),
        ),
      ),
    ),
  );
}

/// Rows in a card, separated by lines.
class SettingsGroup extends StatelessWidget {
  final List<Widget> children;

  const SettingsGroup({super.key, required this.children});

  @override
  Widget build(BuildContext context) => PBCard(
    child: Column(
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index > 0) const Divider(indent: 16, endIndent: 16),
          child,
        ],
      ],
    ),
  );
}

class SettingsRow extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? subtitle;

  /// Shown at the end of the row, a chevron unless given.
  final Widget? trailing;
  final bool selected;
  final VoidCallback? onTap;

  const SettingsRow({super.key, this.icon, required this.title, this.subtitle, this.trailing, this.selected = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    return ListTile(
      minTileHeight: 52,
      selected: selected,
      selectedTileColor: c.soft,
      selectedColor: c.onSoft,
      leading: icon == null ? null : Icon(icon, color: selected ? c.onSoft : c.accent),
      title: Text(title, style: TextStyle(fontSize: 16, fontWeight: selected ? FontWeight.w600 : FontWeight.w400)),
      subtitle: subtitle == null ? null : Text(subtitle!, style: TextStyle(fontSize: 14, color: c.mute)),
      trailing: trailing ?? (onTap == null ? null : const Icon(Icons.chevron_right_rounded)),
      onTap: onTap,
    );
  }
}

class SettingsSwitch extends StatelessWidget {
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  const SettingsSwitch({super.key, required this.title, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => SwitchListTile.adaptive(
    title: Text(title, style: const TextStyle(fontSize: 16)),
    value: value,
    onChanged: onChanged,
  );
}

/// Lets the user pick one of [items], null when nothing was picked.
Future<T?> showChoice<T>(BuildContext context, {required String title, required Map<T, String> items, T? value}) => showPBSheet<T>(
  context,
  (context) => SafeArea(
    top: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
          child: Semantics(header: true, child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final item in items.entries)
                ListTile(
                  title: Text(item.value),
                  selected: item.key == value,
                  selectedColor: context.pb.accent,
                  trailing: item.key == value ? const Icon(Icons.check_rounded) : null,
                  onTap: () => Navigator.of(context).pop(item.key),
                ),
            ],
          ),
        ),
      ],
    ),
  ),
);

/// Any text can be a currency, the usual ones are one tap away.
class CurrencyDialog extends StatefulWidget {
  const CurrencyDialog({super.key});

  static Future<void> show(BuildContext context) => showDialog(context: context, builder: (_) => const CurrencyDialog());

  @override
  State<CurrencyDialog> createState() => _CurrencyDialogState();
}

class _CurrencyDialogState extends State<CurrencyDialog> {
  late final BudgetState _budgetState = Provider.of<BudgetState>(context, listen: false);
  late final _controller = TextEditingController(text: _budgetState.settings.currency);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final currency = _controller.text.trim();
    if (currency.isEmpty) return;
    final navigator = Navigator.of(context);
    await _budgetState.updateCurrency(currency);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) => AdaptiveAlertDialog(
    title: Text(I18n.translate("editCurrency")),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          CurrencyChips(value: _controller.text, onSelected: (currency) => setState(() => _controller.text = currency)),
          TextField(
            controller: _controller,
            decoration: InputDecoration(labelText: I18n.translate("currency")),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _save(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(I18n.translate("cancel"))),
      FilledButton(onPressed: _controller.text.trim().isEmpty ? null : _save, child: Text(I18n.translate("save"))),
    ],
  );
}

class CurrencyChips extends StatelessWidget {
  final String value;
  final ValueChanged<String> onSelected;

  const CurrencyChips({super.key, required this.value, required this.onSelected});

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final currency in defaultCurrencies)
        PBChip(label: currency, selected: currency == value, onTap: () => onSelected(currency)),
    ],
  );
}

class PBChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  const PBChip({super.key, required this.label, required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: onTap == null ? null : (_) => onTap!(),
      backgroundColor: c.bg,
      selectedColor: c.soft,
      disabledColor: c.bg,
      labelStyle: TextStyle(fontSize: 15, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: onTap == null ? c.mute : selected ? c.onSoft : c.ink),
      side: BorderSide(color: selected ? c.accent : c.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
  }
}
