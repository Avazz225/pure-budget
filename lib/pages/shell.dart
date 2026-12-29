import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/pages/accounts_page.dart';
import 'package:jne_household_app/pages/bookings_page.dart';
import 'package:jne_household_app/pages/overview_page.dart';
import 'package:jne_household_app/pages/planning_page.dart';
import 'package:jne_household_app/pages/quick_add.dart';
import 'package:jne_household_app/pages/stats_page.dart';
import 'package:jne_household_app/screens_mobile/mobile_in_app_purchase.dart';
import 'package:jne_household_app/screens_shared/settings.dart';
import 'package:jne_household_app/services/app_tour.dart';
import 'package:jne_household_app/services/desktop_pro_upgrade_manager.dart';
import 'package:jne_household_app/widgets_desktop/go_mobile_banner.dart';
import 'package:jne_household_app/widgets_mobile/banner_ad.dart';
import 'package:jne_household_app/widgets_shared/app_rating.dart';
import 'package:jne_household_app/widgets_shared/glass_surface.dart';
import 'package:jne_household_app/widgets_shared/pill_nav_bar.dart';
import 'package:jne_household_app/widgets_shared/tri_rhombus_icon.dart';
import 'package:provider/provider.dart';
import 'package:showcaseview/showcaseview.dart';

/// The destinations, in the same order everywhere.
enum ShellPage {
  overview("start", Icons.donut_small_outlined, Icons.donut_small_rounded),
  bookings("navBookings", Icons.receipt_long_outlined, Icons.receipt_long_rounded),
  planning("navPlanning", Icons.event_repeat_outlined, Icons.event_repeat_rounded),
  accounts("bankaccount", Icons.account_balance_wallet_outlined, Icons.account_balance_wallet_rounded),
  stats("statistics", Icons.bar_chart_outlined, Icons.bar_chart_rounded);

  const ShellPage(this.labelKey, this.icon, this.selectedIcon);

  final String labelKey;
  final IconData icon;
  final IconData selectedIcon;
}

/// True once Cmd/Ctrl+F was pressed. The bookings page focuses its search and
/// sets it back, both when it is created and when the value changes.
final bookingsSearchRequested = ValueNotifier<bool>(false);

final bool _isMobile = Platform.isAndroid || Platform.isIOS;

void openSettings(BuildContext context) =>
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));

/// Navigation around the five pages.
///
/// The pages run below the bottom navigation: their lists have to end with
/// `MediaQuery.paddingOf(context).bottom`.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  static AppShellState? maybeOf(BuildContext context) => context.findAncestorStateOfType<AppShellState>();

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> {
  final _pagesKey = GlobalKey();
  final _opened = {ShellPage.overview};
  ShellPage page = ShellPage.overview;
  bool _tourStarted = false;
  late final ShowcaseView _tour;

  @override
  void initState() {
    super.initState();
    _tour = ShowcaseView.register();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _tour.unregister();
    super.dispose();
  }

  void go(ShellPage target) {
    if (target == page) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      page = target;
      _opened.add(target);
    });
  }

  void _select(ShellPage target) {
    // tapping the overview again is the shortcut to the receipt scanner
    if (target == page && target == ShellPage.overview) {
      scanReceipt(context);
    } else {
      go(target);
    }
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final keyboard = HardwareKeyboard.instance;
    final pressed = _isApple(context) ? keyboard.isMetaPressed : keyboard.isControlPressed;
    // AltGr arrives as Ctrl+Alt
    if (!pressed || keyboard.isAltPressed || keyboard.isShiftPressed) return false;

    const digits = [PhysicalKeyboardKey.digit1, PhysicalKeyboardKey.digit2, PhysicalKeyboardKey.digit3, PhysicalKeyboardKey.digit4, PhysicalKeyboardKey.digit5];
    final digit = digits.indexOf(event.physicalKey);
    if (digit != -1) {
      go(ShellPage.values[digit]);
    } else if (event.logicalKey == LogicalKeyboardKey.keyN) {
      showQuickAdd(context);
    } else if (event.logicalKey == LogicalKeyboardKey.keyF) {
      go(ShellPage.bookings);
      bookingsSearchRequested.value = true;
    } else if (event.logicalKey == LogicalKeyboardKey.comma) {
      openSettings(context);
    } else {
      return false;
    }
    return true;
  }

  void _maybeStartTour(BudgetState state, bool visible) {
    if (state.settings.tourCompleted) {
      _tourStarted = false;
      return;
    }
    // a repeated tour waits until the settings are closed
    if (!_isMobile || _tourStarted || !visible) return;
    _tourStarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      go(ShellPage.overview);
      AppTour().startTour(context);
      state.updateTourCompleted(true);
    });
  }

  Widget _page(ShellPage p) => switch (p) {
    ShellPage.overview => const OverviewPage(),
    ShellPage.bookings => const BookingsPage(),
    ShellPage.planning => const PlanningPage(),
    ShellPage.accounts => const AccountsPage(),
    ShellPage.stats => const StatsPage(),
  };

  @override
  Widget build(BuildContext context) {
    // only what the frame shows, the pages listen on their own
    final (showAds, offerMobile, _) = context.select((BudgetState state) => (
      _isMobile && state.proStatusIsSet(inverted: true, ignoreDebugMode: true),
      !_isMobile && (kDebugMode || !state.proStatusIsSet() && !state.proStatusIsSet(desktop: true) && state.settings.sharedDbUrl == "none"),
      state.settings.tourCompleted,
    ));
    final design = context.watch<DesignState>();
    final wide = context.isWide;
    _maybeStartTour(context.read<BudgetState>(), ModalRoute.of(context)?.isCurrent ?? true);

    final pill = design.navBarStyle == 2 || (design.navBarStyle == 0 && _isApple(context));
    final showGoMobile = offerMobile && !design.goMobileBannerDismissed;
    final hasFab = !wide && !pill;

    void add() => showQuickAdd(context);
    void scan() => scanReceipt(context);
    Widget tourAdd(Widget child) => AppTour.step(stepKey: AppTour().keyAddExpense, titleKey: "tourAddTitle", descKey: "tourAddDesc", tooltipPosition: TooltipPosition.top, child: child);

    final pages = KeyedSubtree(
      key: _pagesKey,
      child: IndexedStack(
        index: page.index,
        sizing: StackFit.expand,
        children: [
          for (final p in ShellPage.values)
            if (_opened.contains(p))
              TickerMode(
                enabled: p == page,
                child: ExcludeFocus(excluding: p != page, child: _PageScope(page: p, child: _PausedWhileHidden(visible: p == page, child: _page(p)))),
              )
            else
              const SizedBox.shrink(),
        ],
      ),
    );

    Widget body = SafeArea(bottom: false, left: !wide, child: pages);
    if (wide) {
      body = Row(children: [
        _Sidebar(page: page, onSelect: go),
        VerticalDivider(width: 1, color: context.pb.line),
        Expanded(child: body),
      ]);
    }

    Widget? navigation;
    if (!wide) {
      navigation = pill
        ? PillNavigation(page: page, onSelect: _select, addButton: tourAdd(PillAddButton(onTap: add, onLongPress: scan)))
        : BarNavigation(page: page, onSelect: _select);
      // the banner below already keeps clear of the home indicator
      if (showAds) navigation = MediaQuery.removePadding(context: context, removeBottom: true, child: navigation);
    }

    final shell = Scaffold(
      backgroundColor: design.appBackgroundSolid ? null : context.pb.bg.withValues(alpha: .5),
      extendBody: true,
      body: _FabPadding(enabled: hasFab, child: body),
      floatingActionButton: !hasFab ? null : tourAdd(GestureDetector(
        onLongPress: scan,
        child: design.addExpenseStyle == 0
          ? FloatingActionButton(onPressed: add, tooltip: I18n.translate("newExpense"), child: const Icon(Icons.add_rounded))
          : FloatingActionButton.extended(
              onPressed: add,
              icon: const Icon(Icons.add_rounded),
              label: Text(I18n.translate("expense"), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
      )),
      bottomNavigationBar: (navigation == null && !showAds && !showGoMobile) ? null : Column(
        mainAxisSize: MainAxisSize.min,
        children: [?navigation, if (showAds) const MainBanner(), if (showGoMobile) const GoMobileBanner()],
      ),
    );

    final dark = Theme.brightnessOf(context) == Brightness.dark;
    final app = AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(statusBarColor: Colors.transparent),
      child: design.appBackgroundSolid ? shell : _TranslucentTheme(child: shell),
    );
    return _isMobile ? RateAppLauncher(child: app) : app;
  }
}

bool _isApple(BuildContext context) => switch (Theme.of(context).platform) {
  TargetPlatform.iOS || TargetPlatform.macOS => true,
  _ => false,
};

/// Lets cards show some of the background image. Dialogs and sheets keep their
/// solid colors, those come from the theme of the app.
class _TranslucentTheme extends StatefulWidget {
  final Widget child;

  const _TranslucentTheme({required this.child});

  @override
  State<_TranslucentTheme> createState() => _TranslucentThemeState();
}

class _TranslucentThemeState extends State<_TranslucentTheme> {
  late ThemeData _data;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = context.pb;
    _data = Theme.of(context).copyWith(extensions: [
      PBColors(
        bg: c.bg, surface: c.surface.withValues(alpha: .8), ink: c.ink, mute: Color.lerp(c.mute, c.ink, .4)!, line: c.line,
        track: c.track, accent: c.accent, onAccent: c.onAccent, soft: c.soft, onSoft: c.onSoft, danger: c.danger,
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) => Theme(data: _data, child: widget.child);
}

/// Keeps a hidden page from rebuilding with every change of the budget. It
/// catches up once it is shown again.
class _PausedWhileHidden extends StatefulWidget {
  final bool visible;
  final Widget child;

  const _PausedWhileHidden({required this.visible, required this.child});

  @override
  State<_PausedWhileHidden> createState() => _PausedWhileHiddenState();
}

class _PausedWhileHiddenState extends State<_PausedWhileHidden> {
  InheritedContext<BudgetState?>? _provider;
  bool _missedChange = false;

  VoidCallback _listen(InheritedContext<BudgetState?> provider, BudgetState state) {
    _provider = provider;
    void onChange() => widget.visible ? provider.markNeedsNotifyDependents() : _missedChange = true;
    state.addListener(onChange);
    return () => state.removeListener(onChange);
  }

  @override
  void didUpdateWidget(_PausedWhileHidden old) {
    super.didUpdateWidget(old);
    if (widget.visible && _missedChange) {
      _missedChange = false;
      _provider?.markNeedsNotifyDependents();
    }
  }

  @override
  Widget build(BuildContext context) =>
    InheritedProvider<BudgetState>.value(value: context.read<BudgetState>(), startListening: _listen, child: widget.child);
}

/// Room for the floating button at the end of every list.
class _FabPadding extends StatelessWidget {
  final bool enabled;
  final Widget child;

  const _FabPadding({required this.enabled, required this.child});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(padding: media.padding.copyWith(bottom: media.padding.bottom + (enabled ? 80 : 12))),
      child: child,
    );
  }
}

/// Tells a [PageHeader] which page it belongs to.
class _PageScope extends InheritedWidget {
  final ShellPage page;

  const _PageScope({required this.page, required super.child});

  @override
  bool updateShouldNotify(_PageScope old) => old.page != page;
}

/// Title row of a page. The shell adds the sync state and the settings.
class PageHeader extends StatelessWidget {
  final String? title;

  /// Replaces [title], e.g. the account switcher of the overview.
  final Widget? leading;
  final List<Widget> actions;

  const PageHeader({super.key, this.title, this.leading, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final wide = context.isWide;
    final settings = _SettingsButton(
      // a tour step may exist only once
      tour: context.dependOnInheritedWidgetOfExactType<_PageScope>()?.page == ShellPage.overview,
    );
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(wide ? 22 : 16, wide ? 12 : 4, wide ? 22 : 6, wide ? 8 : 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: leading ?? FittedBox(
                fit: BoxFit.scaleDown,
                child: Semantics(header: true, child: Text(title ?? "", style: TextStyle(fontSize: wide ? 24 : 26, fontWeight: FontWeight.w700, letterSpacing: -.3))),
              ),
            ),
          ),
          ...actions,
          if (wide) const _AddButton() else ...[const SyncButton(), settings],
        ]),
      ),
    );
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton();

  @override
  Widget build(BuildContext context) {
    final button = FilledButton.icon(
      onPressed: () => showQuickAdd(context),
      icon: const Icon(Icons.add_rounded, size: 20),
      label: Text(I18n.translate("newExpense")),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 8),
      child: Tooltip(message: shortcutLabel(context, "N"), child: button),
    );
  }
}

/// "⌘N" or "Ctrl N".
String shortcutLabel(BuildContext context, String key) =>
  _isApple(context) ? "⌘$key" : "${I18n.language == "de" ? "Strg" : "Ctrl"} $key";

/// State of the sync, a tap syncs now. Takes no room without a shared database.
class SyncButton extends StatelessWidget {
  const SyncButton({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    if (state.settings.sharedDbUrl == "none") return const SizedBox.shrink();
    final (icon, text) = _syncInfo(state);
    return IconButton(
      icon: Icon(icon, size: 24, color: context.pb.mute),
      tooltip: text,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      onPressed: state.syncInProgress ? null : () => state.syncSharedDb(manual: true),
    );
  }
}

(IconData, String) _syncInfo(BudgetState state) {
  if (state.syncInProgress) return (Icons.cloud_sync_outlined, I18n.translate("syncRunning"));
  if (!state.sharedDbConnected) return (Icons.cloud_off_outlined, I18n.translate("syncOffline"));
  final last = DateTime.tryParse(state.settings.lastSync);
  if (last == null) return (Icons.cloud_done_outlined, I18n.translate("syncConnected"));
  final locale = I18n.getLocaleString();
  final time = DateUtils.isSameDay(last, DateTime.now()) ? DateFormat.Hm(locale).format(last) : DateFormat.MMMd(locale).format(last);
  return (Icons.cloud_done_outlined, I18n.translate("syncedAt", placeholders: {"time": time}));
}

/// Opens the settings. Without Pro it offers the upgrade as well.
class _SettingsButton extends StatelessWidget {
  final bool tour;

  const _SettingsButton({required this.tour});

  @override
  Widget build(BuildContext context) {
    final icon = Icon(Icons.settings_outlined, size: 24, color: context.pb.mute);
    final Widget button;
    if (_isMobile && context.watch<BudgetState>().proStatusIsSet(inverted: true)) {
      button = PopupMenuButton<VoidCallback>(
        icon: icon,
        tooltip: I18n.translate("settings"),
        onSelected: (action) => action(),
        itemBuilder: (_) => [
          PopupMenuItem(value: () => _openPurchase(context), child: Row(spacing: 8, children: [const _ProIcon(), Flexible(child: Text(I18n.translate("upgradeToPro")))])),
          PopupMenuItem(value: () => openSettings(context), child: Row(spacing: 8, children: [const Icon(Icons.settings_outlined, size: 20), Flexible(child: Text(I18n.translate("settings")))])),
        ],
      );
    } else {
      button = IconButton(icon: icon, tooltip: I18n.translate("settings"), constraints: const BoxConstraints(minWidth: 44, minHeight: 44), onPressed: () => openSettings(context));
    }
    if (!tour) return button;
    return AppTour.step(stepKey: AppTour().keySettingsMenu, titleKey: "tourSettingsTitle", descKey: "tourSettingsDesc", child: button);
  }
}

void _openPurchase(BuildContext context) =>
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InAppPurchaseScreen()));

class _ProIcon extends StatelessWidget {
  const _ProIcon();

  @override
  Widget build(BuildContext context) => TriRhombusIcon(
    gap: -2.5,
    size: 20,
    rotation: 90,
    colors: Theme.brightnessOf(context) == Brightness.dark ? [Colors.lightGreen, Colors.lightBlue, Colors.yellowAccent] : [Colors.pink, Colors.purple, Colors.deepOrange],
  );
}

class _Sidebar extends StatelessWidget {
  final ShellPage page;
  final ValueChanged<ShellPage> onSelect;

  const _Sidebar({required this.page, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final filter = state.settings.filterBudget;
    final canUpgrade = _isMobile ? state.proStatusIsSet(inverted: true) : !state.settings.isDesktopPro || kDebugMode;
    final (syncIcon, syncText) = _syncInfo(state);

    Widget account(String id, String name) => _SideItem(
      label: name,
      marked: filter == id,
      trailing: filter == id ? Icon(Icons.check_rounded, size: 18, color: context.pb.mute) : null,
      onTap: () => state.updateFilter(id),
    );

    final sidebar = Container(
      width: 232,
      color: context.pb.surface,
      child: SafeArea(
        right: false,
        child: CustomScrollView(
          primary: false,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(10, 12, 10, 0),
              sliver: SliverList.list(children: [
                for (final p in ShellPage.values)
                  _tourStep(p, _SideItem(icon: p == page ? p.selectedIcon : p.icon, label: I18n.translate(p.labelKey), selected: p == page, onTap: () => onSelect(p))),
                if (state.bankAccounts.length > 1) ...[
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(10, 18, 10, 4),
                    child: Text(I18n.translate("bankaccount"), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.pb.mute)),
                  ),
                  account("*", I18n.translate("allAcc")),
                  for (final acc in state.bankAccounts) account("${acc.id}", acc.name),
                ],
              ]),
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 16, 10, 10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (state.settings.sharedDbUrl != "none")
                      _SideItem(icon: syncIcon, label: syncText, onTap: state.syncInProgress ? null : () => state.syncSharedDb(manual: true)),
                    if (canUpgrade)
                      _SideItem(
                        leading: const _ProIcon(),
                        label: I18n.translate("upgradeToPro"),
                        onTap: () => _isMobile ? _openPurchase(context) : ProUpgradeManager().ensureProUpgrade(isProLocally: state.settings.isDesktopPro, budgetState: state),
                      ),
                    _tourStep(null, _SideItem(
                      icon: Icons.settings_outlined,
                      label: I18n.translate("settings"),
                      trailing: _isMobile ? null : Text(shortcutLabel(context, ","), style: TextStyle(fontSize: 12, color: context.pb.mute)),
                      onTap: () => openSettings(context),
                    )),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return glassCardActive(context)
      ? ClipRect(child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: sidebar))
      : sidebar;
  }

  /// [page] null stands for the settings.
  Widget _tourStep(ShellPage? page, Widget child) => switch (page) {
    ShellPage.overview => AppTour.step(stepKey: AppTour().keyBottomNavHome, titleKey: "tourHomeTitle", descKey: "tourHomeDesc", child: child),
    ShellPage.stats => AppTour.step(stepKey: AppTour().keyBottomNavStats, titleKey: "tourStatsTitle", descKey: "tourStatsDesc", child: child),
    null => AppTour.step(stepKey: AppTour().keySettingsMenu, titleKey: "tourSettingsTitle", descKey: "tourSettingsDesc", tooltipPosition: TooltipPosition.top, child: child),
    _ => child,
  };
}

class _SideItem extends StatelessWidget {
  final IconData? icon;
  final Widget? leading;
  final Widget? trailing;
  final String label;

  /// The page that is open.
  final bool selected;

  /// The account that is chosen, shown with a check mark only.
  final bool marked;
  final VoidCallback? onTap;

  const _SideItem({this.icon, this.leading, this.trailing, required this.label, this.selected = false, this.marked = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    // main menu style 1 ("transparent") outlines the open page instead of filling it
    final outlined = context.watch<DesignState>().mainMenuStyle == 1;
    final color = selected ? (outlined ? c.accent : c.onSoft) : c.ink;
    final leading = this.leading ?? (icon == null ? null : Icon(icon, size: 20, color: selected ? color : c.mute));
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        selected: selected || marked,
        button: true,
        child: Material(
          color: selected && !outlined ? c.soft : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: selected && outlined ? BorderSide(color: c.line) : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: _isMobile ? 44 : 38),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Row(spacing: 10, children: [
                  ?leading,
                  Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: color, fontWeight: selected || marked ? FontWeight.w600 : FontWeight.w400))),
                  ?trailing,
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
