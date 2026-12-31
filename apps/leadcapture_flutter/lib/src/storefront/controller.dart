import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api.dart';

abstract interface class ShoppingStore {
  Future<Map<String, int>> read(String key);
  Future<void> write(String key, Map<String, int> lines);
}

class SecureShoppingStore implements ShoppingStore {
  const SecureShoppingStore();
  static const _storage = FlutterSecureStorage();
  String _key(String key) => 'lc.public.cart.v1.$key';
  @override
  Future<Map<String, int>> read(String key) async {
    try {
      final raw = jsonDecode(await _storage.read(key: _key(key)) ?? '{}');
      if (raw is! Map) return {};
      return {
        for (final e in raw.entries.take(12))
          if (e.key is String &&
              e.value is int &&
              e.value >= 1 &&
              e.value <= 20)
            e.key as String: e.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> write(String key, Map<String, int> lines) =>
      _storage.write(key: _key(key), value: jsonEncode(lines));
}

class ShopController extends ChangeNotifier {
  ShopController(this.backend, this.store, this.slug);
  final StorefrontBackend backend;
  final ShoppingStore store;
  final String slug;
  StoreCatalog? data;
  bool loading = true;
  String? error;
  bool disposed = false;
  bool _restored = false;
  String? _loadedStoreId;
  Future<void> _writes = Future.value();
  bool _fetching = false;
  final Map<String, int> _cart = {};
  Map<String, int> get cart => Map.unmodifiable(_cart);
  int get count => _cart.values.fold(0, (a, b) => a + b);
  int get subtotal =>
      _cart.entries.fold(0, (a, e) => a + (find(e.key)?.price ?? 0) * e.value);
  StoreProduct? find(String id) =>
      data?.products.where((p) => p.id == id).firstOrNull;
  StoreProduct? bySlug(String slug) =>
      data?.products.where((p) => p.slug == slug).firstOrNull;
  Future<void> load() async {
    if (_fetching || disposed) return;
    _fetching = true;
    loading = true;
    error = null;
    _notify();
    try {
      final next = await backend.catalog(slug);
      if (disposed) return;
      if (_loadedStoreId != null && _loadedStoreId != next.store.id) {
        _cart.clear();
        _restored = false;
      }
      data = next;
      _loadedStoreId = next.store.id;
      if (!_restored) {
        final saved = await store.read(next.store.id);
        if (disposed) return;
        _cart.addAll(saved);
        _restored = true;
      }
    } catch (e) {
      if (!disposed) {
        error = e.toString();
        data = null;
      }
    } finally {
      _fetching = false;
      loading = false;
      _notify();
    }
  }

  bool get cartValid =>
      data != null &&
      data!.store.open &&
      _cart.isNotEmpty &&
      _cart.entries.every(
        (e) =>
            find(e.key)?.canCart == true &&
            e.value >= 1 &&
            e.value <= (find(e.key)?.purchaseLimit ?? 0),
      );
  Future<void> change(StoreProduct p, int n) async {
    if (data == null ||
        loading ||
        n > 0 && data!.store.open == false ||
        n > 0 && n > p.purchaseLimit ||
        n > 0 &&
            (find(p.id)?.canCart != true ||
                n > (find(p.id)?.purchaseLimit ?? 0)) ||
        n > 0 && !_cart.containsKey(p.id) && _cart.length >= 12) {
      return;
    }
    if (n <= 0) {
      _cart.remove(p.id);
    } else {
      _cart[p.id] = n;
    }
    final key = data!.store.id, snapshot = Map<String, int>.of(_cart);
    _notify();
    await _persist(key, snapshot);
  }

  Future<void> remove(String id) async {
    if (data == null || loading) return;
    _cart.remove(id);
    _notify();
    await _persist(data!.store.id, Map.of(_cart));
  }

  Future<void> _persist(String key, Map<String, int> lines) {
    _writes = _writes
        .then((_) => store.write(key, lines))
        .catchError((Object _) {});
    return _writes;
  }

  Future<bool> review() async {
    if (!cartValid || loading) return false;
    final old = data!.store.id,
        prices = {for (final e in _cart.entries) e.key: find(e.key)?.price};
    await load();
    return !disposed &&
        data?.store.id == old &&
        cartValid &&
        prices.entries.every((e) => find(e.key)?.price == e.value);
  }

  Future<void> clearPurchased(
    String storeId,
    Map<String, int> purchased,
  ) async {
    if (data?.store.id != storeId || !mapEquals(_cart, purchased)) return;
    _cart.clear();
    _notify();
    await _persist(storeId, {});
  }

  void _notify() {
    if (!disposed) notifyListeners();
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}
