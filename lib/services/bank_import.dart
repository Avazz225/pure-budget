import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_rule.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/services/expense_search.dart';
import 'package:jne_household_app/services/statistics_repository.dart' show daysBetween;
import 'package:jne_household_app/services/transfers.dart';

// ── Reading the file ─────────────────────────────────────────────────────────

/// Banks write UTF-8, UTF-16 or Windows-1252, mostly without saying which.
String decodeBankFile(Uint8List bytes) {
  String utf16(int start, Endian endian) {
    final data = ByteData.sublistView(bytes);
    return String.fromCharCodes([for (int i = start; i + 1 < bytes.length; i += 2) data.getUint16(i, endian)]);
  }

  if (bytes.length >= 2) {
    if (bytes[0] == 0xFF && bytes[1] == 0xFE) return utf16(2, Endian.little);
    if (bytes[0] == 0xFE && bytes[1] == 0xFF) return utf16(2, Endian.big);
    if (bytes[0] != 0 && bytes[1] == 0) return utf16(0, Endian.little);
    if (bytes[0] == 0 && bytes[1] != 0) return utf16(0, Endian.big);
  }
  try {
    final text = utf8.decode(bytes);
    return text.startsWith("\uFEFF") ? text.substring(1) : text;
  } on FormatException {
    // the range where Windows-1252 differs from Latin-1
    const high = "\u20AC\u0081\u201A\u0192\u201E\u2026\u2020\u2021\u02C6\u2030\u0160\u2039\u0152\u008D\u017D\u008F"
        "\u0090\u2018\u2019\u201C\u201D\u2022\u2013\u2014\u02DC\u2122\u0161\u203A\u0153\u009D\u017E\u0178";
    return String.fromCharCodes([for (final b in bytes) b >= 0x80 && b < 0xA0 ? high.codeUnitAt(b - 0x80) : b]);
  }
}

/// Splits [text] into rows of trimmed cells, empty lines are left out.
List<List<String>> splitCsv(String text, String delimiter, {int? maxRows, bool quotes = true}) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  bool quoted = false, atStart = true;

  void endCell() {
    row.add(cell.toString().trim());
    cell.clear();
    atStart = true;
  }
  void endRow() {
    endCell();
    if (row.any((c) => c.isNotEmpty)) rows.add(row);
    row = [];
  }

  for (int i = 0; i < text.length; i++) {
    final char = text[i];
    if (quoted) {
      if (char != '"') {
        cell.write(char);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (char == '"' && atStart && quotes) {
      quoted = true;
      atStart = false;
    } else if (char == delimiter) {
      endCell();
    } else if (char == "\n" || char == "\r") {
      endRow();
      if (maxRows != null && rows.length >= maxRows) return rows;
    } else {
      if (char != " ") atStart = false;
      cell.write(char);
    }
  }
  // a stray quote would swallow the rest of the file
  if (quoted && maxRows == null) return splitCsv(text, delimiter, quotes: false);
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

String detectDelimiter(String text) {
  String best = ";";
  int bestScore = 0;
  for (final delimiter in [";", ",", "\t", "|"]) {
    final counts = <int, int>{};
    for (final row in splitCsv(text, delimiter, maxRows: 100)) {
      counts[row.length] = (counts[row.length] ?? 0) + 1;
    }
    for (final entry in counts.entries) {
      final score = entry.value * (entry.key - 1);
      if (score > bestScore) (best, bestScore) = (delimiter, score);
    }
  }
  return best;
}

// ── Dates and amounts ────────────────────────────────────────────────────────

/// Reads dates like 2026-12-01, 20261201, 01.12.26 and 12/01/2026, a time
/// behind them is ignored. [monthFirst] decides about the last kind.
DateTime? parseBankDate(String text, {bool monthFirst = false}) {
  final iso = RegExp(r"^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?!\d)").firstMatch(text) ?? RegExp(r"^(\d{4})(\d{2})(\d{2})$").firstMatch(text);
  int year, month, day;
  if (iso != null) {
    (year, month, day) = (int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
  } else {
    final match = RegExp(r"^(\d{1,2})([./-])(\d{1,2})[./-](\d{4}|\d{2})(?!\d)").firstMatch(text);
    if (match == null) return null;
    final first = int.parse(match[1]!), second = int.parse(match[3]!);
    // dots are always written day first
    (day, month) = monthFirst && match[2] != "." ? (second, first) : (first, second);
    year = int.parse(match[4]!);
    if (year < 100) year += year < 70 ? 2000 : 1900;
  }
  final date = DateTime(year, month, day);
  return date.year == year && date.month == month && date.day == day && year >= 1970 && year < 2100 ? date : null;
}

/// The decimal separator of a column, seen by the digits behind the last one.
String detectDecimal(Iterable<String> amounts) {
  int comma = 0, point = 0;
  for (final amount in amounts) {
    final match = RegExp(r"([.,])\d{1,2}(?!\d)[^\d]*$").firstMatch(amount);
    if (match != null) match[1] == "," ? comma++ : point++;
  }
  return point > comma ? "." : ",";
}

/// Reads an amount with its sign, also "12,50-", "(12.50)", "12,50 S" (debit)
/// and "1.234,50 EUR". Null if [text] is none.
double? parseBankAmount(String text, {String decimal = ","}) {
  final match = RegExp("^\\(?([-+\u2212\u2013]?)([^\\d-]{0,4}?)([-\u2212]?)(\\d[\\d.,'\u2019 \u00A0\u202F]*)([-+]?)\\)?\\s*([^\\d]{0,5})\$").firstMatch(text.trim());
  if (match == null) return null;
  final negative = RegExp("[-\u2212\u2013]").hasMatch("${match[1]}${match[3]}${match[5]}") || text.trim().startsWith("(") || match[6]!.trim().toUpperCase() == "S";
  final other = decimal == "," ? "." : ",";
  final digits = match[4]!.replaceAll(RegExp("['\u2019 \u00A0\u202F]"), "").replaceAll(other, "").replaceAll(decimal, ".");
  final value = double.tryParse(digits);
  return value == null ? null : negative ? -value : value;
}

// ── Columns ──────────────────────────────────────────────────────────────────

/// Which column holds what, null where the file has none.
class ColumnMapping {
  int? date;
  int? payee;
  int? purpose;
  int? amount;

  /// Separate columns for money out and in, used instead of [amount].
  int? debit;
  int? credit;

  /// Column that says S/H, Soll/Haben or debit/credit.
  int? direction;
  bool monthFirst;

  /// Credit cards often list expenses without a minus.
  bool positiveIsExpense;

  ColumnMapping({this.date, this.payee, this.purpose, this.amount, this.debit, this.credit, this.direction, this.monthFirst = false, this.positiveIsExpense = false});

  bool get complete => date != null && (amount != null || debit != null);

  ColumnMapping copy() => ColumnMapping(date: date, payee: payee, purpose: purpose, amount: amount, debit: debit, credit: credit, direction: direction, monthFirst: monthFirst, positiveIsExpense: positiveIsExpense);
}

/// Column titles per meaning, the best one first.
const _titles = {
  "date": ["buchungstag", "buchungsdatum", "buchung", "booking date", "transaction date", "completed date", "belegdatum", "kaufdatum", "umsatzdatum", "rechnungsdatum", "datum", "date", "wertstellung", "valuta", "fecha", "data", "tarih", "дата", "日付", "取引日", "날짜", "日期"],
  "amount": ["betrag", "umsatz", "umsatzbetrag", "buchungsbetrag", "amount", "importe", "montant", "importo", "valor", "kwota", "сумма", "tutar", "bedrag", "金額", "금액", "金额"],
  "debit": ["soll", "belastung", "belastungen", "ausgang", "ausgabe", "ausgaben", "debit", "paid out", "money out", "withdrawal", "withdrawals", "débit", "cargo", "addebito"],
  "credit": ["haben", "gutschrift", "gutschriften", "eingang", "einnahme", "einnahmen", "credit", "paid in", "money in", "deposit", "deposits", "crédit", "abono", "accredito"],
  "direction": ["soll haben", "soll haben kennzeichen", "s h", "sh", "debit credit", "credit debit", "debit credit indicator", "credit debit indicator", "dc", "kennzeichen"],
  "payee": ["beguenstigter zahlungspflichtiger", "begünstigter zahlungspflichtiger", "auftraggeber empfänger", "begünstigter auftraggeber", "auftraggeber begünstigter", "zahlungsempfänger in", "zahlungsempfänger", "name zahlungsbeteiligter", "empfänger", "empfaenger", "begünstigter", "beguenstigter", "partner name", "payee", "merchant", "counterparty", "händler", "beneficiary", "beneficiario", "bénéficiaire", "beneficjent", "name"],
  "purpose": ["verwendungszweck", "payment reference", "buchungsdetails", "buchungstext", "zweck", "betreff", "text", "reference", "description", "beschreibung", "details", "vorgang", "umsatzbeschreibung", "memo", "notiz", "concepto", "libellé", "descrizione", "descrição", "tytuł", "opis", "описание", "açıklama", "摘要", "내용"],
};

String _plainTitle(String title) => title.toLowerCase().replaceAll(RegExp(r"[^\p{L}\p{N}]+", unicode: true), " ").trim();

int? _findTitle(List<String> titles, String role, {bool Function(int column)? fits, Set<int> taken = const {}}) {
  bool usable(int i) => titles[i].isNotEmpty && !taken.contains(i) && (fits == null || fits(i));
  for (final word in _titles[role]!) {
    for (int i = 0; i < titles.length; i++) {
      if (titles[i] == word && usable(i)) return i;
    }
  }
  if (role == "direction") return null;
  for (final word in _titles[role]!) {
    for (int i = 0; i < titles.length; i++) {
      if (" ${titles[i]} ".contains(" $word ") && usable(i)) return i;
    }
  }
  return null;
}

/// A file split into the titles of its columns and the lines below them.
class BankTable {
  final List<String> titles;
  final List<List<String>> rows;

  const BankTable(this.titles, this.rows);

  factory BankTable.read(String text) {
    // written by Excel to name the delimiter
    final hint = RegExp(r"^sep=(.)\r?\n").firstMatch(text);
    if (hint != null) text = text.substring(hint.end);
    final all = splitCsv(text, hint?[1] ?? detectDelimiter(text));

    // the title line follows some lines about the account and names a date and an amount
    for (int i = 0; i < min(40, all.length); i++) {
      final titles = all[i].map(_plainTitle).toList();
      if (all[i].any((c) => parseBankDate(c) != null) || _findTitle(titles, "date") == null) continue;
      if (_findTitle(titles, "amount") == null && _findTitle(titles, "debit") == null) continue;
      return BankTable(all[i], all.sublist(i + 1));
    }

    final start = max(0, all.indexWhere((row) => row.any((c) => parseBankDate(c) != null) && row.any((c) => _looksLikeAmount(c))));
    final width = all.skip(start).fold(0, (width, row) => max(width, row.length));
    return BankTable(List.filled(width, ""), all.sublist(min(start, all.length)));
  }

  String cell(List<String> row, int? column) => column == null || column >= row.length ? "" : row[column];

  static bool _looksLikeAmount(String text) => parseBankDate(text) == null && RegExp(r"\d[.,]\d{2}(?!\d)").hasMatch(text) && parseBankAmount(text) != null;

  ColumnMapping proposeMapping({bool monthFirst = false}) {
    final sample = rows.take(300).toList();
    // share of the filled cells for which [test] holds
    double share(int column, bool Function(String) test) {
      final cells = sample.map((row) => cell(row, column)).where((c) => c.isNotEmpty);
      return cells.isEmpty ? 0 : cells.where(test).length / cells.length;
    }
    // some of the lines may be balances or not booked yet
    bool isDate(int column) => share(column, (c) => parseBankDate(c) != null || parseBankDate(c, monthFirst: true) != null) > .3;
    bool isAmount(int column) => share(column, (c) => parseBankDate(c) == null && parseBankAmount(c) != null) > .3;

    final names = titles.map(_plainTitle).toList();
    final columns = List.generate(titles.length, (i) => i);
    final mapping = ColumnMapping();
    mapping.date = _findTitle(names, "date", fits: isDate) ?? columns.where(isDate).firstOrNull;
    mapping.direction = _findTitle(names, "direction", fits: (i) => !isAmount(i));

    int filled(int? column) => column == null ? 0 : sample.where((row) => cell(row, column).isNotEmpty).length;
    final debit = _findTitle(names, "debit", fits: isAmount);
    final credit = _findTitle(names, "credit", fits: isAmount, taken: {?debit});
    mapping.amount = _findTitle(names, "amount", fits: isAmount, taken: {?debit, ?credit});
    if (debit != null && filled(mapping.amount) < filled(debit) + filled(credit)) {
      mapping.amount = null;
      mapping.debit = debit;
      mapping.credit = credit;
    }
    if (!mapping.complete) {
      final amounts = columns.where((i) => i != mapping.date && share(i, _looksLikeAmount) > .6).toList();
      // the balance next to the amount rarely turns negative
      mapping.amount = amounts.where((i) => share(i, (c) => (parseBankAmount(c) ?? 0) < 0) > 0).firstOrNull ?? amounts.firstOrNull;
    }

    final taken = {?mapping.date, ?mapping.amount, ?mapping.debit, ?mapping.credit, ?mapping.direction};
    mapping.payee = _findTitle(names, "payee", taken: taken);
    mapping.purpose = _findTitle(names, "purpose", taken: {...taken, ?mapping.payee});
    if (mapping.payee == null && mapping.purpose == null) {
      double letters(int column) => sample.fold(0, (sum, row) => sum + RegExp(r"\p{L}", unicode: true).allMatches(cell(row, column)).length);
      final texts = columns.where((i) => !taken.contains(i) && letters(i) > 0).toList()..sort((a, b) => letters(b).compareTo(letters(a)));
      mapping.purpose = texts.firstOrNull;
    }

    if (mapping.date != null) {
      final dates = sample.map((row) => cell(row, mapping.date)).where((c) => c.isNotEmpty);
      final dayFirst = dates.where((c) => parseBankDate(c) != null).length;
      final monthFirstCount = dates.where((c) => parseBankDate(c, monthFirst: true) != null).length;
      mapping.monthFirst = dayFirst == monthFirstCount ? monthFirst : monthFirstCount > dayFirst;
    }
    if (mapping.amount != null && mapping.direction == null) {
      final amounts = sample.map((row) => cell(row, mapping.amount)).where((c) => c.isNotEmpty);
      final decimal = detectDecimal(amounts);
      final negative = amounts.where((c) => (parseBankAmount(c, decimal: decimal) ?? 0) < 0).length;
      mapping.positiveIsExpense = negative * 5 < amounts.length;
    }
    return mapping;
  }
}

// ── Bookings of the file ─────────────────────────────────────────────────────

enum SuggestedBy { rule, learned, none }

class BankRow {
  final DateTime date;
  final String description;

  /// As the app books it: expenses are positive, incoming money is negative.
  final double amount;

  /// Announced by the bank but not booked yet.
  final bool pending;

  int categoryId;
  SuggestedBy suggestedBy;

  /// Text of the booking this one probably repeats, null if it is new.
  String? duplicateOf;
  bool selected;

  BankRow({required this.date, required this.description, required this.amount, this.pending = false, this.categoryId = -1, this.suggestedBy = SuggestedBy.none, this.duplicateOf, this.selected = true});

  bool get income => amount < 0;

  /// Stays the same whenever the bank exports this booking again. The import
  /// stores it to recognize the booking later.
  String get fingerprint => fingerprintOf(date, amount, description);
}

String fingerprintOf(DateTime date, double amount, String description) =>
  "${formatForSqlite(date).substring(0, 10)}|${(amount * 100).round()}|${_normalize(description)}";

/// What the database already knows, everything as plain values so that it can be
/// sent to another isolate.
class KnownData {
  final List<({int id, DateTime date, double amount, String description, int categoryId, bool auto})> expenses;

  /// Stored fingerprint -> booking, of all earlier imports.
  final List<({int expenseId, String fingerprint})> imported;
  final List<CategoryRule> rules;

  /// Categories that manual bookings may use.
  final Set<int> bookable;

  /// Total of every credit card settlement the app has booked.
  final List<({DateTime date, double amount, String description})> settlements;

  const KnownData({this.settlements = const [], this.expenses = const [], this.imported = const [], this.rules = const [], this.bookable = const {}});

  static Future<KnownData> load(BudgetState state) async {
    final db = await DatabaseHelper().database;
    final expenses = await db.query("expenses", columns: ["id", "date", "amount", "description", "categoryId", "auto"]);
    final imported = await db.query("importedExpenses", columns: ["expenseId", "hash"]);
    final settlements = await db.rawQuery("SELECT date, description, SUM(amount) AS amount FROM expenses WHERE autoId = $settlementId GROUP BY accountId, date, description");
    return KnownData(
      settlements: [
        for (final s in settlements) (date: DateTime.parse(s["date"] as String), amount: (s["amount"] as num).toDouble(), description: s["description"] as String? ?? ""),
      ],
      expenses: [
        for (final e in expenses)
          (id: e["id"] as int, date: DateTime.parse(e["date"] as String), amount: (e["amount"] as num).toDouble(), description: e["description"] as String? ?? "", categoryId: e["categoryId"] as int? ?? -1, auto: dbBool(e["auto"])),
      ],
      imported: [for (final i in imported) (expenseId: i["expenseId"] as int, fingerprint: _splitStored(i["hash"] as String).$1)],
      rules: [for (final r in state.categoryRules) CategoryRule.fromMap(r.toMap())],
      bookable: state.bookableCategories.map((c) => c.categoryId).toSet(),
    );
  }
}

class BankAnalysis {
  final List<String> titles;

  /// First lines of the file, to recognize the columns by.
  final List<List<String>> sample;
  final ColumnMapping mapping;
  final List<BankRow> rows;

  /// Lines without a date and an amount, for example closing balances.
  final int unreadable;

  const BankAnalysis({required this.titles, required this.sample, required this.mapping, required this.rows, required this.unreadable});
}

/// Reads [bytes] with [mapping], or a proposed one. Runs in its own isolate, as
/// a file can hold many thousand lines.
Future<BankAnalysis> analyzeBankFile(Uint8List bytes, KnownData known, {ColumnMapping? mapping, bool monthFirst = false}) =>
  Isolate.run(() => analyzeBankFileSync(bytes, known, mapping: mapping, monthFirst: monthFirst));

BankAnalysis analyzeBankFileSync(Uint8List bytes, KnownData known, {ColumnMapping? mapping, bool monthFirst = false}) {
  final table = BankTable.read(decodeBankFile(bytes));
  mapping ??= table.proposeMapping(monthFirst: monthFirst);
  final rows = mapping.complete ? readRows(table, mapping) : <BankRow>[];
  suggestCategories(rows, known);
  markDuplicates(rows, known);
  for (final row in rows) {
    row.selected = !row.income && !row.pending && row.duplicateOf == null;
  }
  return BankAnalysis(titles: table.titles, sample: table.rows.take(3).toList(), mapping: mapping, rows: rows, unreadable: table.rows.length - rows.length);
}

const _pendingWords = {"vorgemerkt", "umsatz vorgemerkt", "pending", "declined", "abgelehnt", "reverted", "failed"};

List<BankRow> readRows(BankTable table, ColumnMapping mapping) {
  final amountColumns = [?mapping.amount, if (mapping.amount == null) ...[?mapping.debit, ?mapping.credit]];
  final decimal = detectDecimal([for (final row in table.rows) for (final column in amountColumns) table.cell(row, column)]);
  double? number(List<String> row, int? column) => parseBankAmount(table.cell(row, column), decimal: decimal);

  final result = <BankRow>[];
  for (final row in table.rows) {
    final date = parseBankDate(table.cell(row, mapping.date), monthFirst: mapping.monthFirst);
    if (date == null) continue;
    double? amount;
    if (mapping.amount != null) {
      amount = number(row, mapping.amount);
      if (amount != null && mapping.direction != null) {
        final word = table.cell(row, mapping.direction).toLowerCase();
        final credit = RegExp(r"^(h|haben|c|cr|crdt|credit|gutschrift|\+)").hasMatch(word);
        amount = credit ? -amount.abs() : amount.abs();
      } else if (amount != null && !mapping.positiveIsExpense) {
        amount = -amount;
      }
    } else {
      final debit = number(row, mapping.debit) ?? 0, credit = number(row, mapping.credit) ?? 0;
      amount = debit != 0 ? debit.abs() : -credit.abs();
    }
    if (amount == null || amount == 0) continue;
    result.add(BankRow(
      date: date,
      amount: amount,
      description: _describe(table.cell(row, mapping.payee), table.cell(row, mapping.purpose)),
      pending: row.any((c) => c.length < 20 && _pendingWords.contains(c.toLowerCase())),
    ));
  }
  return result;
}

String _describe(String payee, String purpose) {
  String clean(String text) => text.replaceAll(RegExp(r"\s+"), " ").trim();
  payee = clean(payee);
  purpose = clean(purpose);
  final text = payee.isEmpty || purpose.toLowerCase().contains(payee.toLowerCase()) ? purpose : purpose.isEmpty ? payee : "$payee, $purpose";
  return text.length > 140 ? "${text.substring(0, 139).trimRight()}\u2026" : text;
}

String _normalize(String text) => text.toLowerCase().replaceAll(RegExp(r"[^\p{L}\p{N}]+", unicode: true), " ").trim();

/// Words that say something about the shop, not about the kind of payment.
Set<String> _words(String text) => _normalize(text).split(" ").where((w) => w.length > 2 && !_noise.contains(w) && !RegExp(r"\d").hasMatch(w)).toSet();

const _noise = {
  "kartenzahlung", "lastschrift", "sepa", "basislastschrift", "visa", "mastercard", "debit", "debitkarte", "girocard", "gmbh", "sagt", "danke", "vielen", "dank",
  "ihr", "ihre", "ihren", "einkauf", "bei", "rechnung", "nummer", "kundennummer", "mandat", "überweisung", "ueberweisung", "dauerauftrag", "deutschland", "und", "der", "die", "das",
  "von", "für", "fuer", "vom", "the", "and", "for", "card", "payment", "karte", "nr", "eur", "euro", "uhr", "folge", "ref", "terminal", "germany", "com", "www", "stadt",
};

/// Rules first, then what similar bookings were filed under before.
void suggestCategories(List<BankRow> rows, KnownData known) {
  final rules = known.rules.where((rule) => known.bookable.contains(rule.categoryId)).toList();
  final byText = <String, int>{};
  final byWord = <String, Map<int, int>>{};
  final sorted = known.expenses.where((e) => !e.auto && e.categoryId != -1 && known.bookable.contains(e.categoryId)).toList()
    ..sort((a, b) => a.date.compareTo(b.date));
  for (final expense in sorted) {
    byText[_normalize(expense.description)] = expense.categoryId;
    for (final word in _words(expense.description)) {
      (byWord[word] ??= {}).update(expense.categoryId, (n) => n + 1, ifAbsent: () => 1);
    }
  }

  // the word that is most clearly tied to one category decides
  int? learned(String description) {
    final same = byText[_normalize(description)];
    if (same != null && description.isNotEmpty) return same;
    int? best;
    double bestScore = 0;
    for (final word in _words(description)) {
      final counts = byWord[word];
      if (counts == null) continue;
      final total = counts.values.reduce((a, b) => a + b);
      final top = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
      if (top.value / total < .75) continue;
      final score = top.value / (total + 1);
      if (score > bestScore) (best, bestScore) = (top.key, score);
    }
    return best;
  }

  final cache = <String, (int, SuggestedBy)>{};
  for (final row in rows) {
    final (category, source) = cache[row.description] ??= () {
      final rule = rules.where((rule) => rule.matches(row.description)).firstOrNull;
      if (rule != null) return (rule.categoryId, SuggestedBy.rule);
      final category = learned(row.description);
      return category == null ? (-1, SuggestedBy.none) : (category, SuggestedBy.learned);
    }();
    row.categoryId = category;
    row.suggestedBy = source;
  }
}

/// Finds rows that were imported or entered before. Every known booking covers
/// one row, so two equal coffees on one day are not taken for each other.
void markDuplicates(List<BankRow> rows, KnownData known) {
  final imported = <String, int>{};
  for (final link in known.imported) {
    imported.update(link.fingerprint, (n) => n + 1, ifAbsent: () => 1);
  }
  final linked = known.imported.map((link) => link.expenseId).toSet();
  final settlements = known.settlements.toList();
  final byAmount = <int, List<({DateTime date, String description, bool auto})>>{};
  for (final e in known.expenses) {
    if (linked.contains(e.id)) continue;
    (byAmount[(e.amount * 100).round()] ??= []).add((date: DateTime(e.date.year, e.date.month, e.date.day), description: e.description, auto: e.auto));
  }

  bool similar(String a, String b) {
    final x = _normalize(a), y = _normalize(b);
    return x.isEmpty || y.isEmpty || x.contains(y) || y.contains(x) || _words(a).intersection(_words(b)).isNotEmpty;
  }

  for (final row in rows) {
    final count = imported[row.fingerprint] ?? 0;
    if (count > 0) {
      imported[row.fingerprint] = count - 1;
      row.duplicateOf = row.description;
      continue;
    }
    // the bank debits a credit card some days after its period has ended
    final settled = settlements.indexWhere((s) {
      final days = daysBetween(s.date, row.date);
      return (s.amount - row.amount).abs() < .005 && days >= -4 && days <= 21;
    });
    if (settled != -1) {
      row.duplicateOf = settlements.removeAt(settled).description;
      continue;
    }
    final candidates = byAmount[(row.amount * 100).round()];
    if (candidates == null) continue;
    int index = candidates.indexWhere((e) => e.date == row.date && similar(e.description, row.description));
    // the bank books fixed costs a few days off and under its own name
    if (index == -1) index = candidates.indexWhere((e) => e.auto && e.date.difference(row.date).inHours.abs() <= 4 * 24 + 1);
    if (index != -1) row.duplicateOf = candidates.removeAt(index).description;
  }
}

// ── Import and undo ──────────────────────────────────────────────────────────

class ImportBatch {
  final int id;
  final DateTime date;
  final String name;
  final int accountId;
  final int count;

  const ImportBatch({required this.id, required this.date, required this.name, required this.accountId, required this.count});
}

/// The stored value also knows the category, to notice later changes.
(String, int) _splitStored(String hash) {
  final at = hash.lastIndexOf("|");
  return (hash.substring(0, max(0, at)), int.tryParse(hash.substring(at + 1)) ?? -1);
}

class BankImport {
  final _db = DatabaseHelper();

  /// Books [rows] into [accountId], all of them or none.
  Future<void> run(BudgetState state, List<BankRow> rows, {required int accountId, required String name, void Function(double)? onProgress}) async {
    final bookable = state.bookableCategories.map((c) => c.categoryId).toSet();
    await _db.transaction((db) async {
      final batch = await _db.genericInsert("importBatches", {"date": formatForSqlite(DateTime.now()), "name": name, "accountId": accountId}, dbObj: db);
      for (final (i, row) in rows.indexed) {
        final expense = Expense({
          "accountId": accountId, "categoryId": bookable.contains(row.categoryId) ? row.categoryId : -1, "description": row.description,
          "date": formatForSqlite(row.date), "amount": row.amount, "auto": 0, "autoId": -1,
        });
        await expense.save(dbObj: db);
        await _db.genericInsert("importedExpenses", {"batchId": batch, "expenseId": expense.id, "hash": "${row.fingerprint}|${expense.categoryId}"}, dbObj: db);
        if (i % 100 == 0) onProgress?.call(i / rows.length);
      }
    });
    await reloadAfterWrite(state);
  }

  Future<List<ImportBatch>> batches() async {
    final rows = await (await _db.database).rawQuery(
      "SELECT b.id, b.date, b.name, b.accountId, COUNT(i.id) AS n FROM importBatches b LEFT JOIN importedExpenses i ON i.batchId = b.id GROUP BY b.id ORDER BY b.id DESC",
    );
    return [
      for (final row in rows)
        ImportBatch(id: row["id"] as int, date: DateTime.parse(row["date"] as String), name: row["name"] as String? ?? "", accountId: row["accountId"] as int, count: row["n"] as int),
    ];
  }

  /// The bookings of [batch] as they are now, those that were changed since the
  /// import apart from the others.
  ///
  /// The stored id alone does not prove anything: SQLite hands out the id of a
  /// deleted booking again.
  Future<({List<Expense> untouched, List<Expense> changed})> content(ImportBatch batch) async {
    final db = await _db.database;
    final links = await db.query("importedExpenses", where: "batchId = ?", whereArgs: [batch.id]);
    final rows = await db.rawQuery("SELECT e.* FROM expenses e WHERE e.id IN (SELECT expenseId FROM importedExpenses WHERE batchId = ?)", [batch.id]);
    final byId = {for (final row in rows) row["id"] as int: Expense(row)};
    final untouched = <Expense>[], changed = <Expense>[];
    for (final link in links) {
      final (fingerprint, categoryId) = _splitStored(link["hash"] as String);
      final expense = byId[link["expenseId"]];
      if (expense == null || expense.auto) continue;
      final now = fingerprintOf(expense.date, expense.amount, expense.description);
      if (now == fingerprint) {
        (expense.categoryId == categoryId && expense.accountId == batch.accountId ? untouched : changed).add(expense);
      } else {
        final before = fingerprint.split("|"), after = now.split("|");
        final same = [for (int i = 0; i < 3; i++) before[i] == after[i]].where((s) => s).length;
        if (same >= 2 || (before[2] == after[2] && after[2].isNotEmpty)) changed.add(expense);
      }
    }
    return (untouched: untouched, changed: changed);
  }

  /// Deletes [expenses] and the record of [batch], so the file can be imported
  /// again.
  Future<void> undo(BudgetState state, ImportBatch batch, List<Expense> expenses) async {
    await _db.transaction((db) async {
      for (final expense in expenses) {
        await expense.delete(dbObj: db);
      }
      for (final link in await db.query("importedExpenses", columns: ["id"], where: "batchId = ?", whereArgs: [batch.id])) {
        await _db.genericDelete("importedExpenses", link["id"] as int, dbObj: db);
      }
      await _db.genericDelete("importBatches", batch.id, dbObj: db);
    });
    await reloadAfterWrite(state);
  }
}
