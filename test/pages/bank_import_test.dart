import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/pages/bank_import_page.dart';

import '../helpers/fixtures.dart';
import '../helpers/sample_data.dart';
import '../helpers/screenshot.dart';
import '../helpers/test_database.dart';

const _csv = '''
Umsatzanzeige;Girokonto

Buchungstag;Beguenstigter/Zahlungspflichtiger;Verwendungszweck;Betrag;Waehrung
11.12.2024;Wochenmarkt am Platz;Kartenzahlung 1;-12,50;EUR
10.12.2024;Kino International GmbH;Kartenzahlung 2;-24,00;EUR
10.12.2024;Baumarkt Nord;Kartenzahlung 3;-80,00;EUR
09.12.2024;Baumarkt Nord;Kartenzahlung 4;-15,00;EUR
08.12.2024;Schon gebucht;Kartenzahlung 5;-5,00;EUR
01.12.2024;Arbeitgeber AG;Gehalt;2.400,00;EUR
Kontostand;;;100,00;EUR
''';

void main() {
  tearDown(tearDownTestDatabase);

  Future<BudgetState> prepare(WidgetTester tester) async => (await tester.runAsync(() async {
    await setUpTestDatabase();
    final state = await sampleState();
    await addExpense(-1, DateTime(2024, 12, 8, 14), 5, description: "Schon gebucht");
    return state;
  }))!;
  Future<void> settle(WidgetTester tester, [int rounds = 30]) async {
    for (int i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 15)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }
  Future<List<Map<String, Object?>>> sql(WidgetTester tester, String text) async => (await tester.runAsync(() => query(text)))!;
  Future<PickedFile?> file() async => (name: "umsaetze.csv", bytes: Uint8List.fromList(utf8.encode(_csv)));

  testWidgets("looks", (tester) async {
    final state = await prepare(tester);
    for (final (name, size, brightness, scale) in [
      ("import_phone_light", phone, Brightness.light, 1.0), ("import_phone_dark", phone, Brightness.dark, 1.0),
      ("import_small", smallPhone, Brightness.light, 1.6), ("import_desktop", desktop, Brightness.light, 1.0),
    ]) {
      await pumpPage(tester, BankImportPage(key: ValueKey(name), pickFile: file), state, size: size, brightness: brightness, textScale: scale);
      if (name == "import_phone_light") await shoot(tester, "import_start");
      await tester.scrollUntilVisible(find.text("Datei auswählen"), 60, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text("Datei auswählen"));
      await settle(tester);
      await shoot(tester, name);
      if (size == smallPhone) await tester.scrollUntilVisible(find.text("Spalten zuordnen"), -60, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text("Spalten zuordnen"));
      await settle(tester, 6);
      await shoot(tester, "${name}_columns");
      await tester.tap(find.byTooltip("Schließen"));
      await settle(tester, 8);
    }
  });

  testWidgets("imports the selection and undoes it", (tester) async {
    final state = await prepare(tester);
    final before = await sql(tester, "SELECT * FROM expenses ORDER BY id");
    await pumpPage(tester, BankImportPage(pickFile: file), state, size: const Size(420, 1400));
    await tester.tap(find.text("Datei auswählen"));
    await settle(tester);
    expect(find.text("Neu (4)"), findsOneWidget);
    expect(find.text("Duplikate (1)"), findsOneWidget);
    expect(find.text("Einnahmen (1)"), findsOneWidget);
    expect(find.textContaining("4 importieren"), findsOneWidget);

    // one off, one with a category for both of the same shop
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pump();
    expect(find.textContaining("3 importieren"), findsOneWidget);
    await tester.tap(find.text("Nicht zugeordnet").first);
    await settle(tester, 6);
    expect(find.text("Abos"), findsNothing, reason: "a dynamic pot");
    await tester.tap(find.text("Strom"));
    await settle(tester, 6);
    await tester.tap(find.text("Auch bei 1 weiteren übernehmen"));
    await settle(tester, 6);
    await tester.tap(find.textContaining("3 importieren"));
    await settle(tester);

    final added = await sql(tester, "SELECT e.description, e.amount, c.name FROM expenses e JOIN categories c ON c.id = e.categoryId WHERE e.id > ${before.last["id"]} ORDER BY e.id");
    expect(added.map((e) => (e["amount"], e["name"])), [(24.0, "Freizeit"), (80.0, "Strom"), (15.0, "Strom")]);

    // the same file again
    await tester.tap(find.text("Datei auswählen"));
    await settle(tester);
    expect(find.text("Neu (1)"), findsOneWidget);
    expect(find.text("Duplikate (4)"), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester, 6);

    await tester.runAsync(() async => helper.genericUpdate("expenses", {"id": (await query("SELECT MAX(id) AS id FROM expenses")).single["id"], "amount": 16.0}));
    await tester.tap(find.byTooltip("Import rückgängig machen"));
    await settle(tester, 6);
    expect(find.textContaining("1 hast du seit dem Import geändert"), findsOneWidget);
    await tester.tap(find.text("Löschen"));
    await settle(tester);
    final after = await sql(tester, "SELECT * FROM expenses ORDER BY id");
    expect(after, hasLength(before.length + 1));
    expect(after.last["amount"], 16.0);
    expect(find.text("Bisherige Importe"), findsNothing);
  });

  testWidgets("explains a file it cannot read", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, BankImportPage(pickFile: () async => (name: "a.txt", bytes: Uint8List.fromList(utf8.encode("Hallo")))), state);
    await tester.tap(find.text("Datei auswählen"));
    await settle(tester);
    expect(find.textContaining("keine Buchungen erkannt"), findsOneWidget);

    await pumpPage(tester, BankImportPage(key: UniqueKey(), pickFile: () async => throw Exception()), state);
    await tester.tap(find.text("Datei auswählen"));
    await settle(tester);
    expect(find.text("Die Datei konnte nicht gelesen werden."), findsOneWidget);
    expect(find.text("Datei auswählen"), findsOneWidget);
  });
}
