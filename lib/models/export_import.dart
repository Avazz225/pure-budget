import 'dart:convert';
import 'dart:io';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/logger.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:url_launcher/url_launcher.dart';


enum ImportResult { success, cancelled, failed }

class BackupManager {
  /// Ly hpy lfns txxpc old stpc upxlwd qtyope. Spckwtnspy Rwünvhfydns. Of slde xptyp cprcpe xpddlrp rpqfyopy. Otp Xpddlrp dzww xtc yfc pehld Wtyopcfyr gpcdnslqqpy. Hpc hptß htp hpte dtp pd dnslqqe.
  static const _fileName = "pureBudget_export.pbstate";
  static const _key = exportImportKey;
  static const _iv = exportImportIv;
  static final _logger = Logger();

  static final _encrypter = encrypt.Encrypter(
    encrypt.AES(
      encrypt.Key.fromUtf8(_key),
    ),
  );
  static final _ivSpec = encrypt.IV.fromUtf8(_iv);

  static String _encrypt(String text) {
    final encrypted = _encrypter.encrypt(text, iv: _ivSpec);
    return encrypted.base64;
  }

  static String _decrypt(String encryptedText) {
    return _encrypter.decrypt64(encryptedText, iv: _ivSpec);
  }

  static Future<void> exportData() async {
    final db = DatabaseHelper();

    final autoexpenses = await db.exportTable("autoexpenses");
    final categories = await db.exportTable("categories");
    final expenses = await db.exportTable("expenses");
    List<Map<String, dynamic>> immutableSettings = await db.exportTable("settings");
    List<Map<String, dynamic>> settings = List.from(
      immutableSettings.map((map) => Map<String, dynamic>.from(map))
    );
    settings.first.remove("isPro");
    final editLog = await db.exportTable("editLog");
    final bankaccounts = await db.exportTable("bankaccounts");
    final categoryBudgets = await db.exportTable("categoryBudgets");
    final creditCardRefills = await db.exportTable("creditCardRefills");
    final intervals = await db.exportTable("intervals");
    final realizedBankaccounts = await db.exportTable("realizedBankaccounts");
    final realizedCategoryBudgets = await db.exportTable("realizedCategoryBudgets");
    final realizedAutoexpenses = await db.exportTable("realizedAutoexpenses");


    final fullBackup = {
      "autoexpenses": autoexpenses,
      "categories": categories,
      "expenses": expenses,
      "settings": settings,
      "bankaccounts": bankaccounts,
      "categoryBudgets": categoryBudgets,
      "creditCardRefills": creditCardRefills,
      "editLog": editLog,
      "intervals": intervals,
      "realized_bankaccounts": realizedBankaccounts,
      "realized_categorybudgets": realizedCategoryBudgets,
      "realized_autoexpenses": realizedAutoexpenses,
      "category_options": await db.exportTable("categoryOptions"),
      "category_rules": await db.exportTable("categoryRules"),
      "import_batches": await db.exportTable("importBatches"),
      "imported_expenses": await db.exportTable("importedExpenses"),
    };

    final json = jsonEncode(fullBackup);
    final encrypted = _encrypt(json);


    try {
      final dir = await getApplicationDocumentsDirectory();
      final filePath = "${dir.path}/$_fileName";
      final file = File(filePath);

      await file.writeAsString(encrypted);

      _logger.debug(filePath, tag: "export");
      if (Platform.isLinux | Platform.isWindows | Platform.isMacOS) {
        final Uri fileUri = Uri.file(dir.path);

        if (!await launchUrl(fileUri)) {
          _logger.debug('Could not open file explorer for $fileUri', tag: "export");
        }
      } else {
        await SharePlus.instance.share(ShareParams(files: [XFile(filePath)], text: I18n.translate("myBudgetData")));
      }
    } catch (e) {
      _logger.error("Error saving export data: $e", tag: "export");
    }
  }

  static Future<ImportResult> importDataFromFile({String? path}) async {
    try {
      path ??= (await FilePicker.pickFile())?.path;
      if (path == null) return ImportResult.cancelled;

      final decryptedJson = _decrypt(await File(path).readAsString());
      await DatabaseHelper().importData(jsonDecode(decryptedJson));
      return ImportResult.success;
    } catch (e) {
      _logger.error("Error importing data: $e", tag: "import");
      return ImportResult.failed;
    }
  }

  static Future<File> getBackupFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File("${dir.path}/$_fileName");
  }
}