import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/helper/free_restrictions.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:provider/provider.dart';

class InAppPurchaseScreen extends StatefulWidget {
  /// The store of the platform unless given.
  final InAppPurchase? store;

  const InAppPurchaseScreen({super.key, this.store});

  static final productId = Platform.isAndroid ? proVersionProductIdAndroid : proVersionProductIdIos;

  @override
  State<InAppPurchaseScreen> createState() => _InAppPurchaseScreenState();
}

enum _Status { loading, ready, pending, failed }

class _InAppPurchaseScreenState extends State<InAppPurchaseScreen> {
  final _logger = Logger();
  late final BudgetState _budgetState = Provider.of<BudgetState>(context, listen: false);
  late bool _isPro = _budgetState.settings.isPro;
  InAppPurchase? _store;
  StreamSubscription<List<PurchaseDetails>>? _purchases;

  /// Null while the store cannot sell it.
  ProductDetails? _product;
  _Status _status = _Status.loading;
  bool _restoring = false;

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void dispose() {
    _purchases?.cancel();
    super.dispose();
  }

  Future<void> _connect() async {
    try {
      final store = widget.store ?? InAppPurchase.instance;
      _purchases = store.purchaseStream.listen(_onPurchases, onError: (error) => _logger.error("Error in purchase stream: $error", tag: "purchase"));
      if (await store.isAvailable()) {
        _store = store;
        final response = await store.queryProductDetails({InAppPurchaseScreen.productId});
        _product = response.productDetails.firstOrNull;
        if (!_isPro && mounted) await store.restorePurchases();
      }
    } catch (e) {
      _logger.error("Store not available: $e", tag: "purchase");
    }
    if (mounted && _status == _Status.loading) setState(() => _status = _Status.ready);
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      if (purchase.productID != InAppPurchaseScreen.productId) continue;
      switch (purchase.status) {
        case PurchaseStatus.purchased || PurchaseStatus.restored:
          await _budgetState.updateIsPro(true);
          // the stores refund purchases that are never completed
          if (purchase.pendingCompletePurchase) await _store?.completePurchase(purchase);
          if (mounted) {
            setState(() {
              _isPro = true;
              _status = _Status.ready;
            });
          }
        case PurchaseStatus.pending:
          if (mounted) setState(() => _status = _Status.pending);
        case PurchaseStatus.error:
          _logger.warning("Purchase failed: ${purchase.error?.message}", tag: "purchase");
          if (purchase.pendingCompletePurchase) await _store?.completePurchase(purchase);
          if (mounted) setState(() => _status = _Status.failed);
        case PurchaseStatus.canceled:
          if (purchase.pendingCompletePurchase) await _store?.completePurchase(purchase);
          if (mounted) setState(() => _status = _Status.ready);
      }
    }
  }

  Future<void> _buy() async {
    setState(() => _status = _Status.pending);
    try {
      // the result arrives in _onPurchases
      final sent = await _store!.buyNonConsumable(purchaseParam: PurchaseParam(productDetails: _product!));
      if (!sent && mounted) setState(() => _status = _Status.failed);
    } catch (e) {
      _logger.error("Purchase could not be started: $e", tag: "purchase");
      if (mounted) setState(() => _status = _Status.failed);
    }
  }

  Future<void> _restore() async {
    setState(() => _restoring = true);
    try {
      await _store!.restorePurchases();
      // a purchase that was found arrives in _onPurchases shortly after
      await Future.delayed(const Duration(seconds: 2));
      if (mounted && !_isPro) context.showSnackBar("restoreNothingFound");
    } catch (e) {
      _logger.error("Error restoring purchases: $e", tag: "purchase");
      if (mounted) context.showSnackBar("storeUnavailable");
    }
    if (mounted) setState(() => _restoring = false);
  }

  List<(IconData, String)> get _benefits {
    // one translated list with a line per benefit
    final lines = I18n.translate("benefitList", placeholders: {"maxPro": "$maxProRanges", "maxFree": "$maxFreeRanges"}).split("\n");
    const icons = [Icons.block_rounded, Icons.category_rounded, Icons.autorenew_rounded, Icons.history_rounded];
    return [
      for (final (index, line) in lines.indexed)
        (icons.elementAtOrNull(index) ?? Icons.check_rounded, line.replaceFirst(RegExp(r"^\s*[-\u2013\u2022]\s*"), "")),
      (Icons.event_repeat_rounded, I18n.translate("proForecast")),
      (Icons.rule_rounded, I18n.translate("proRules")),
      (Icons.document_scanner_rounded, I18n.translate("receiptScanner")),
      (Icons.picture_as_pdf_rounded, I18n.translate("exportPdf")),
      (Icons.palette_rounded, I18n.translate("settingsCategoryAppearance")),
    ];
  }

  Widget _message(String key, {bool error = false}) => Text(
    I18n.translate(key),
    textAlign: TextAlign.center,
    style: TextStyle(fontSize: 15, color: error ? context.pb.danger : context.pb.mute),
  );

  @override
  Widget build(BuildContext context) {
    final product = _product;
    final loading = _status == _Status.loading;
    final canBuy = _store != null && product != null;

    return Scaffold(
      appBar: AppBar(title: Text(I18n.translate("inappPurchase"))),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  Icon(_isPro ? Icons.verified_rounded : Icons.workspace_premium_rounded, size: 56, color: context.pb.accent),
                  Text(
                    I18n.translate(_isPro ? "alreadyPurchased" : "benefits"),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                  PBCard(
                    margin: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final (icon, text) in _benefits)
                          ListTile(leading: Icon(icon, color: context.pb.accent), title: Text(text, style: const TextStyle(fontSize: 16))),
                      ],
                    ),
                  ),
                  if (!_isPro) ...[
                    if (loading) const Center(child: CircularProgressIndicator()),
                    if (!loading && !canBuy) _message("storeUnavailable"),
                    if (_status == _Status.pending) _message("purchasePending"),
                    if (_status == _Status.failed) _message("purchaseFailed", error: true),
                    if (canBuy)
                      FilledButton(
                        onPressed: _status == _Status.pending || loading ? null : _buy,
                        child: Text(I18n.translate("upgradeNow", placeholders: {"price": product.price}), textAlign: TextAlign.center),
                      ),
                    if (_store != null)
                      TextButton(onPressed: _restoring || loading ? null : _restore, child: Text(I18n.translate("restorePurchase"))),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
