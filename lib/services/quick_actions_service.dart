import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart'; // Mobile Widgets
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:tray_manager/tray_manager.dart'; // Desktop Tray

class QuickActionsService with TrayListener {
  static final QuickActionsService _instance = QuickActionsService._internal();
  late BudgetState _state;
  String? _menu;
  final _logger = Logger();
  factory QuickActionsService() => _instance;
  QuickActionsService._internal();

  void Function(String action)? _onActionSelected;

  Future<void> initIOS() async {
    await HomeWidget.setAppGroupId(iosAppGroupId);
    _logger.debug("Initialized IOS App Group ID", tag: "quickActions");
  }

  Future<void> init(BudgetState state, {required void Function(String action) onActionSelected}) async {
    _onActionSelected = onActionSelected;
    _state = state;

    if (Platform.isAndroid || Platform.isIOS) {
      await _initMobile();
    } else if (Platform.isWindows || Platform.isMacOS) {
      await _initDesktop();
    } else {
      _logger.debug("QuickActions not supported on this platform.",  tag: "quickActions");
    }
  }

  Future<void> _initMobile() async {
    HomeWidget.registerInteractivityCallback(_backgroundCallback);

    final launchDetails = await HomeWidget.getWidgetData<String>('action');
    if (launchDetails != null && _onActionSelected != null) {
      _onActionSelected!(launchDetails);
    }

    _logger.debug("Mobile widgets initialized.",  tag: "quickActions");
  }

  // triggered on widget action
  @pragma('vm:entry-point')
  static Future<void> _backgroundCallback(Uri? uri) async {
    if (uri != null) {
      final action = uri.host; // e.g. myapp://new_expense
      _instance._onActionSelected?.call(action);
    }
  }

  Future<void> _initDesktop() async {
    trayManager.addListener(this);

    await trayManager.setIcon(
      Platform.isWindows ? 'assets/icons/pb_icon.ico' : 'assets/icons/logo.png',
    );

    await trayManager.setToolTip("Pure Budget");

    await _updateMenu();
    _state.addListener(_updateMenu);
    _logger.debug("Desktop tray initialized.",  tag: "quickActions");
  }

  /// Everything in the tray menu that can change while the app runs.
  @visibleForTesting
  static List<MenuItem> buildMenu(BudgetState state) => [
      MenuItem.submenu(
        key: 'new_expense', 
        label: I18n.translate('new'),
        submenu: Menu(
          items: [
            for (final c in state.bookableCategories) MenuItem(key: "new?${c.categoryId}", label: c.displayName),
          ],
        )
      ),
      if (state.settings.sharedDbUrl != "none")
      MenuItem(key: 'sync', label: I18n.translate("synchronize")),
      MenuItem(key: 'open_budget', label: I18n.translate("open")),
      MenuItem.separator(),
      MenuItem(key: 'exit', label: I18n.translate("exit")),
      if (kDebugMode)
      ... [
        MenuItem.separator(),
        MenuItem(key: 'direct?categoryId=-1&amount=10.0&description=Test expense from fast actions', label: "Test Direct Insert"),
      ]
  ];

  Future<void> _updateMenu() async {
    final items = buildMenu(_state);
    // the state changes far more often than the menu
    final signature = _signature(items);
    if (signature == _menu) return;
    _menu = signature;
    await trayManager.setContextMenu(Menu(items: items));
  }

  static String _signature(List<MenuItem> items) =>
    items.map((item) => "${item.key}=${item.label}[${_signature(item.submenu?.items ?? [])}]").join(";");

  @override
  void onTrayIconMouseDown() {
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayIconRightMouseDown() {
    trayManager.popUpContextMenu();
  }

  // triggered on menu selection
  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    if (_onActionSelected != null) {
      _onActionSelected!(menuItem.key ?? '');
    }
  }
}
