import 'package:flutter/material.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/pages/shell.dart';
import 'package:showcaseview/showcaseview.dart';

/// Singleton that holds all GlobalKeys and triggers the in-app spotlight tour.
///
/// The app shell registers the ShowcaseView. Wrap a widget with [step] to make
/// it part of the tour; each key may be in the tree only once.
class AppTour {
  static final AppTour _instance = AppTour._internal();
  factory AppTour() => _instance;
  AppTour._internal();

  // ── Keys for each tour step ────────────────────────────────────────────────
  final keyBudgetSummary  = GlobalKey();
  final keyAddExpense     = GlobalKey();
  final keyBottomNavStats = GlobalKey();
  final keyBottomNavHome  = GlobalKey();
  final keySettingsMenu   = GlobalKey();

  /// Starts the tour with the steps that are on screen. Call after the
  /// ShowcaseView is registered.
  void startTour(BuildContext context) {
    ShowcaseView.get().startShowCase([
      for (final key in [keyBudgetSummary, keyAddExpense, keyBottomNavHome, keyBottomNavStats, keySettingsMenu])
        if (key.currentContext != null) key,
    ]);
  }

  /// Makes [child] a step with translated title and description. Outside of the
  /// app shell there is no tour and [child] stays as it is.
  static Widget step({
    required GlobalKey stepKey,
    required String titleKey,
    required String descKey,
    required Widget child,
    TooltipPosition tooltipPosition = TooltipPosition.bottom,
  }) {
    return Builder(
      builder: (context) => AppShell.maybeOf(context) == null ? child : Showcase(
        key: stepKey,
        title: I18n.translate(titleKey),
        description: I18n.translate(descKey),
        tooltipPosition: tooltipPosition,
        targetShapeBorder: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
        child: child,
      ),
    );
  }
}
