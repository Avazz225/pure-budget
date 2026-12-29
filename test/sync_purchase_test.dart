import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/services/desktop_pro_upgrade_manager.dart';

import 'helpers/test_database.dart';

class _FakeStore implements InAppPurchase {
  final _stream = StreamController<List<PurchaseDetails>>.broadcast();
  List<PurchaseDetails>? onRestore;
  void Function(StreamController<List<PurchaseDetails>> stream)? onBuy;
  int purchases = 0;
  int completed = 0;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _stream.stream;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    if (onRestore != null) _stream.add(onRestore!);
  }
  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> identifiers) async => ProductDetailsResponse(
    productDetails: [ProductDetails(id: identifiers.first, title: "", description: "", price: "", rawPrice: 1, currencyCode: "EUR")],
    notFoundIDs: [],
  );
  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    purchases++;
    onBuy?.call(_stream);
    return true;
  }
  @override
  Future<void> completePurchase(PurchaseDetails purchase) async => completed++;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError("${invocation.memberName}");
}

PurchaseDetails _purchase(PurchaseStatus status) => PurchaseDetails(
  productID: proVersionProductIdMac,
  verificationData: PurchaseVerificationData(localVerificationData: "", serverVerificationData: "", source: ""),
  transactionDate: null,
  status: status,
)..pendingCompletePurchase = true;

void main() {
  late _FakeStore store;
  int unlocked = 0;
  setUpAll(() async {
    await setUpTestDatabase(); // also starts the logger
    await tearDownTestDatabase();
  });
  setUp(() {
    store = _FakeStore();
    unlocked = 0;
  });
  Future<void> upgrade() => ProUpgradeManager(store: store, restoreTimeout: const Duration(milliseconds: 50))
      .upgradeWithAppStore(() async => unlocked++).timeout(const Duration(seconds: 5));

  test('an earlier purchase is restored without buying again', () async {
    store.onRestore = [_purchase(PurchaseStatus.restored)];
    await upgrade();
    expect([unlocked, store.purchases, store.completed], [1, 0, 1]);
  });

  for (final answer in [<PurchaseDetails>[], null]) {
    test('nothing to restore (${answer == null ? 'no answer' : 'empty answer'}) leads to one purchase', () async {
      store.onRestore = answer;
      store.onBuy = (stream) => stream
        ..add([_purchase(PurchaseStatus.pending)])
        ..add([_purchase(PurchaseStatus.purchased)]);
      await upgrade();
      expect([unlocked, store.purchases, store.completed], [1, 1, 1]);
    });
  }

  test('a cancelled or failed purchase ends without unlocking', () async {
    store.onRestore = [];
    store.onBuy = (stream) => stream.add([_purchase(PurchaseStatus.canceled)]);
    await upgrade();
    store.onBuy = (stream) => stream.addError(StateError("store"));
    await upgrade();
    expect([unlocked, store.purchases], [0, 2]);
  });
}
