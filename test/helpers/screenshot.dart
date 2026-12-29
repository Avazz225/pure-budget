/// Renders a page with real fonts and sample data and saves it as a PNG, to
/// look at it without a device.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:provider/provider.dart';

const phone = Size(393, 852);
const smallPhone = Size(320, 640);
const desktop = Size(1280, 800);

bool _fontsLoaded = false;

/// A font with the characters that Roboto lacks, like the arrow of a transfer.
/// Only set for the store images.
final _symbols = Platform.environment["PB_SYMBOLS"];

Future<void> loadFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  // PB_FONTS replaces Roboto for scripts it does not have
  final dir = Platform.environment["PB_FONTS"] ?? "${Platform.environment["FLUTTER_ROOT"]}/bin/cache/artifacts/material_fonts";
  Future<ByteData> read(String name) async => ByteData.sublistView(await File("$dir/$name").readAsBytes());
  final text = FontLoader("Roboto");
  for (final weight in ["Regular", "Medium", "Bold"]) {
    text.addFont(read("Roboto-$weight.ttf"));
  }
  await text.load();
  if (_symbols != null) {
    await (FontLoader("Symbols")..addFont(File(_symbols!).readAsBytes().then(ByteData.sublistView))).load();
  }
  await (FontLoader("MaterialIcons")..addFont(read("MaterialIcons-Regular.otf"))).load();
}

DesignState testDesign() => DesignState.initialize(
  layoutMainVertical: true, categoryMainStyle: 0, addExpenseStyle: 1, arcStyle: 0, arcPercent: 50, arcWidth: .8, arcSegmentsRounded: true,
  dialogSolidBackground: true, appBackgroundSolid: true, appBackground: 0, customBackgroundBlur: false, customBackgroundPath: "none",
  mainMenuStyle: 0, blurIntensity: .1, customGradient: "{}", intervalStyle: 0, goMobileBannerDismissed: true, liquidGlassMode: false, navBarStyle: 0,
);

/// Pumps [page] inside the app theme. Overflows fail the test on their own.
Future<void> pumpPage(WidgetTester tester, Widget page, BudgetState state, {Size size = phone, Brightness brightness = Brightness.light, double textScale = 1, TargetPlatform platform = TargetPlatform.android, String language = "de"}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await loadFonts();
    await I18n.load(language);
  });
  final base = pbTheme(brightness).copyWith(platform: platform);
  final theme = _symbols == null ? base : base.copyWith(textTheme: base.textTheme.apply(fontFamilyFallback: ["Symbols"]));
  await tester.pumpWidget(RepaintBoundary(
    key: const ValueKey("shot"),
    child: MultiProvider(
      providers: [
        ChangeNotifierProvider<BudgetState>.value(value: state),
        ChangeNotifierProvider<DesignState>(create: (_) => testDesign()),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        locale: Locale(language.split("_").first),
        supportedLocales: I18n.getLocales(),
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)), child: child!),
        home: Scaffold(body: page),
      ),
    ),
  ));
  // queries run on the real event loop
  for (int i = 0; i < 4; i++) {
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

/// Writes a PNG to $PB_SHOTS/[name].png, does nothing when PB_SHOTS is unset.
Future<void> shoot(WidgetTester tester, String name) async {
  final dir = Platform.environment["PB_SHOTS"];
  if (dir == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey("shot")));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File("$dir/$name.png").writeAsBytes(bytes!.buffer.asUint8List());
  });
}
