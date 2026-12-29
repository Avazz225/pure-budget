import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/pages/bookings_page.dart';

import '../helpers/fixtures.dart';
import '../helpers/sample_data.dart';
import '../helpers/screenshot.dart';
import '../helpers/test_database.dart';

void main() {
  tearDown(tearDownTestDatabase);

  Future<BudgetState> prepare(WidgetTester tester, {String filter = "*", Future<void> Function()? data}) async => (await tester.runAsync(() async {
    await setUpTestDatabase();
    final state = await sampleState(filter: filter);
    final now = DateTime.now();
    final food = (await query("SELECT id FROM categories WHERE name = 'Lebensmittel'")).single["id"] as int;
    await addExpense(-1, DateTime(now.year, now.month, now.day, 0, 1), 23.8, category: food, description: "Brot & Käse");
    await data?.call();
    await state.reloadData();
    return state;
  }))!;

  Future<void> settle(WidgetTester tester, [int rounds = 25]) async {
    for (int i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }
  Future<List<Map<String, Object?>>> sql(WidgetTester tester, String text) async => (await tester.runAsync(() => query(text)))!;

  testWidgets("looks", (tester) async {
    final state = await prepare(tester, data: () async {
      final now = DateTime.now();
      await addExpense(-1, DateTime(now.year, now.month + 1, 0, 23, 59), 12.99, category: 4, description: "Streaming");
      await helper.genericUpdate("expenses", {"id": (await query("SELECT MAX(id) AS id FROM expenses")).first["id"], "auto": 1});
    });
    for (final (name, size, brightness, scale, language) in [
      ("bookings_phone_light", phone, Brightness.light, 1.0, "de"),
      ("bookings_phone_dark", phone, Brightness.dark, 1.0, "de"),
      ("bookings_small", smallPhone, Brightness.light, 1.6, "de"),
      ("bookings_ja", phone, Brightness.light, 1.0, "ja"),
      ("bookings_desktop", desktop, Brightness.light, 1.0, "de"),
    ]) {
      await pumpPage(tester, BookingsPage(key: ValueKey(name)), state, size: size, brightness: brightness, textScale: scale, language: language);
      if (name == "bookings_desktop") {
        await tester.tap(find.text("Tanken").first);
        await settle(tester, 4);
      }
      await shoot(tester, name);
    }
  });

  testWidgets("searches all fields and shows the sum", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const BookingsPage(), state);
    expect(find.text("Tanken"), findsOneWidget);
    await tester.enterText(find.byType(TextField), "23,80");
    await settle(tester);
    expect(find.text("Brot & Käse"), findsOneWidget);
    expect(find.text("Tanken"), findsNothing);
    expect(find.text("1 Buchung"), findsOneWidget);
    expect(find.text(formatMoney(23.8, "€")), findsNWidgets(3), reason: "row, day and sum");

    await tester.enterText(find.byType(TextField), "gibt es nicht");
    await settle(tester);
    await tester.tap(find.text("In allen Zeiträumen suchen"));
    await settle(tester);
    await tester.tap(find.text("Filter zurücksetzen"));
    await settle(tester);
    expect(find.text("Tanken"), findsOneWidget);
  });

  testWidgets("filters by category and drops the filter again", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const BookingsPage(), state);
    await tester.tap(find.text("Kategorie"));
    await settle(tester);
    await tester.tap(find.text("Mobilität"));
    await tester.pump();
    await tester.tap(find.text("Anwenden"));
    await settle(tester);
    expect(find.text("1 Buchung"), findsOneWidget);
    expect(find.text("Tanken"), findsOneWidget);
    expect(find.text("Kino"), findsNothing);
    await tester.tap(find.byTooltip("Filter „Kategorie“ entfernen"));
    await settle(tester);
    expect(find.text("Kino"), findsOneWidget);
  });

  testWidgets("follows the account filter of the app", (tester) async {
    final state = await prepare(tester, filter: "-1");
    await pumpPage(tester, const BookingsPage(), state);
    expect(find.text("Wocheneinkauf"), findsOneWidget);
    expect(find.text("Wochenmarkt"), findsNothing);
  });

  testWidgets("a swipe deletes, undo brings the booking back", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const BookingsPage(), state);
    final before = await sql(tester, "SELECT * FROM expenses ORDER BY id");
    await tester.drag(find.text("Brot & Käse"), const Offset(-380, 0));
    await settle(tester);
    expect(find.text("Brot & Käse"), findsNothing);
    expect(await sql(tester, "SELECT * FROM expenses"), hasLength(before.length - 1));
    await tester.tap(find.text("Rückgängig"));
    await settle(tester);
    expect(find.text("Brot & Käse"), findsOneWidget);
    expect(await sql(tester, "SELECT * FROM expenses ORDER BY id"), before);
  });

  testWidgets("a tap on the phone opens the dialog", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const BookingsPage(), state);
    await tester.tap(find.text("Brot & Käse"));
    await settle(tester, 6);
    expect(find.text("Ausgabe bearbeiten"), findsOneWidget);
  });

  testWidgets("the detail pane saves, and pots are not offered", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const BookingsPage(), state, size: desktop);
    await tester.tap(find.text("Brot & Käse"));
    await settle(tester, 6);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, "Speichern")).onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextFormField, "Betrag"), "0");
    await tester.pump();
    await tester.tap(find.text("Speichern"));
    await settle(tester, 4);
    expect((await sql(tester, "SELECT amount FROM expenses WHERE description LIKE 'Brot%'")).single["amount"], 23.8);

    await tester.enterText(find.widgetWithText(TextFormField, "Betrag"), "30,5");
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(BookingEditor), matching: find.text("Lebensmittel")));
    await settle(tester, 6);
    expect(find.descendant(of: find.byType(Dialog), matching: find.text("Abos")), findsNothing);
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text("Freizeit")));
    await settle(tester, 6);

    // another booking does not throw the changes away unasked
    await tester.tap(find.text("Kino"));
    await settle(tester, 6);
    expect(find.text("Änderungen verwerfen?"), findsOneWidget);
    await tester.tap(find.text("Abbrechen"));
    await settle(tester, 6);

    await tester.tap(find.text("Speichern"));
    await settle(tester);
    final saved = (await sql(tester, "SELECT e.*, c.name FROM expenses e JOIN categories c ON c.id = e.categoryId WHERE description LIKE 'Brot%'")).single;
    expect((saved["amount"], saved["name"]), (30.5, "Freizeit"));
    expect(find.text(formatMoney(30.5, "€")), findsWidgets);
  });

  testWidgets("a right click offers all actions, moving keeps the account", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const BookingsPage(), state, size: desktop);
    await tester.tap(find.text("Kino"), buttons: kSecondaryButton);
    await settle(tester, 6);
    expect(find.text("Regel daraus erstellen"), findsOneWidget);
    await tester.tap(find.text("Verschieben"));
    await settle(tester, 6);
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text("Mobilität")));
    await settle(tester);
    final now = DateTime.now();
    final moved = (await sql(tester, "SELECT e.accountId, c.name FROM expenses e JOIN categories c ON c.id = e.categoryId WHERE description = 'Kino' AND date >= '${formatMonth(now)}'")).single;
    expect(moved["name"], "Mobilität");
    expect(moved["accountId"], isNot(-1));
  });

  testWidgets("ten thousand bookings are loaded in pages", (tester) async {
    final state = await prepare(tester, data: () async {
      final batch = (await helper.database).batch();
      for (int i = 0; i < 10000; i++) {
        batch.insert("expenses", {"date": "2020-01-01 00:00:00".replaceRange(5, 10, "${"${i % 12 + 1}".padLeft(2, "0")}-${"${i % 28 + 1}".padLeft(2, "0")}"), "amount": 1.0, "accountId": -1, "categoryId": -1, "description": "Alt $i"});
      }
      await batch.commit(noResult: true);
    });
    await pumpPage(tester, const BookingsPage(), state);
    await tester.tap(find.byTooltip("Filter „Zeitraum“ entfernen"));
    await settle(tester);
    final list = tester.widget<ListView>(find.byType(ListView));
    expect(list.childrenDelegate.estimatedChildCount, lessThan(250));
    for (int i = 0; i < 6; i++) {
      await tester.fling(find.byType(ListView), const Offset(0, -600), 8000);
      await settle(tester, 20);
    }
    expect(tester.widget<ListView>(find.byType(ListView)).childrenDelegate.estimatedChildCount, greaterThan(250));
    expect(find.textContaining("Alt "), findsWidgets);

    // a change elsewhere keeps the place
    await tester.pumpAndSettle();
    final position = tester.state<ScrollableState>(find.byType(Scrollable).last).position.pixels;
    await tester.runAsync(state.reloadData);
    await settle(tester);
    expect(tester.state<ScrollableState>(find.byType(Scrollable).last).position.pixels, position);
  });
}

String formatMonth(DateTime day) => "${day.year}-${"${day.month}".padLeft(2, "0")}-01 00:00:00";
