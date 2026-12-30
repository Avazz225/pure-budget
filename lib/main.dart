// main.dart
// ignore_for_file: use_build_context_synchronously

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/services/notification_service.dart';
import 'package:jne_household_app/services/uri_handler.dart';
import 'package:jne_household_app/widgets_mobile/dialogs/age_verification_popup.dart';
import 'package:window_manager/window_manager.dart';
import 'package:jne_household_app/services/quick_actions_service.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/pages/quick_add.dart';
import 'package:jne_household_app/pages/shell.dart';
import 'package:jne_household_app/screens_shared/introduction.dart';
import 'package:jne_household_app/widgets_shared/app_background.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:provider/provider.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:jne_household_app/helper/app_lock.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/services/initialization_service.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:play_age_signals/play_age_signals.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();


Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isWindows || Platform.isMacOS) {
    await windowManager.ensureInitialized();
    await windowManager.setMinimumSize(const Size(900, 600));
  }

  // initialize logger
  final logger = Logger();
  await logger.init(minLevel: (kDebugMode) ? LogLevel.debug : LogLevel.error);
  final quickActions = QuickActionsService();
  if (Platform.isIOS) {
    await quickActions.initIOS();
  }

  // initialize app
  final initializationData = await InitializationService.initializeApp();
  logger.info("Initialization finished", tag: "init");
  logger.info("Initialize quick actions", tag: "quickActions");
  await quickActions.init(
    initializationData.budgetState,
    onActionSelected: (action) async {
      logger.debug("Action called: $action", tag: "quickActions");
      if (action.startsWith("new?")) {
        final catId = int.tryParse(action.substring(4));
        logger.debug("New expense for category: $catId", tag: "quickActions");
        if (Platform.isWindows || Platform.isMacOS) {
          // the tray also works while the window is hidden
          await windowManager.show();
          await windowManager.focus();
        }
        _openQuickAdd(initializationData.budgetState, catId);
      } else {
        switch (action) {
          case 'sync':
            logger.debug("Sync to remote", tag: "quickActions");
            initializationData.budgetState.syncSharedDb(manual: true);
            break;
          case 'open_budget':
            logger.debug("Open app", tag: "quickActions");
            await windowManager.ensureInitialized();
            await windowManager.show();
            await windowManager.focus();
            break;
          case 'exit':
            trayManager.destroy();
            exit(0);
          default:
            logger.warning("Unknown action: $action", tag: "quickActions");
        }
      }
    }
  );
  logger.info("Initialization of quick actions finished", tag: "quickActions");
  
  UriHandler().setupListener(initializationData.budgetState, initializationData.designState);

  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]).then((_) {
    runApp(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BudgetState>.value(
            value: initializationData.budgetState,
          ),
          ChangeNotifierProvider<DesignState>.value(
            value: initializationData.designState,
          ),
        ],
        child: HouseholdBudgetApp(lockApp: initializationData.budgetState.settings.lockApp),
      ),
    );
    // scheduling takes a while and must not delay the first frame
    WidgetsBinding.instance.addPostFrameCallback((_) => _initNotifications());
  });
}

/// Opens the entry sheet, after the first frame when the app has just started.
Future<void> _openQuickAdd(BudgetState state, int? categoryId) async {
  if (!state.isSetupComplete) return;
  await whenUnlocked();
  final context = navigatorKey.currentContext;
  if (context == null) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _openQuickAdd(state, categoryId));
  } else {
    showQuickAdd(context, categoryId: categoryId);
  }
}

Future<void> _initNotifications() async {
  if (Platform.isWindows) return;
  try {
    await NotificationService().init();
    if (kDebugMode) {
      await NotificationService().getPendingReminders();
    }
  } catch (e) {
    Logger().error("Could not initialize notifications: $e", tag: "notification");
  }
}

class HouseholdBudgetApp extends StatefulWidget {
  final bool lockApp;

  const HouseholdBudgetApp({super.key, required this.lockApp});

  @override
  State<HouseholdBudgetApp> createState() => _HouseholdBudgetAppState();
}


class _HouseholdBudgetAppState extends State<HouseholdBudgetApp> with WidgetsBindingObserver {
  bool _authenticating = false;
  /// The lock waits for the app to become active.
  bool _authenticateOnResume = false;
  /// Set once the user got past the lock; the app shell stays built from then on.
  bool _unlockedOnce = false;
  /// Locked again after the app was in the background, shown above every route.
  bool _relocked = false;
  DateTime? _backgroundSince;
  /// Short trips, like picking a file or signing in in the browser, keep the app open.
  static const _relockAfter = Duration(seconds: 30);

  bool get _lockEnabled =>
      (Platform.isAndroid || Platform.isIOS) &&
      Provider.of<BudgetState>(context, listen: false).settings.lockApp;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid || Platform.isIOS) {
      _initUserStatus();
    }
    WidgetsBinding.instance.addObserver(this);
    if (widget.lockApp) {
      // Asking before the first frame or while iOS still starts the app left
      // the screen white until the next touch.
      WidgetsBinding.instance.addPostFrameCallback((_) => _authenticateWhenActive());
    } else {
      _authenticate(false);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncAndRunJobs());
  }

  Future<void> _syncAndRunJobs() async {
    if (!mounted) return;
    try {
      await Provider.of<BudgetState>(context, listen: false).syncAndRunJobs();
    } catch (e, stack) {
      Logger().error("Could not sync or run jobs: $e\n$stack", tag: "background jobs");
    }
  }

  Future<void> _initUserStatus() async {
    final playAgeSignalsPlugin = PlayAgeSignals();
    if (kDebugMode) {
      await playAgeSignalsPlugin.setTestMode(true);
      await playAgeSignalsPlugin.setMockResult(
        AgeSignalsResult(status: AgeSignalsVerificationStatus.verified)
      );
    }
    try {
      final result = await playAgeSignalsPlugin.checkAgeSignals();
      Logger().debug('Status: ${result.status}', tag: 'age_signals');
      if (result.status == AgeSignalsVerificationStatus.supervisedApprovalDenied) {
        Logger().warning('User is underage. Blocking app.', tag: 'age_signals');
        ageVerificationStatus(navigatorKey.currentContext!, true);
      } else if (result.status == AgeSignalsVerificationStatus.supervisedApprovalPending) {
        Logger().info('Supervised approval is pending. Blocking app.', tag: 'age_signals');
        ageVerificationStatus(navigatorKey.currentContext!, false);
      } else if (result.status == AgeSignalsVerificationStatus.verified || 
                result.status == AgeSignalsVerificationStatus.supervised) {
        Logger().debug('User is verified', tag: 'age_signals');
      } else {
        Logger().error('Unhandeled age verification status: ${result.status}', tag: 'age_signals');
      }
    } on PlatformException catch (e) {
      Logger().error('Error: ${e.message}', tag: 'age_signals');
    }
  }


  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      if (_unlockedOnce && !_authenticating && _lockEnabled) _backgroundSince ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final since = _backgroundSince;
      _backgroundSince = null;
      if (since != null && _lockEnabled && DateTime.now().difference(since) >= _relockAfter) {
        appUnlocked.value = false;
        setState(() => _relocked = true);
        _authenticate(true);
      }
      if (_authenticateOnResume) {
        _authenticateOnResume = false;
        _authenticate(true);
      }
      // App kommt aus dem Hintergrund in den Vordergrund
      _syncAndRunJobs();
    }
  }

  void _authenticateWhenActive() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) {
      _authenticate(true);
    } else {
      _authenticateOnResume = true;
    }
  }

  Future<void> _authenticate(bool authRequired) async {
    if (_authenticating) return;
    _authenticating = true;
    final unlocked = !authRequired || await confirmIdentity();
    _authenticating = false;
    appUnlocked.value = unlocked;
    if (unlocked) {
      _unlockedOnce = true;
      _relocked = false;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final budgetState = Provider.of<BudgetState>(context);
    final designState = Provider.of<DesignState>(context);
    
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: I18n.translate("appTitle"),
      theme: pbTheme(Brightness.light),
      darkTheme: pbTheme(Brightness.dark),
      themeMode: designState.themeMode,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      locale: I18n.locale,
      supportedLocales: [I18n.locale],
      builder: (context, child) => _relocked
          ? Stack(children: [
              child!,
              Positioned.fill(child: ColoredBox(color: Theme.of(context).scaffoldBackgroundColor, child: _lockDialog())),
            ])
          : child!,
      home: budgetState.isSetupComplete ?
        (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux || defaultTargetPlatform == TargetPlatform.macOS) ?
        AppWithOptionalBackground(background: (designState.appBackgroundSolid) ? null : AppBackground(imagePath: designState.customBackgroundPath, gradientOption: designState.appBackground, blur: designState.customBackgroundBlur, blurIntensity: designState.blurIntensity, customGradient: designState.customGradient,), child: const AppShell())
        :
        (appUnlocked.value || _unlockedOnce) ?
        AppWithOptionalBackground(background: (designState.appBackgroundSolid) ? null : AppBackground(imagePath: designState.customBackgroundPath, gradientOption: designState.appBackground, blur: designState.customBackgroundBlur, blurIntensity: designState.blurIntensity, customGradient: designState.customGradient,), child: const AppShell())
        :
        _lockDialog()
        :
        const AppSetupScreen(),
    );
  }

  Widget _lockDialog() => AdaptiveAlertDialog(
    title: Text(I18n.translate("authRequired")),
    content: Text(I18n.translate("authTextApp", placeholders: {"appName": I18n.translate("appTitle")})),
    actions: [
      TextButton(
        onPressed: () => _authenticate(true),
        child: Text(I18n.translate("unlock")),
      ),
    ],
  );
}

class AppWithOptionalBackground extends StatelessWidget {
  final Widget child;
  final Widget? background;

  const AppWithOptionalBackground({
    super.key,
    required this.child,
    this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        if (background != null) background!,
        Positioned.fill(child: child),
      ],
    );
  }
}
