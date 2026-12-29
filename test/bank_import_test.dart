import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/models/category_options.dart';
import 'package:jne_household_app/models/category_rule.dart';
import 'package:jne_household_app/services/bank_import.dart';

import 'helpers/fixtures.dart';
import 'helpers/test_database.dart';

Uint8List latin(String text) => Uint8List.fromList(latin1.encode(text));
Uint8List utf(String text) => Uint8List.fromList(utf8.encode(text));
BankAnalysis read(Uint8List bytes, {KnownData known = const KnownData(), bool monthFirst = false, ColumnMapping? mapping}) =>
    analyzeBankFileSync(bytes, known, monthFirst: monthFirst, mapping: mapping);

void main() {
  group("decoding", () {
    const text = "Buchung;Empfänger;Betrag\n01.12.2026;Bäcker Süß;-1,20 €\n";
    test("knows UTF-8, UTF-16 and Windows-1252", () {
      Uint8List utf16(Endian endian, {bool bom = true}) {
        final units = [if (bom) 0xFEFF, ...text.codeUnits];
        final data = ByteData(units.length * 2);
        for (final (i, unit) in units.indexed) {
          data.setUint16(i * 2, unit, endian);
        }
        return data.buffer.asUint8List();
      }
      expect(decodeBankFile(utf(text)), text);
      expect(decodeBankFile(Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf(text)])), text);
      expect(decodeBankFile(utf16(Endian.little)), text);
      expect(decodeBankFile(utf16(Endian.big)), text);
      expect(decodeBankFile(utf16(Endian.little, bom: false)), text);
      expect(decodeBankFile(Uint8List.fromList([for (final c in text.codeUnits) c == 0x20AC ? 0x80 : c])), text);
      expect(decodeBankFile(Uint8List(0)), "");
    });
  });

  test("splits quotes, line breaks in cells and stray quotes", () {
    expect(splitCsv('a;"b;""c""\nd";e\r\n\r\n;;\nf', ";"), [["a", 'b;"c"\nd', "e"], ["f"]]);
    expect(splitCsv('a;"b\nc;d\ne;f', ";"), [["a", '"b'], ["c", "d"], ["e", "f"]]);
    expect(splitCsv('a;5" Rohr;b', ";"), [["a", '5" Rohr', "b"]]);
  });

  test("reads dates", () {
    final day = DateTime(2026, 12, 1);
    for (final text in ["2026-12-01", "2026-12-01 13:45:00", "2026-12-01T13:45:00Z", "20261201", "01.12.2026", "1.12.26", "01/12/2026", "01-12-26"]) {
      expect(parseBankDate(text), day, reason: text);
    }
    expect(parseBankDate("12/01/2026", monthFirst: true), day);
    expect(parseBankDate("01.12.2026", monthFirst: true), day);
    for (final text in ["", "offen", "31.02.2026", "13/13/2026", "12,50", "DE12500105170648489890"]) {
      expect(parseBankDate(text), isNull, reason: text);
    }
  });

  test("reads amounts", () {
    final german = {"12,50": 12.5, "-1.234,56": -1234.56, "\u22121.234,56 €": -1234.56, "12,50-": -12.5, "12,50 S": -12.5, "12,50 H": 12.5, "1.234": 1234.0, "+3,00 EUR": 3.0, "€ -5,00": -5.0, "(7,00)": -7.0};
    german.forEach((text, value) => expect(parseBankAmount(text), value, reason: text));
    final english = {"12.50": 12.5, "-1,234.56": -1234.56, r"$1,234": 1234.0, "1'234.50": 1234.5, "(7.00)": -7.0};
    english.forEach((text, value) => expect(parseBankAmount(text, decimal: "."), value, reason: text));
    for (final text in ["", "EUR", "Kartenzahlung", "REWE 12,50 Filiale"]) {
      expect(parseBankAmount(text), isNull, reason: text);
    }
    expect(detectDecimal(["1,234", "1,234.50", "3"]), ".");
    expect(detectDecimal(["1.234", "3,5"]), ",");
  });

  group("bank formats", () {
    void check(BankAnalysis result, {int unreadable = 0, List<double> amounts = const [12.5, -2000], String first = "REWE", DateTime? date}) {
      expect(result.rows.map((r) => r.amount), amounts);
      expect(result.rows.first.description, contains(first));
      expect(result.rows.first.date, date ?? DateTime(2026, 12, 11));
      expect(result.unreadable, unreadable);
      expect(result.rows.map((r) => r.selected), [for (final a in amounts) a > 0], reason: "income is off by default");
    }

    test("Sparkasse", () => check(read(latin('''
"Auftragskonto";"Buchungstag";"Valutadatum";"Buchungstext";"Verwendungszweck";"Glaeubiger ID";"Mandatsreferenz";"Beguenstigter/Zahlungspflichtiger";"Kontonummer/IBAN";"BIC (SWIFT-Code)";"Betrag";"Waehrung";"Info"
"DE1234";"11.12.26";"11.12.26";"KARTENZAHLUNG";"Einkauf Süd";"";"";"REWE Markt";"DE999";"";"-12,50";"EUR";"Umsatz gebucht"
"DE1234";"10.12.26";"10.12.26";"GUTSCHRIFT";"Gehalt";"";"";"Arbeitgeber AG";"DE998";"";"2.000,00";"EUR";"Umsatz gebucht"
'''))));

    test("DKB", () => check(read(utf('''
"Girokonto";"DE12 3456"
""
"Kontostand vom 11.12.2026:";"1.234,56 €"
""
"Buchungsdatum";"Wertstellung";"Status";"Zahlungspflichtige*r";"Zahlungsempfänger*in";"Verwendungszweck";"Umsatztyp";"IBAN";"Betrag (€)";"Gläubiger-ID"
"11.12.26";"11.12.26";"Gebucht";"Ich";"REWE Markt";"VISA Debitkartenumsatz";"Ausgang";"DE1";"-12,5";""
"10.12.26";"10.12.26";"Gebucht";"Arbeitgeber";"Ich";"Gehalt";"Eingang";"DE2";"2.000";""
'''))));

    test("ING", () => check(read(latin('''
Umsatzanzeige;Datei erstellt am: 12.12.2026 09:12

IBAN;DE12 3456
Kontoname;Girokonto
Saldo;1.234,56;EUR

Buchung;Wertstellungsdatum;Auftraggeber/Empfänger;Buchungstext;Verwendungszweck;Saldo;Währung;Betrag;Währung
11.12.2026;11.12.2026;REWE;Lastschrift;Kauf;1.234,56;EUR;-12,50;EUR
10.12.2026;10.12.2026;Arbeitgeber;Gehalt/Rente;Gehalt;1.247,06;EUR;2.000,00;EUR
'''))));

    test("Comdirect", () => check(read(latin('''
;
"Umsätze Girokonto";"Zeitraum: 30 Tage";
"Neuer Kontostand";"1.234,56 EUR";

"Buchungstag";"Wertstellung (Valuta)";"Vorgang";"Buchungstext";"Umsatz in EUR";
"offen";"--";"Lastschrift";"noch nicht da";"-1,00";
"11.12.2026";"11.12.2026";"Lastschrift / Belastung";" Auftraggeber: REWE Buchungstext: Karte";"-12,50";
"10.12.2026";"10.12.2026";"Übertrag / Überweisung";" Auftraggeber: Arbeitgeber";"2.000,00";

"Alter Kontostand";"247,06 EUR";
''')), unreadable: 2));

    test("N26", () => check(read(utf('''
"Booking Date","Value Date","Partner Name","Partner Iban",Type,"Payment Reference","Account Name","Amount (EUR)","Original Amount","Original Currency","Exchange Rate"
2026-12-11,2026-12-11,"REWE, Mitte",,Presentment,,Main,-12.50,12.5,EUR,1
2026-12-10,2026-12-10,Arbeitgeber,DE12,"Credit Transfer",Gehalt,Main,2000.00,,,
'''))));

    test("Postbank with separate columns", () => check(read(latin('''
Umsätze;;;
Konto;Filial-/Kontonummer;IBAN;Währung
Girokonto;123;DE12;EUR

Buchungstag;Wert;Umsatzart;Begünstigter / Auftraggeber;Verwendungszweck;IBAN / Kontonummer;Betrag;Soll;Haben;Währung
11.12.2026;11.12.2026;Kartenzahlung;REWE;Kauf;DE1;;-12,50;;EUR
10.12.2026;10.12.2026;Gutschrift;Arbeitgeber;Gehalt;DE2;;;2.000,00;EUR
Kontostand;12.12.2026;;;1.234,56;EUR
''')), unreadable: 1));

    test("a credit card that lists expenses without a minus", () => check(read(utf('''
Datum,Beschreibung,Betrag
12/11/2026,REWE,"12,50"
12/10/2026,Kino,"24,00"
''' "12/13/2026,Bar,\"5,00\"\n")), amounts: [12.5, 24, 5]));

    test("a column that says debit or credit", () => check(read(utf('''
Datum;Name;Umsatz;S/H
11.12.2026;REWE;12,50;S
10.12.2026;Arbeitgeber;2000,00;H
'''))));

    test("no titles at all", () => check(read(utf('''
2026-12-11;REWE Markt;-12.50
2026-12-10;Arbeitgeber;2000.00
'''))));

    test("announced bookings are off", () {
      final result = read(utf("Datum;Info;Name;Betrag\n11.12.2026;Umsatz vorgemerkt;REWE;-3,00\n10.12.2026;;Kino;-4,00\n"));
      expect(result.rows.map((r) => r.selected), [false, true]);
    });

    test("files that are no bank statement", () {
      for (final text in ["", "\n\n", "Hallo Welt", "a;b;c\n1;2;3"]) {
        expect(read(utf(text)).rows, isEmpty, reason: text);
      }
      expect(read(Uint8List.fromList(List.generate(4000, (i) => (i * 7919) % 256))).rows, isEmpty);
    });
  });

  group("suggestions and duplicates", () {
    final file = utf("Datum;Name;Zweck;Betrag\n11.12.2026;REWE Markt;Kartenzahlung;-12,50\n11.12.2026;REWE Markt;Kartenzahlung;-12,50\n03.12.2026;Hausverwaltung;Wohnung 3;-950,00\n02.12.2026;Shell 123;Tanken;-40,00\n");
    var id = 0;
    ({int id, DateTime date, double amount, String description, int categoryId, bool auto}) known(DateTime date, double amount, String text, {int category = -1, bool auto = false}) =>
        (id: ++id, date: date, amount: amount, description: text, categoryId: category, auto: auto);

    test("rules win over what was learned, pots are never used", () {
      final result = read(file, known: KnownData(
        bookable: {1, 2},
        rules: [CategoryRule(pattern: "rewe", categoryId: 9), CategoryRule(pattern: "rewe", categoryId: 2)],
        expenses: [known(DateTime(2026, 11), 7, "Rewe Markt", category: 1), known(DateTime(2026, 11), 7, "SHELL Tankstelle", category: 1), known(DateTime(2026, 11), 7, "Hausverwaltung", category: 9)],
      ));
      expect(result.rows.map((r) => (r.categoryId, r.suggestedBy)), [(2, SuggestedBy.rule), (2, SuggestedBy.rule), (-1, SuggestedBy.none), (1, SuggestedBy.learned)]);
    });

    test("one known booking covers one row", () {
      final result = read(file, known: KnownData(expenses: [known(DateTime(2026, 12, 11, 18), 12.5, "rewe"), known(DateTime(2026, 12, 2), 40, "Blumen")]));
      expect(result.rows.map((r) => r.selected), [false, true, true, true]);
    });

    test("fixed costs are recognized under another name and date", () {
      final result = read(file, known: KnownData(expenses: [known(DateTime(2026, 12, 1), 950, "Miete", auto: true)]));
      expect(result.rows[2].duplicateOf, "Miete");
    });
  });

  test("the proposed columns can be corrected", () {
    final bytes = utf("Datum;Name;Zweck;Betrag;Saldo\n11.12.2026;REWE;Kauf;-12,50;100,00\n");
    final mapping = read(bytes).mapping.copy()..payee = null..positiveIsExpense = true;
    final row = read(bytes, mapping: mapping).rows.single;
    expect((row.description, row.amount), ("Kauf", -12.5));
  });

  test("20,000 lines are read quickly", () {
    final text = StringBuffer("Buchungstag;Beguenstigter/Zahlungspflichtiger;Verwendungszweck;Betrag\n");
    for (int i = 0; i < 20000; i++) {
      text.writeln('"${i % 28 + 1}.${i % 12 + 1}.202${i % 6}";"Laden ${i % 300}";"Kartenzahlung $i";"-${i % 90},${10 + i % 80}"');
    }
    final watch = Stopwatch()..start();
    expect(read(utf("$text")).rows, hasLength(20000));
    printOnFailure("${watch.elapsed}");
    expect(watch.elapsed, lessThan(const Duration(seconds: 6)));
  });

  group("import and undo", () {
    setUp(setUpTestDatabase);
    tearDown(tearDownTestDatabase);

    final bytes = utf("Datum;Name;Betrag\n11.12.2026;REWE;-12,50\n11.12.2026;Kino;-24,00\n10.12.2026;Shell;-40,00\n09.12.2026;Zalando;30,00\n");

    test("books, recognizes the file again and undoes", () async {
      final food = await addCategory("Essen", budgets: {-1: 100});
      final pot = await addCategory("Abos", budgets: {-1: 100});
      await CategoryOptions(categoryId: pot, fixedOnly: true).save();
      final account = await addAccount();
      final state = await buildState();
      final rows = read(bytes).rows;
      rows[0].categoryId = food;
      rows[1].categoryId = pot;
      final progress = <double>[];
      await BankImport().run(state, rows, accountId: account, name: "umsatz.csv", onProgress: progress.add);

      final saved = await query("SELECT * FROM expenses ORDER BY id");
      expect(saved.map((e) => (e["description"], e["amount"], e["categoryId"], e["accountId"], e["auto"])), [
        ("REWE", 12.5, food, account, 0), ("Kino", 24.0, -1, account, 0), ("Shell", 40.0, -1, account, 0), ("Zalando", -30.0, -1, account, 0),
      ]);
      expect(await query("SELECT * FROM editLog WHERE affectedTable = 'expenses'"), hasLength(4));
      expect(await query("SELECT * FROM editLog WHERE affectedTable IN ('importBatches', 'importedExpenses')"), isEmpty, reason: "these tables stay on the device");
      expect(read(bytes, known: await KnownData.load(state)).rows.map((r) => r.duplicateOf != null), [true, true, true, true]);

      // one moved, one changed, one deleted and its id used by a new booking
      await helper.genericUpdate("expenses", {"id": saved[0]["id"], "categoryId": -1});
      await helper.genericUpdate("expenses", {"id": saved[1]["id"], "amount": 20.0});
      await helper.genericDelete("expenses", saved[3]["id"] as int);
      final other = await addExpense(-1, DateTime(2026, 12, 20), 5, description: "Eis");
      expect(other, saved[3]["id"]);

      final batch = (await BankImport().batches()).single;
      expect((batch.name, batch.count, batch.accountId), ("umsatz.csv", 4, account));
      final content = await BankImport().content(batch);
      expect(content.untouched.map((e) => e.description), ["Shell"]);
      expect(content.changed.map((e) => e.description), ["REWE", "Kino"]);

      await BankImport().undo(state, batch, content.untouched);
      expect((await query("SELECT description FROM expenses ORDER BY id")).map((e) => e["description"]), ["REWE", "Kino", "Eis"]);
      expect(await BankImport().batches(), isEmpty);
      expect(await query("SELECT * FROM importedExpenses"), isEmpty);
    });

    test("10,000 rows are booked in reasonable time and undone", () async {
      final state = await buildState();
      final rows = [for (int i = 0; i < 10000; i++) BankRow(date: DateTime(2020 + i % 6, i % 12 + 1, i % 28 + 1), description: "Laden $i", amount: 1.0 + i % 50)];
      final watch = Stopwatch()..start();
      await BankImport().run(state, rows, accountId: -1, name: "a");
      final batch = (await BankImport().batches()).single;
      final content = await BankImport().content(batch);
      expect(content.untouched, hasLength(10000));
      await BankImport().undo(state, batch, content.untouched);
      expect(await query("SELECT * FROM expenses"), isEmpty);
      // ignore: avoid_print
      print("import and undo of 10,000: ${watch.elapsed}");
    });

    test("a failing import leaves nothing behind", () async {
      final state = await buildState();
      final rows = read(bytes).rows;
      await expectLater(BankImport().run(state, rows, accountId: -1, name: "a", onProgress: (_) => throw StateError("x")), throwsStateError);
      expect(await query("SELECT * FROM expenses"), isEmpty);
      expect(await query("SELECT * FROM importBatches"), isEmpty);
    });
  });
}
