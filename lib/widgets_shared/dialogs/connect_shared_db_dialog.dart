import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/screens_mobile/mobie_scanner_ios.dart';
import 'package:jne_household_app/shared_database/encryption_handler.dart';
import 'package:jne_household_app/shared_database/shared_database.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:mobile_scanner/mobile_scanner.dart';


Future<void> connectSharedDbDialog(BuildContext context, BudgetState budgetState, selectedPath, sharedDbExists) async {
  await showDialog(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setState) {
          return AdaptiveAlertDialog(
            title: Text(I18n.translate("connectToSharedDb")),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    I18n.translate(sharedDbExists ? "sharedDbAlreadyExists" : "newSharedDb")
                  ),
                  const SizedBox(height: 16,),
                  FilledButton(
                    onPressed: () async {
                      final navigator = Navigator.of(context);
                      if (sharedDbExists) {
                        if (!(await keyDialog(context, budgetState, selectedPath))) {
                          navigator.pop();
                          return;
                        }
                      }
                      bool result = await budgetState.updateSharedDbUrl(selectedPath ?? "none");

                      if (!result && context.mounted) {
                        await showDialog(context: context, builder: (context) {
                          return AdaptiveAlertDialog(
                            title: Text(I18n.translate("sDbConnectionFail")),
                            content: Text(I18n.translate("sDbConnectionFailedInfo")),
                          );
                        });
                      }
                      navigator.pop();
                    },
                    child: Text(I18n.translate("connect"))
                  )
                ],
              )
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(I18n.translate("cancel")),
              ),
            ],
          );
        },
      );
    }
  );
}

/// Asks for the key of the shared database at [remotePath]. A new key is only
/// stored after it has been checked against the file, so the current one can
/// never be replaced by a typo or a wrong QR code.
Future<bool> keyDialog(BuildContext context, BudgetState budgetState, String remotePath) async {
  String keyInput = '';
  bool qrScanActive = false;
  bool checking = false;
  String? errorText;
  TextEditingController controller = TextEditingController();

  String formatInput(String input) {
    // Entferne alle bestehenden Leerzeichen
    final cleaned = input.replaceAll(' ', '');
    final buffer = StringBuffer();

    for (int i = 0; i < cleaned.length; i++) {
      if (i > 0 && i % 4 == 0) buffer.write(' ');
      buffer.write(cleaned[i]);
    }
    return buffer.toString();
  }

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setState) {
          Future<void> submit(String input) async {
            if (checking) return;
            setState(() {
              checking = true;
              errorText = null;
            });
            KeyCheck result;
            try {
              // Without input the stored key is used, if there is one.
              String candidate = input.trim();
              if (candidate.isEmpty) candidate = await EncryptionHelper.loadKey();
              if (candidate.isEmpty) candidate = await EncryptionHelper.loadPendingKey();
              final key = EncryptionHelper.normalizeKey(candidate);
              result = key == null
                  ? KeyCheck.wrongKey
                  : await budgetState.sharedDb.verifyKey(remotePath, key);
              if (result == KeyCheck.valid) await EncryptionHelper.saveKey(key!);
            } catch (_) {
              // Secure storage not available. No details: they could contain the key.
              result = KeyCheck.unreachable;
            }
            if (!context.mounted) return;
            if (result == KeyCheck.valid) {
              Navigator.of(context).pop(true);
              return;
            }
            setState(() {
              checking = false;
              qrScanActive = false;
              errorText = I18n.translate(result == KeyCheck.wrongKey ? "sDbWrongKey" : "sDbConnectionFail");
            });
          }

          return AdaptiveAlertDialog(
            title: Text(I18n.translate("keyInputInfo")),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(I18n.translate("onlyIfNew")),
                  const SizedBox(height: 16,),
                  if (qrScanActive)
                    SizedBox(
                      height: 250,
                      child: MobileScanner(
                        // Called for every camera frame; submit() takes the first one.
                        onDetect: (capture) {
                          final code = capture.barcodes.firstOrNull?.displayValue;
                          if (code != null && code.isNotEmpty) submit(code);
                        },
                      ),
                    ),
                  if (!qrScanActive)
                    Column(
                      children: [
                        TextField(
                          controller: controller,
                          style: const TextStyle(
                            fontSize: 16,
                            height: 1.5,
                            fontFamily: 'RobotoMono',
                          ),
                          onChanged: (value) {
                            final rawValue = value.replaceAll(' ', '');
                            final formattedValue = formatInput(rawValue);

                            // Verhindert Cursor-Springen
                            final oldSelection = controller.selection.baseOffset;
                            int offset = (oldSelection == formattedValue.length - 1) ? formattedValue.length.clamp(0, formattedValue.length) : oldSelection;
                            controller.value = TextEditingValue(
                              text: formattedValue,
                              selection: TextSelection.collapsed(
                                  offset: offset),
                            );

                            setState(() {
                              keyInput = rawValue;
                            });
                          },
                          decoration: InputDecoration(
                            labelText: I18n.translate("keyInput"),
                            errorText: errorText,
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (Platform.isAndroid || Platform.isIOS || kDebugMode)
                        ElevatedButton.icon(
                          onPressed: () {
                            if(Platform.isAndroid) {
                              setState(() {
                                qrScanActive = true;
                              });
                            } else {
                              Navigator.of(context).push(MaterialPageRoute(
                                builder: (scannerContext) {
                                  bool handled = false;
                                  return ScannerPage(onCodeScanned: (code) {
                                    if (handled) return;
                                    handled = true;
                                    Navigator.of(scannerContext).pop();
                                    submit(code);
                                  });
                                },
                              ));
                            }

                          },
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                          label: Text(I18n.translate("scanQrCode")),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop(false);
                },
                child: Text(I18n.translate("cancel")),
              ),
              FilledButton(
                onPressed: checking ? null : () => submit(keyInput),
                child: Text(I18n.translate("continue")),
              ),
            ],
          );
        },
      );
    },
  );
  return confirmed ?? false;
}
