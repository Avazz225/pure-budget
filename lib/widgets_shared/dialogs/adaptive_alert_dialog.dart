import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:provider/provider.dart';

/// The dialog of the app, solid or translucent as set in the appearance.
class AdaptiveAlertDialog extends StatelessWidget {
  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;

  const AdaptiveAlertDialog({
    super.key,
    this.title,
    this.content,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final solid = Provider.of<DesignState>(context).dialogSolidBackground;
    final dialog = AlertDialog(
      backgroundColor: solid ? null : context.pb.surface.withValues(alpha: .8),
      title: title,
      content: content,
      actions: actions,
    );
    return solid ? dialog : BackdropFilter(filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: dialog);
  }
}
