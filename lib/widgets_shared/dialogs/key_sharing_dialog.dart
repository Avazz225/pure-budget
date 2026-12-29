import 'package:flutter/material.dart';
import 'package:jne_household_app/helper/btn_styles.dart';
import 'package:jne_household_app/helper/app_lock.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:qr_flutter/qr_flutter.dart';


class KeySharingDialog extends StatefulWidget {
  final String encryptionKey;

  const KeySharingDialog({required this.encryptionKey, super.key});

  @override
  State<KeySharingDialog> createState() => _KeySharingDialogState();
}

class _KeySharingDialogState extends State<KeySharingDialog> {
  bool _isAuthenticated = false;
  bool _qr = true;

  @override
  void initState() {
    super.initState();
    _authenticate();
  }

  Future<void> _authenticate() async {
    final unlocked = await confirmIdentity();
    if (!mounted) return;
    if (unlocked) {
      setState(() => _isAuthenticated = true);
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isAuthenticated) {
      return AdaptiveAlertDialog(
        title: Text(I18n.translate("authRequired")),
        content: Text(I18n.translate("authText")),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(I18n.translate("cancel")),
          ),
        ],
      );
    }

    // key to base64
    final encodedKey = widget.encryptionKey;

    return AdaptiveAlertDialog(
      title: Text(I18n.translate("encryptKey")),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.max,
          children: [
            ElevatedButton(
              onPressed: () => setState(() {
                _qr = !_qr;
              }), 
              style: btnNeutralStyle,
              child: Text(I18n.translate(_qr ? "showText" : "showQr"))
            ),
            const SizedBox(height: 16,),
            if (_qr)
            SizedBox(
              width: 200,
              height: 200,
              child: QrImageView(
                backgroundColor: Colors.white,
                data: encodedKey,
                version: QrVersions.auto,
              ),
            ),
            if (!_qr)
            SizedBox(
              width: 200,
              child: Text(
                formatInBlocks(encodedKey, 4, 12),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.5,
                  fontFamily: 'RobotoMono',
                ),
              )
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(I18n.translate("close")),
        ),
      ],
    );
  }
}

String formatInBlocks(String text, int blockSize, int lineBreakInterval) {
  final buffer = StringBuffer();
  for (int i = 0; i < text.length; i++) {
    if (i > 0) {
      if (i % lineBreakInterval == 0) {
        buffer.write('\n');
      } else if (i % blockSize == 0) {
        buffer.write(' ');
      }
    }
    buffer.write(text[i]);
  }
  return buffer.toString();
}