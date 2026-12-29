import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/services/report_issue.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';

/// Returns subject and text of the mail. On desktops the dialog itself shows
/// them to copy; the result then has another length, as it has after canceling.
Future<List<String>> showReportIssueDialog(BuildContext context, BudgetState state) async =>
  await showDialog<List<String>>(context: context, builder: (_) => _ReportIssueDialog(state)) ?? [""];

class _ReportIssueDialog extends StatefulWidget {
  final BudgetState state;

  const _ReportIssueDialog(this.state);

  @override
  State<_ReportIssueDialog> createState() => _ReportIssueDialogState();
}

class _ReportIssueDialogState extends State<_ReportIssueDialog> {
  final _controller = TextEditingController();

  /// Subject and text, set once the user can copy them.
  List<String>? _mail;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _send() {
    final mail = reportIssueMailData(widget.state, _controller.text);
    if (Platform.isAndroid || Platform.isIOS) {
      Navigator.of(context).pop(mail);
    } else {
      setState(() => _mail = mail);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mail = _mail;
    return AdaptiveAlertDialog(
      title: Text(I18n.translate("report")),
      content: SizedBox(
        width: 420,
        child: mail == null
          ? TextField(
              controller: _controller,
              minLines: 3,
              maxLines: 12,
              decoration: InputDecoration(hintText: I18n.translate("reportDesc"), hintMaxLines: 3),
            )
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Text(I18n.translate("reportHelp")),
                  _CopyBox(label: I18n.translate("recipient"), value: reportEmail),
                  _CopyBox(label: I18n.translate("subject"), value: mail[0]),
                  _CopyBox(label: I18n.translate("body"), value: mail[1]),
                ],
              ),
            ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(I18n.translate(mail == null ? "cancel" : "close"))),
        if (mail == null) FilledButton(onPressed: _send, child: Text(I18n.translate("reportSend"))),
      ],
    );
  }
}

class _CopyBox extends StatelessWidget {
  final String label;
  final String value;

  const _CopyBox({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Material(
    color: context.pb.bg,
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      title: Text(label, style: TextStyle(fontSize: 14, color: context.pb.mute)),
      subtitle: Text(value, style: TextStyle(fontSize: 14, color: context.pb.ink)),
      trailing: const Icon(Icons.copy_rounded, size: 20),
      onTap: () {
        Clipboard.setData(ClipboardData(text: value));
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("$label ${I18n.translate("copied")}")));
      },
    ),
  );
}
