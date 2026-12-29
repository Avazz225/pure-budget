import 'dart:convert';
import 'dart:io';

import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/services/transfers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class CsvExportService {
  static final _logger = Logger();

  /// Exports all expenses in the given [interval] (or all time if null)
  /// as a UTF-8 CSV file and opens the system share sheet.
  ///
  /// Columns: Date, Amount, Currency, Description, Category, Account and an x
  /// for transfers and settlements that must not be added up with the others.
  static Future<void> exportExpenses({
    PBInterval? interval,
    String currency = '€',
    String filterBudget = '*',
  }) async {
    final csv = await buildCsv(interval: interval, currency: currency, filterBudget: filterBudget);

    // Write temp file. The byte order mark makes spreadsheets read it as UTF-8.
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/pure_budget_expenses.csv');
    await file.writeAsString('\uFEFF$csv', encoding: utf8);
    _logger.info("CSV written to ${file.path}", tag: "csvExport");

    // Share
    await SharePlus.instance.share(ShareParams(
      files: [XFile(file.path, mimeType: 'text/csv')],
      subject: I18n.translate('exportData'),
    ));
  }

  /// The CSV content, for one account unless [filterBudget] is '*'.
  static Future<String> buildCsv({
    PBInterval? interval,
    String currency = '€',
    String filterBudget = '*',
  }) async {
    final db = DatabaseHelper();
    final filters = {
      if (interval != null) 'date >= ?': formatForSqlite(interval.start),
      if (interval != null) 'date < ?': formatForSqlite(interval.end),
      if (filterBudget != '*') 'accountId = ?': int.parse(filterBudget),
    };

    // Fetch raw data
    final expenses = await (await db.database).query(
      'expenses',
      columns: ['*', '${isRepeated(filterBudget == '*' ? null : {int.parse(filterBudget)})} AS repeated'],
      where: filters.isEmpty ? null : filters.keys.join(' AND '),
      whereArgs: filters.isEmpty ? null : filters.values.toList(),
      orderBy: 'date DESC',
    );

    final categories = await db.genericSelect('categories') as List;
    final accounts = await db.genericSelect('bankaccounts') as List;

    final categoryById = {
      for (final c in categories)
        c['id'] as int: c['name'] as String,
    };
    final accountById = {
      for (final a in accounts)
        a['id'] as int: a['name'] as String,
    };

    // Build CSV
    final buffer = StringBuffer();

    // Header — use I18n keys so the column names are translated
    buffer.writeln(_csvRow([
      I18n.translate('date'),
      I18n.translate('moneyAmount'),
      currency,
      I18n.translate('description'),
      I18n.translate('categories'),
      I18n.translate('bankaccount'),
      I18n.translate('notCounted'),
    ]));

    for (final row in expenses) {
      final catId = row['categoryId'] as int;
      final accId = row['accountId'] as int;
      final rawCat = categoryById[catId] ?? '';
      final catName = rawCat == '__undefined_category_name__'
          ? I18n.translate('unassigned')
          : rawCat;
      final accName = accountById[accId] ?? '';

      buffer.writeln(_csvRow([
        (row['date'] as String).substring(0, 10), // YYYY-MM-DD
        (row['amount'] as num).toStringAsFixed(2),
        currency,
        row['description'] as String? ?? '',
        catName,
        accName,
        row['repeated'] == 1 ? 'x' : '',
      ]));
    }

    return buffer.toString();
  }

  /// Wraps each cell for CSV: escapes double-quotes, quotes fields that
  /// contain a comma, newline, or double-quote.
  static String _csvRow(List<String> cells) {
    return cells.map((cell) {
      final escaped = cell.replaceAll('"', '""');
      if (escaped.contains(',') || escaped.contains('\n') || escaped.contains('"')) {
        return '"$escaped"';
      }
      return escaped;
    }).join(',');
  }
}
