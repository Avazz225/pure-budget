import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/models/budget_state.dart';

import 'helpers/sample_data.dart';
import 'helpers/screenshot.dart';
import 'helpers/test_database.dart';

void main() {
  tearDown(tearDownTestDatabase);

  testWidgets("category rows fit and name the overspent one", (tester) async {
    late BudgetState state;
    await tester.runAsync(() async {
      await setUpTestDatabase();
      state = await sampleState();
    });
    await pumpPage(tester, ListView(children: [
      const SectionTitle("Kategorien"),
      PBCard(child: Column(children: [for (final c in state.categories) CategoryRow(category: c, currency: "€", onTap: () {})])),
    ]), state);
    expect(find.text("Lebensmittel"), findsOneWidget);
    await shoot(tester, "category_rows");
  });
}
