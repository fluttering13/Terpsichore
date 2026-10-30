import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:terpsichore/core/support/support_config.dart';
import 'package:terpsichore/infrastructure/support/support_store.dart';

class FakeBilling implements InAppPurchase {
  final events = StreamController<List<PurchaseDetails>>.broadcast();
  final completed = <String>[];
  final bought = <String>[];
  final consumed = <String>[];
  bool consumeFails = false;
  Set<String> missing = {};
  Future<void> consume(PurchaseDetails p) async {
    if (consumeFails) throw StateError('offline');
    consumed.add(p.productID);
  }

  Set<String>? queried;
  int restores = 0;
  bool acknowledgeFails = false;
  bool available = true;
  bool buyAccepted = true;
  bool buyFails = false;
  bool queryFails = false;
  int queries = 0;
  @override
  Stream<List<PurchaseDetails>> get purchaseStream => events.stream;
  @override
  Future<bool> isAvailable() async => available;
  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids) async {
    queried = ids;
    queries++;
    if (queryFails) throw StateError('offline');
    return ProductDetailsResponse(
      productDetails: [
        for (final id in ids.where((id) => !missing.contains(id)))
          ProductDetails(
            id: id,
            title: id,
            description: id,
            price: 'NT\$${id.substring(4)}.00',
            rawPrice: double.parse(id.substring(4)),
            currencyCode: 'TWD',
          ),
      ],
      notFoundIDs: [],
    );
  }

  @override
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  }) async {
    expect(autoConsume, isFalse);
    bought.add(purchaseParam.productDetails.id);
    if (buyFails) throw StateError('billing disconnected');
    return buyAccepted;
  }

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    restores++;
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async {
    if (acknowledgeFails) throw StateError('offline');
    completed.add(purchase.productID);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late FakeBilling billing;
  late PlaySupportStore store;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    billing = FakeBilling();
    store = PlaySupportStore(
      const SupportConfig(
        tip50ProductId: 'tip_50',
        tip300ProductId: 'tip_300',
        tip1000ProductId: 'tip_1000',
      ),
      billing: billing,
      consume: billing.consume,
    );
  });
  tearDown(() async {
    store.dispose();
    await billing.events.close();
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> emit(
    String id,
    PurchaseStatus status, {
    bool complete = false,
    String token = 'token',
  }) async {
    final purchase = PurchaseDetails(
      productID: id,
      verificationData: PurchaseVerificationData(
        localVerificationData: '',
        serverVerificationData: token,
        source: 'google_play',
      ),
      transactionDate: '1',
      status: status,
    )..pendingCompletePurchase = complete;
    billing.events.add([purchase]);
    await Future<void>.delayed(Duration.zero);
  }

  test('queries three live prices and blocks concurrent checkout', () async {
    await store.initialize();
    expect(billing.queried, {'tip_50', 'tip_300', 'tip_1000'});
    expect(store.priceFor(SupportItem.tip50), 'NT\$50.00');
    await store.buy(SupportItem.tip300);
    await store.buy(SupportItem.tip50);
    expect(billing.bought, ['tip_300']);
  });

  test('completed support is consumed and can be purchased again', () async {
    await store.initialize();
    await store.buy(SupportItem.tip50);
    await emit('tip_50', PurchaseStatus.purchased, complete: true);
    expect(billing.completed, ['tip_50']);
    expect(billing.consumed, ['tip_50']);
    expect(store.status, SupportStoreStatus.purchased);
    await emit('tip_50', PurchaseStatus.purchased, complete: true);
    expect(billing.consumed, ['tip_50'], reason: 'Duplicate event is ignored');
    await store.buy(SupportItem.tip50);
    await emit(
      'tip_50',
      PurchaseStatus.purchased,
      complete: true,
      token: 'second',
    );
    expect(billing.bought, ['tip_50', 'tip_50']);
    expect(billing.consumed, ['tip_50', 'tip_50']);
  });

  test(
    'pending, canceled, failed and unknown purchases are not consumed',
    () async {
      await store.initialize();
      for (final status in [
        PurchaseStatus.pending,
        PurchaseStatus.canceled,
        PurchaseStatus.error,
      ]) {
        await emit('tip_50', status);
        expect(billing.consumed, isEmpty);
      }
      await emit('unknown', PurchaseStatus.purchased, complete: true);
      expect(billing.completed, isEmpty);
    },
  );

  test(
    'failed consumption blocks checkout until retry recovers transaction',
    () async {
      await store.initialize();
      billing.consumeFails = true;
      await emit('tip_50', PurchaseStatus.purchased, complete: true);
      expect(store.status, SupportStoreStatus.failed);
      await store.buy(SupportItem.tip50);
      expect(billing.bought, isEmpty);
      billing.consumeFails = false;
      await store.retry();
      expect(billing.restores, 2);
      await emit('tip_50', PurchaseStatus.restored);
      expect(billing.consumed, ['tip_50']);
      expect(store.status, SupportStoreStatus.purchased);
    },
  );

  test(
    'failed acknowledgement does not consume and retries on redelivery',
    () async {
      await store.initialize();
      billing.acknowledgeFails = true;
      await emit('tip_50', PurchaseStatus.purchased, complete: true);
      expect(billing.consumed, isEmpty);
      expect(store.status, SupportStoreStatus.failed);
      billing.acknowledgeFails = false;
      await emit('tip_50', PurchaseStatus.restored, complete: true);
      expect(billing.consumed, ['tip_50']);
    },
  );

  test(
    'missing products stay disabled while available products work',
    () async {
      billing.missing = {'tip_300', 'tip_1000'};
      await store.initialize();
      expect(store.priceFor(SupportItem.tip300), isNull);
      await store.buy(SupportItem.tip300);
      expect(billing.bought, isEmpty);
      await store.buy(SupportItem.tip50);
      expect(billing.bought, ['tip_50']);
    },
  );

  test('empty and duplicate IDs do not query billing', () async {
    for (final config in [
      const SupportConfig(),
      const SupportConfig(tip50ProductId: 'same', tip300ProductId: 'same'),
    ]) {
      final other = PlaySupportStore(config, billing: billing);
      await other.initialize();
      expect(other.status, SupportStoreStatus.unavailable);
      other.dispose();
    }
    expect(billing.queried, isNull);
  });

  test(
    'offline queries recover; concurrent initialization is shared',
    () async {
      billing.queryFails = true;
      await Future.wait([store.initialize(), store.initialize()]);
      expect(billing.queries, 1);
      expect(store.status, SupportStoreStatus.failed);
      billing.queryFails = false;
      await store.retry();
      expect(store.status, SupportStoreStatus.ready);
    },
  );

  test(
    'rejected checkout releases pending state and errors allow retry',
    () async {
      await store.initialize();
      billing.buyAccepted = false;
      await store.buy(SupportItem.tip50);
      expect(store.status, SupportStoreStatus.ready);
      billing.buyFails = true;
      await store.buy(SupportItem.tip50);
      expect(store.status, SupportStoreStatus.failed);
      expect(billing.consumed, isEmpty);
    },
  );
}
