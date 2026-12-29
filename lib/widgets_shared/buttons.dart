import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';

Widget glassButton(BuildContext context, VoidCallback onPressed, {String? label, IconData? icon, Widget? customWidget}) => ClipRRect(
  borderRadius: BorderRadius.circular(22),
  child: BackdropFilter(
    filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
    child: _pill(context, onPressed, context.pb.surface.withValues(alpha: .5), label, icon, customWidget),
  ),
);

Widget flatButton(BuildContext context, VoidCallback onPressed, {String? label, IconData? icon, Widget? customWidget}) =>
  _pill(context, onPressed, Colors.transparent, label, icon, customWidget);

Widget _pill(BuildContext context, VoidCallback onPressed, Color color, String? label, IconData? icon, Widget? customWidget) => Material(
  color: color,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: context.pb.line)),
  clipBehavior: Clip.antiAlias,
  child: InkWell(
    onTap: onPressed,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 8,
          children: [
            if (icon != null) Icon(icon, size: 20, color: context.pb.ink),
            ?customWidget,
            if (label != null) Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    ),
  ),
);
