import 'package:flutter/material.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:jne_household_app/widgets_shared/loading_animation.dart';

Future<Map<String, dynamic>> showCustomDeviceNameDialog({
  required BuildContext context,
  required BudgetState budgetState,
  required uuid,
  required Map<String, dynamic> metadata
}) async {
  final result = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _DeviceNameDialog(state: budgetState, uuid: uuid, metadata: metadata),
  );
  return result ?? metadata;
}

class _DeviceNameDialog extends StatefulWidget {
  final BudgetState state;
  final dynamic uuid;
  final Map<String, dynamic> metadata;

  const _DeviceNameDialog({required this.state, required this.uuid, required this.metadata});

  @override
  State<_DeviceNameDialog> createState() => _DeviceNameDialogState();
}

class _DeviceNameDialogState extends State<_DeviceNameDialog> {
  late final _name = TextEditingController(text: widget.metadata['customname'] ?? "");
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    final updated = {...widget.metadata, 'customname': _name.text.trim()};
    final saved = await widget.state.updateRemoteDeviceMetadata(widget.uuid, updated);
    if (!mounted) return;
    if (saved) {
      navigator.pop(updated);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AdaptiveAlertDialog(
    title: Text(I18n.translate("editCustomName")),
    content: TextField(
      controller: _name,
      autofocus: true,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _save(),
      decoration: InputDecoration(labelText: I18n.translate("customName")),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(I18n.translate("cancel"))),
      FilledButton(
        onPressed: _save,
        child: _saving ? loadingAnimation(Theme.of(context).colorScheme.onPrimary) : Text(I18n.translate("save")),
      ),
    ],
  );
}
