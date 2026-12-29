import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/screens_mobile/mobile_in_app_purchase.dart';
import 'package:jne_household_app/screens_shared/help_screen.dart';
import 'package:jne_household_app/screens_shared/introduction.dart';
import 'package:jne_household_app/screens_shared/settings.dart';
import 'package:jne_household_app/screens_shared/settings/settings_about.dart';
import 'package:jne_household_app/screens_shared/settings/settings_general.dart';
import 'package:jne_household_app/screens_shared/settings/settings_notifications.dart';
import 'package:jne_household_app/screens_shared/settings/settings_support.dart';
import 'package:jne_household_app/screens_shared/settings/settings_sync.dart';
import 'package:jne_household_app/widgets_desktop/go_mobile_banner.dart';
import 'package:jne_household_app/widgets_shared/dialogs/report_issue_dialog.dart';
import 'package:provider/provider.dart';

import 'helpers/fixtures.dart';
import 'helpers/sample_data.dart';
import 'helpers/screenshot.dart';
import 'helpers/test_database.dart';

class FakeStore extends Fake implements InAppPurchase {
  final purchases = StreamController<List<PurchaseDetails>>.broadcast();
  final List<PurchaseDetails> completed = [];
  bool available = true;
  int restores = 0;
  int buys = 0;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => purchases.stream;
  @override
  Future<bool> isAvailable() async => available;
  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids) async => ProductDetailsResponse(
    productDetails: [ProductDetails(id: ids.single, title: "Pro", description: "", price: "4,99 €", rawPrice: 4.99, currencyCode: "EUR")],
    notFoundIDs: [],
  );
  @override
  Future<void> restorePurchases({String? applicationUserName}) async => restores++;
  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    buys++;
    return true;
  }
  @override
  Future<void> completePurchase(PurchaseDetails purchase) async => completed.add(purchase);

  void send(PurchaseStatus status) => purchases.add([
    PurchaseDetails(productID: InAppPurchaseScreen.productId, verificationData: PurchaseVerificationData(localVerificationData: "", serverVerificationData: "", source: ""), transactionDate: null, status: status)
      ..pendingCompletePurchase = true,
  ]);
}

void main() {
  tearDown(tearDownTestDatabase);

  Future<BudgetState> prepare(WidgetTester tester, {bool sample = true}) async => (await tester.runAsync(() async {
    await setUpTestDatabase();
    return sample ? sampleState() : buildState();
  }))!;

  /// Lets database work and animations finish.
  Future<void> settle(WidgetTester tester, {int rounds = 6}) async {
    for (int i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> tapText(WidgetTester tester, String key) async {
    final target = find.text(I18n.translate(key)).last;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await settle(tester);
  }

  for (final (name, size, brightness, scale) in [
    ("phone_light", phone, Brightness.light, 1.0), ("phone_dark", phone, Brightness.dark, 1.0),
    ("small", smallPhone, Brightness.light, 1.6), ("desktop", desktop, Brightness.light, 1.0), ("desktop_dark", desktop, Brightness.dark, 1.0),
  ]) {
    testWidgets("settings fit on $name", (tester) async {
      final state = await prepare(tester);
      for (final (page, widget) in <(String, Widget)>[
        ("settings", const SettingsScreen()), ("settings_general", const SettingsGeneralScreen()), ("settings_sync", const SettingsSyncScreen()),
        ("settings_notifications", const SettingsNotificationsScreen()), ("settings_support", const SettingsSupportScreen()),
        ("settings_about", SettingsAboutScreen(adOptionsRequired: () async => true)), ("help", const HelpScreen()),
        ("pro", InAppPurchaseScreen(store: FakeStore())),
      ]) {
        await pumpPage(tester, KeyedSubtree(key: ValueKey(page), child: widget), state, size: size, brightness: brightness, textScale: scale);
        await shoot(tester, "${page}_$name");
      }
    });

    testWidgets("introduction fits on $name", (tester) async {
      final state = await prepare(tester);
      await pumpPage(tester, const AppSetupScreen(), state, size: size, brightness: brightness, textScale: scale);
      for (int step = 0; step < 7; step++) {
        await shoot(tester, "intro_${step + 1}_$name");
        if (step < 6) await tapText(tester, "continue");
      }
      expect(find.text(I18n.translate("introFinish")), findsOneWidget);
    });
  }

  testWidgets("settings and introduction fit in Japanese", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const SettingsGeneralScreen(), state, size: smallPhone, textScale: 1.6, language: "ja");
    await pumpPage(tester, const AppSetupScreen(), state, size: smallPhone, textScale: 1.6, language: "ja");
    for (int step = 0; step < 6; step++) {
      await tapText(tester, "continue");
    }
    expect(find.text(I18n.translate("setupDoneBody")), findsOneWidget);
  });

  testWidgets("a wide window keeps the list next to the chosen section", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const SettingsScreen(), state, size: desktop);
    expect(find.byType(SettingsGeneralScreen), findsOneWidget);
    await tapText(tester, "settingsCategorySupport");
    expect(find.byType(SettingsSupportScreen), findsOneWidget);
    expect(find.byType(SettingsGeneralScreen), findsNothing);
    await tapText(tester, "help");
    expect(find.byType(HelpScreen), findsOneWidget);
    expect(find.text(I18n.translate("settingsCategoryGeneral")), findsOneWidget);
  });

  testWidgets("a phone opens a section as its own screen", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const SettingsScreen(), state);
    expect(find.byType(SettingsGeneralScreen), findsNothing);
    await tapText(tester, "settingsCategoryGeneral");
    expect(find.byType(SettingsGeneralScreen), findsOneWidget);
  });

  testWidgets("general settings are saved", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const SettingsGeneralScreen(), state);
    expect(state.settings.showAvailableBudget, isTrue, reason: "new installs show what is left");
    await tapText(tester, "alreadySpent");
    await tapText(tester, "includePlannedSpendings");
    await tapText(tester, "considerBalance");
    await tapText(tester, "currency");
    await tester.enterText(find.byType(TextField), " CHF ");
    await tester.pump();
    await tapText(tester, "save");
    final row = (await tester.runAsync(() => query("SELECT showAvailableBudget, includePlanned, useBalance, currency FROM settings")))!.single;
    expect(row, {"showAvailableBudget": 0, "includePlanned": 1, "useBalance": 1, "currency": "CHF"});
  });

  testWidgets("the language changes at once", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const SettingsGeneralScreen(), state);
    await tapText(tester, "language");
    await tester.tap(find.text("English"));
    await settle(tester);
    expect(state.settings.language, "en");
    expect(find.text("Currency"), findsOneWidget);
  });

  testWidgets("the ad options are only offered where they are required", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, SettingsAboutScreen(key: UniqueKey(), adOptionsRequired: () async => false), state);
    expect(find.text(I18n.translate("adPrivacyOptions")), findsNothing);
    await pumpPage(tester, SettingsAboutScreen(key: UniqueKey(), adOptionsRequired: () async => true), state);
    expect(find.text(I18n.translate("adPrivacyOptions")), findsOneWidget);
  });

  testWidgets("a backup cannot be replaced while a database is shared", (tester) async {
    final state = await prepare(tester);
    state.settings.sharedDbUrl = "smb://x";
    await pumpPage(tester, const SettingsSyncScreen(), state);
    expect(find.text(I18n.translate("importData")), findsNothing);
    expect(find.text(I18n.translate("exportCsv")), findsOneWidget);
  });

  testWidgets("the help search hides empty categories", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const HelpScreen(), state);
    await tester.enterText(find.byType(TextField), I18n.translate("helpProUpgrade"));
    await settle(tester);
    expect(find.byType(SectionTitle), findsOneWidget);
    expect(find.textContaining(I18n.translate("helpProUpgradeAns").split("\n").first), findsOneWidget);
    await tester.enterText(find.byType(TextField), "qqqqqq");
    await settle(tester);
    expect(find.text(I18n.translate("noHelpFound")), findsOneWidget);
  });

  test("the help fills every placeholder in all languages", () async {
    // files the widget tests began to load never arrive outside of their fake clock
    rootBundle.clear();
    for (final language in I18n.getProvidedLangs().toList()) {
      await I18n.load(language);
      for (final id in HelpScreen.helpIds) {
        final texts = id.startsWith("cat_help_") ? [id] : [id, "${id}Ans"];
        for (final text in texts) {
          expect(HelpScreen.text(text), isNot(matches(RegExp(r"\{\w+\}"))), reason: "$language $text");
          expect(HelpScreen.text(text), isNot(text), reason: language);
        }
      }
    }
  });

  testWidgets("dismissing the report dialog reports nothing", (tester) async {
    final state = await prepare(tester);
    late Future<List<String>> result;
    await pumpPage(tester, Builder(builder: (context) => TextButton(onPressed: () => result = showReportIssueDialog(context, state), child: const Text("open"))), state);
    await tester.tap(find.text("open"));
    await settle(tester);
    await tester.tapAt(const Offset(5, 5));
    await settle(tester);
    expect(await result, [""]);
  });

  testWidgets("the mobile banner stays closed", (tester) async {
    final state = await prepare(tester);
    await pumpPage(tester, const GoMobileBanner(), state, size: desktop);
    final design = Provider.of<DesignState>(tester.element(find.byType(GoMobileBanner)), listen: false);
    await tester.runAsync(() => design.updateGoMobileBannerDismissed(false));
    await settle(tester);
    await shoot(tester, "go_mobile_banner");
    await tester.tap(find.byTooltip(I18n.translate("dismissBannerForever")));
    await settle(tester);
    expect(find.text(I18n.translate("goMobile")), findsNothing);
    expect((await tester.runAsync(() => query("SELECT goMobileBannerDismissed FROM design")))!.single.values, [1]);
  });

  group("purchase", () {
    testWidgets("listens once, completes the purchase and stops when closed", (tester) async {
      final state = await prepare(tester);
      final store = FakeStore();
      await pumpPage(tester, InAppPurchaseScreen(store: store), state);
      expect(store.restores, 1);
      final buy = I18n.translate("upgradeNow", placeholders: {"price": "4,99 €"});
      for (final status in [PurchaseStatus.canceled, PurchaseStatus.error]) {
        await tester.ensureVisible(find.text(buy));
        await tester.tap(find.text(buy));
        await settle(tester);
        store.send(status);
        await settle(tester);
      }
      expect(find.text(I18n.translate("purchaseFailed")), findsOneWidget);
      expect(state.settings.isPro, isFalse);
      store.completed.clear();
      store.send(PurchaseStatus.purchased);
      await settle(tester, rounds: 40);
      expect(store.completed, hasLength(1), reason: "one listener, even after two attempts");
      expect(store.buys, 2);
      expect(state.settings.isPro, isTrue);
      expect(find.text(I18n.translate("alreadyPurchased")), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(store.purchases.hasListener, isFalse);
    });

    testWidgets("no error grants Pro and no missing store takes it away", (tester) async {
      final state = await prepare(tester);
      final store = FakeStore();
      await pumpPage(tester, InAppPurchaseScreen(store: store), state);
      for (final status in [PurchaseStatus.pending, PurchaseStatus.canceled, PurchaseStatus.error]) {
        store.send(status);
        await settle(tester, rounds: 20);
        expect(state.settings.isPro, isFalse, reason: "$status");
      }
      store.purchases.addError("offline");
      await settle(tester);
      expect(state.settings.isPro, isFalse);
      expect(store.buys, 0);

      state.settings.isPro = true;
      await pumpPage(tester, InAppPurchaseScreen(key: UniqueKey(), store: FakeStore()..available = false), state);
      expect(state.settings.isPro, isTrue);
      expect(find.text(I18n.translate("alreadyPurchased")), findsOneWidget);
    });

    testWidgets("says when nothing can be restored or the store is missing", (tester) async {
      final state = await prepare(tester);
      final store = FakeStore();
      await pumpPage(tester, InAppPurchaseScreen(store: store), state);
      await tester.ensureVisible(find.text(I18n.translate("restorePurchase")));
      await tester.tap(find.text(I18n.translate("restorePurchase")));
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 500));
      expect(store.restores, 2);
      expect(find.text(I18n.translate("restoreNothingFound")), findsOneWidget);
      await pumpPage(tester, InAppPurchaseScreen(key: UniqueKey(), store: FakeStore()..available = false), state);
      expect(find.text(I18n.translate("storeUnavailable")), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
    });
  });

  testWidgets("the introduction sets the currency and can be finished or skipped", (tester) async {
    final state = await prepare(tester, sample: false);
    state.isSetupComplete = false;
    await pumpPage(tester, const AppSetupScreen(), state);
    await tapText(tester, "continue");
    await tapText(tester, "continue");
    await tester.tap(find.text("£"));
    await settle(tester);
    expect(state.settings.currency, "£");
    await tester.tap(find.byTooltip(I18n.translate("back")));
    await settle(tester);
    expect(find.text(I18n.translate("setupBackupTitle")), findsOneWidget);
    await tapText(tester, "skip");
    expect(state.isSetupComplete, isTrue);
  });
}
