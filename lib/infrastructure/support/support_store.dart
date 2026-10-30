import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';

import '../../core/support/support_config.dart';

enum SupportStoreStatus {
  loading,
  unavailable,
  ready,
  pending,
  purchased,
  failed,
}

abstract interface class SupportStore implements Listenable {
  SupportStoreStatus get status;
  String? priceFor(SupportItem item);
  Future<void> initialize();
  Future<void> buy(SupportItem item);
  Future<void> retry();
}

/// App-lifetime listener: purchases can finish after the support route closes.
final class PlaySupportStore extends ChangeNotifier implements SupportStore {
  PlaySupportStore(
    this.config, {
    InAppPurchase? billing,
    Future<void> Function(PurchaseDetails)? consume,
  }) {
    _consume = consume;
    _billing = billing;
  }
  static final instance = PlaySupportStore(SupportConfig.fromEnvironment());
  final SupportConfig config;
  InAppPurchase? _billing;
  InAppPurchase get billing => _billing ??= InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _subscription;
  Future<void>? _initializing;
  final _products = <SupportItem, ProductDetails>{};
  Future<void> Function(PurchaseDetails)? _consume;
  Future<void> _queue = Future.value();
  final _processed = <String>{};
  bool _disposed = false;
  @override
  SupportStoreStatus status = SupportStoreStatus.loading;
  @override
  String? priceFor(SupportItem item) => _products[item]?.price;

  Future<void> _consumePurchase(PurchaseDetails purchase) async {
    if (_consume != null) return _consume!(purchase);
    final result = await billing
        .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>()
        .consumePurchase(purchase);
    if (result.responseCode != BillingResponse.ok) {
      throw StateError('Unable to consume purchase: ${result.responseCode}');
    }
  }

  @override
  Future<void> initialize() {
    if (_products.isNotEmpty) return Future.value();
    return _initializing ??= _initialize().whenComplete(
      () => _initializing = null,
    );
  }

  Future<void> _initialize() async {
    _set(SupportStoreStatus.loading);
    final ids = SupportItem.values
        .map(config.idFor)
        .where((id) => id.isNotEmpty)
        .toSet();
    if (!config.showPlay ||
        ids.isEmpty ||
        !config.validProducts ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      _set(SupportStoreStatus.unavailable);
      return;
    }
    try {
      _subscription ??= billing.purchaseStream.listen((items) {
        _queue = _queue.then((_) => _purchases(items)).catchError((Object _) {
          _set(SupportStoreStatus.failed);
        });
      }, onError: (Object _) => _set(SupportStoreStatus.failed));
      if (!await billing.isAvailable()) {
        _set(SupportStoreStatus.unavailable);
        return;
      }
      final response = await billing.queryProductDetails(ids);
      if (response.error != null || response.productDetails.isEmpty) {
        _set(SupportStoreStatus.unavailable);
        return;
      }
      for (final product in response.productDetails) {
        for (final item in SupportItem.values) {
          if (config.idFor(item) == product.id) _products[item] = product;
        }
      }
      _set(SupportStoreStatus.ready);
      await billing.restorePurchases();
    } catch (_) {
      _set(SupportStoreStatus.failed);
    }
  }

  Future<void> _purchases(List<PurchaseDetails> items) async {
    for (final item in items) {
      final matches = SupportItem.values.where(
        (type) =>
            config.idFor(type).isNotEmpty &&
            config.idFor(type) == item.productID,
      );
      if (matches.isEmpty) continue;
      final token = item.verificationData.serverVerificationData;
      final key = token.isNotEmpty ? token : item.purchaseID;
      if (key != null && _processed.contains(key)) continue;
      switch (item.status) {
        case PurchaseStatus.pending:
          _set(SupportStoreStatus.pending);
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          _set(SupportStoreStatus.pending);
          try {
            // Pure support: no entitlement is granted. Acknowledge before
            // consuming so failures remain recoverable from owned purchases.
            if (item.pendingCompletePurchase) {
              await billing.completePurchase(item);
            }
            await _consumePurchase(item);
            if (key != null) _processed.add(key);
            _set(SupportStoreStatus.purchased);
          } catch (_) {
            _set(SupportStoreStatus.failed);
          }
        case PurchaseStatus.canceled:
          _set(SupportStoreStatus.ready);
        case PurchaseStatus.error:
          _set(SupportStoreStatus.failed);
      }
    }
  }

  @override
  Future<void> buy(SupportItem item) async {
    final product = _products[item];
    if (product == null ||
        status == SupportStoreStatus.pending ||
        status == SupportStoreStatus.loading ||
        status == SupportStoreStatus.failed) {
      return;
    }
    _set(SupportStoreStatus.pending);
    try {
      if (!await billing.buyConsumable(
        autoConsume: false,
        purchaseParam: PurchaseParam(productDetails: product),
      )) {
        _set(SupportStoreStatus.ready);
      }
    } catch (_) {
      _set(SupportStoreStatus.failed);
    }
  }

  @override
  Future<void> retry() async {
    if (status == SupportStoreStatus.pending ||
        status == SupportStoreStatus.loading) {
      return;
    }
    _products.clear();
    await initialize();
  }

  void _set(SupportStoreStatus value) {
    if (_disposed) return;
    status = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
