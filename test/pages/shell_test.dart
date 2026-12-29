import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/pages/bookings_page.dart';
import 'package:jne_household_app/pages/overview_page.dart';
import 'package:jne_household_app/pages/shell.dart';
import 'package:jne_household_app/screens_shared/customization_screen.dart';
import 'package:jne_household_app/screens_shared/settings.dart';
import 'package:jne_household_app/services/quick_actions_service.dart';
import 'package:provider/provider.dart';

import '../helpers/sample_data.dart';
import '../helpers/screenshot.dart';
import '../helpers/test_database.dart';

void main() {
  tearDown(tearDownTestDatabase);

  Future<BudgetState> prepare(WidgetTester tester) async => (await tester.runAsync(() async {
    await setUpTestDatabase();
    return sampleState();
  }))!;

  /// Every query needs a turn of the real event loop.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 50; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 25));
    }
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key, {LogicalKeyboardKey modifier = LogicalKeyboardKey.controlLeft}) async {
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier);
    await settle(tester);
  }

  ShellPage page(WidgetTester tester) => tester.state<AppShellState>(find.byType(AppShell)).page;

  testWidgets("fits on every device", (tester) async {
    final state = await prepare(tester);
    Future<void> shot(String name, {Size size = phone, Brightness brightness = Brightness.light, double textScale = 1, TargetPlatform platform = TargetPlatform.android, String language = "de"}) async {
      await tester.pumpWidget(const SizedBox());
      await pumpPage(tester, const AppShell(), state, size: size, brightness: brightness, textScale: textScale, platform: platform, language: language);
      await shoot(tester, "shell_$name");
    }

    await shot("android");
    await shot("android_dark", brightness: Brightness.dark);
    await shot("ios", platform: TargetPlatform.iOS);
    await shot("ios_dark", platform: TargetPlatform.iOS, brightness: Brightness.dark);
    await shot("small", size: smallPhone, textScale: 1.6);
    await shot("small_ios", size: smallPhone, textScale: 1.6, platform: TargetPlatform.iOS);
    await shot("ja", language: "ja");
    await shot("desktop", size: desktop, platform: TargetPlatform.windows);
    await shot("desktop_dark", size: desktop, platform: TargetPlatform.macOS, brightness: Brightness.dark);
    await shot("window_min", size: const Size(900, 600), platform: TargetPlatform.windows);
    await shot("tablet_large_text", size: const Size(840, 1100), platform: TargetPlatform.iOS, textScale: 1.6);
  });

  testWidgets("custom background, glass and the other navigation styles", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const AppShell(), state);
    final design = tester.element(find.byType(AppShell)).read<DesignState>();
    design
      ..appBackgroundSolid = false
      ..liquidGlassMode = true;
    await tester.runAsync(() => design.updateNavBarStyle(2));
    await settle(tester);
    expect(find.byType(FloatingActionButton), findsNothing);
    await shoot(tester, "shell_glass");
    await tester.runAsync(() => design.updateNavBarStyle(1));
    await settle(tester);
    expect(find.byType(FloatingActionButton), findsOneWidget);
  });

  testWidgets("a page keeps its state while another one is open and after resizing", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const AppShell(), state);
    final overview = tester.state(find.byType(OverviewPage));
    await tester.tap(find.text(I18n.translate("navBookings")).last);
    await settle(tester);
    expect(page(tester), ShellPage.bookings);
    final bookings = tester.state(find.byType(BookingsPage));
    tester.view.physicalSize = desktop * 2;
    await settle(tester);
    expect(tester.state(find.byType(BookingsPage)), same(bookings));
    await tester.tap(find.text(I18n.translate("start")).first);
    await settle(tester);
    expect(tester.state(find.byType(OverviewPage)), same(overview));
  });

  testWidgets("a hidden page sleeps until it is shown again", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const AppShell(), state);
    final shell = tester.state<AppShellState>(find.byType(AppShell));
    shell.go(ShellPage.planning);
    await settle(tester);
    state.settings.showAvailableBudget = false;
    state.notifyListeners();
    await settle(tester);
    Finder label(String key) => find.text(I18n.translate(key), skipOffstage: false);
    expect(label("leftOver"), findsOneWidget);
    shell.go(ShellPage.overview);
    await settle(tester);
    expect(label("leftOver"), findsNothing);
    expect(label("labelSpent"), findsOneWidget);
  });

  testWidgets("shortcuts open pages, the search, the entry sheet and the settings", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const AppShell(), state, size: desktop, platform: TargetPlatform.windows);
    await press(tester, LogicalKeyboardKey.digit4);
    expect(page(tester), ShellPage.accounts);
    await press(tester, LogicalKeyboardKey.keyF);
    expect(page(tester), ShellPage.bookings);
    expect(bookingsSearchRequested.value, isFalse, reason: "the bookings page takes the request");
    await press(tester, LogicalKeyboardKey.keyN);
    expect(find.byIcon(Icons.backspace_outlined), findsOneWidget);
    await press(tester, LogicalKeyboardKey.digit1);
    expect(page(tester), ShellPage.bookings, reason: "the sheet is open");
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byIcon(Icons.backspace_outlined), findsNothing);
    await press(tester, LogicalKeyboardKey.comma);
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets("a Mac uses the command key", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const AppShell(), state, size: desktop, platform: TargetPlatform.macOS);
    await press(tester, LogicalKeyboardKey.digit3);
    expect(page(tester), ShellPage.overview);
    await press(tester, LogicalKeyboardKey.digit3, modifier: LogicalKeyboardKey.metaLeft);
    expect(page(tester), ShellPage.planning);
  });

  testWidgets("the sidebar filters by account", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const AppShell(), state, size: desktop, platform: TargetPlatform.windows);
    await tester.tap(find.text("Haushaltskonto").first);
    await settle(tester);
    expect(state.settings.filterBudget, "${state.bankAccounts.firstWhere((a) => a.name == "Haushaltskonto").id}");
  });

  testWidgets("the tray offers the current categories without dynamic pots", (tester) async {
    final state = await prepare(tester);
    List<String?> labels() => QuickActionsService.buildMenu(state).first.submenu!.items!.map((item) => item.label).toList();
    expect(labels(), contains("Lebensmittel"));
    expect(labels(), isNot(contains("Abos")));
    await tester.runAsync(() => state.updateCategoryOptions(state.categories.firstWhere((c) => c.category == "Freizeit").categoryId, fixedOnly: true));
    expect(labels(), isNot(contains("Freizeit")));
  });

  testWidgets("the look can be changed and the theme comes first", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const CustomizationScreen(), state, size: const Size(393, 2600));
    final design = tester.element(find.byType(CustomizationScreen)).read<DesignState>();
    await shoot(tester, "customization");
    await tester.tap(find.text(I18n.translate("themeDark")));
    await settle(tester);
    expect(design.themeMode, ThemeMode.dark);
    await pumpPage(tester, const CustomizationScreen(), state, size: smallPhone, textScale: 1.6);
    await shoot(tester, "customization_small");
  });
}
