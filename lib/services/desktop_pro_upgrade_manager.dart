import 'dart:async';
import 'dart:io' show Platform;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:windows_store/windows_store.dart';

class ProUpgradeManager {
  static final _productId = (Platform.isWindows) ? proVersionProductIdWindows : proVersionProductIdMac;
  final Logger _logger = Logger();
  final InAppPurchase? _store;
  final Duration restoreTimeout;

  /// [store] replaces the App Store in tests.
  ProUpgradeManager({InAppPurchase? store, this.restoreTimeout = const Duration(seconds: 30)}) : _store = store;

  InAppPurchase get _appStore => _store ?? InAppPurchase.instance;

  Future<void> ensureProUpgrade({
    required bool isProLocally,
    required BudgetState budgetState,
  }) async {
    try {
      if (Platform.isMacOS) {
        await upgradeWithAppStore(() => budgetState.updateIsDesktopPro(true));
      } else if (Platform.isWindows) {
        final result = await _buyOnWindows();
        await budgetState.updateIsDesktopPro(result);
      }
    } catch (e) {
      _logger.error("$e", tag: "desktopUpgrade");
    }
  }

  /// Restores an earlier purchase or, if there is none, starts a new one.
  Future<void> upgradeWithAppStore(Future<void> Function() unlock) async {
    if (!await _appStore.isAvailable()) throw Exception("App Store not available");

    _logger.debug("Restoring purchases", tag: "desktopUpgrade");
    final restored = await _awaitPurchase(unlock, _appStore.restorePurchases, isRestore: true);
    if (restored) return;

    _logger.debug("Executing purchases", tag: "desktopUpgrade");
    final products = await _appStore.queryProductDetails({_productId});
    if (products.productDetails.isEmpty) throw Exception("Product not found");
    await _awaitPurchase(unlock, () => _appStore.buyNonConsumable(
      purchaseParam: PurchaseParam(productDetails: products.productDetails.first),
    ));
  }

  /// Runs [action] and waits for its result. Returns whether Pro was unlocked;
  /// a cancelled or failed purchase ends the waiting as well.
  Future<bool> _awaitPurchase(Future<void> Function() unlock, Future<void> Function() action, {bool isRestore = false}) async {
    final completer = Completer<bool>();
    void finish(bool result) {
      if (!completer.isCompleted) completer.complete(result);
    }

    final subscription = _appStore.purchaseStream.listen(
      (purchases) async {
        // The store reports "nothing to restore" with an empty list.
        if (purchases.isEmpty && isRestore) finish(false);
        for (final purchase in purchases) {
          if (purchase.productID != _productId || purchase.status == PurchaseStatus.pending) continue;
          final success = purchase.status == PurchaseStatus.purchased || purchase.status == PurchaseStatus.restored;
          try {
            if (success) await unlock();
            if (purchase.pendingCompletePurchase) await _appStore.completePurchase(purchase);
          } catch (e) {
            _logger.error("Could not finish the purchase: $e", tag: "desktopUpgrade");
          }
          finish(success);
        }
      },
      onError: (error) {
        _logger.error("Error in purchase stream: $error", tag: "desktopUpgrade");
        finish(false);
      },
    );
    try {
      await action();
      if (!isRestore) return await completer.future;
      // Some systems never answer when there is nothing to restore.
      return await completer.future.timeout(restoreTimeout, onTimeout: () => false);
    } finally {
      await subscription.cancel();
    }
  }

  Future<bool> _buyOnWindows() async {
    final windowsStorePlugin = WindowsStoreApi();
    final license = await windowsStorePlugin.getAppLicenseAsync();

    _logger.debug(license.isActive.toString(), tag: "desktopUpgrade");
    _logger.debug(license.isTrial.toString(), tag: "desktopUpgrade");
    _logger.debug(license.skuStoreId.toString(), tag: "desktopUpgrade");
    _logger.debug(license.trialUniqueId.toString(), tag: "desktopUpgrade");
    _logger.debug(license.trialTimeRemaining.toString(), tag: "desktopUpgrade");
    
    if (license.isTrial){
      const url = proVersionWindowsPurchaseUrl;
      if (await canLaunchUrl(Uri.parse(url))) {
        await launchUrl(Uri.parse(url));
      }
    }
    return !license.isTrial;
  }
}
