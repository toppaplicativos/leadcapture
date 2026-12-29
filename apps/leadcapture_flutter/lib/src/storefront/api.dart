import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';

bool validStoreSlug(String s) =>
    RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,138}[a-z0-9])?$').hasMatch(s);
String _str(dynamic v) => v is String ? v : '';
Map<String, dynamic> _map(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : {};
int? _cents(dynamic v) => v is int && v >= 0 && v <= 99999999900 ? v : null;
String? publicPhoto(dynamic v) {
  if (v is! String || v.length > 2048) return null;
  final u = Uri.tryParse(v);
  if (u == null || u.userInfo.isNotEmpty || u.hasQuery || u.hasFragment) {
    return null;
  }
  if (RegExp(
    r'^/api/storefront-native/public/brand-assets/[a-f0-9-]{36}$',
  ).hasMatch(v)) {
    return Uri.parse(apiOrigin).resolve(v).toString();
  }
  if (v.startsWith('/uploads/') &&
      !v.contains('..') &&
      !v.toLowerCase().contains('%2f') &&
      !v.toLowerCase().contains('%5c')) {
    return Uri.parse(apiOrigin).resolve(v).toString();
  }
  if (u.scheme == 'https' && u.host.isNotEmpty) return u.toString();
  return null;
}

String moneyStore(int? cents, String currency) {
  if (cents == null || !['BRL', 'EUR', 'USD'].contains(currency)) {
    return 'Preço sob consulta';
  }
  final whole = (cents ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => currency == 'USD' ? ',' : '.',
  );
  return '${currency == 'BRL'
      ? 'R\$'
      : currency == 'EUR'
      ? '€'
      : 'US\$'} $whole${currency == 'USD' ? '.' : ','}${(cents % 100).toString().padLeft(2, '0')}';
}

class StoreProduct {
  StoreProduct.fromJson(Map<String, dynamic> j)
    : id = _str(j['id']),
      slug = _str(j['slug']),
      name = _str(j['name']),
      subtitle = _str(j['subtitle']),
      description = _str(j['description']),
      category = _str(j['category']),
      type = _str(j['type']),
      cta = _str(j['cta']),
      price = _cents(j['price_cents']),
      compare = _cents(j['compare_cents']),
      currency = _str(j['currency']),
      availability = _str(j['availability']),
      cartEligible = j['cart_eligible'] == true,
      purchaseLimit = j['purchase_limit'] is int
          ? (j['purchase_limit'] as int).clamp(0, 20)
          : 0,
      images = (j['images'] is List ? j['images'] as List : [])
          .map(publicPhoto)
          .whereType<String>()
          .take(8)
          .toList(),
      features = (j['features'] is List ? j['features'] as List : [])
          .whereType<String>()
          .take(8)
          .toList();
  final String id,
      slug,
      name,
      subtitle,
      description,
      category,
      type,
      cta,
      currency,
      availability;
  final int? price, compare;
  final bool cartEligible;
  final int purchaseLimit;
  final List<String> images, features;
  bool get canCart =>
      cartEligible &&
      currency == 'BRL' &&
      price != null &&
      price! > 0 &&
      availability == 'observed' &&
      purchaseLimit > 0;
  bool get unavailable =>
      availability == 'unavailable' || availability == 'coming_soon';
  String get priceLabel => moneyStore(price, currency);
}

class PublicStore {
  PublicStore.fromJson(Map<String, dynamic> j)
    : id = _str(j['id']),
      slug = _str(j['slug']),
      name = _str(j['name']),
      description = _str(j['description']),
      primary = _str(j['primary']),
      open = j['open'] != false,
      announcement = _str(j['announcement']),
      categoryCarousel = j['category_carousel'] != false,
      categoryShape = _str(j['category_shape']),
      pwaEnabled = j['pwa_enabled'] != false,
      pwaTitle = _str(j['pwa_title']),
      pwaSubtitle = _str(j['pwa_subtitle']),
      logo = publicPhoto(j['logo']),
      cover = publicPhoto(j['cover']);
  final String id,
      slug,
      name,
      description,
      primary,
      announcement,
      categoryShape,
      pwaTitle,
      pwaSubtitle;
  final bool open, categoryCarousel, pwaEnabled;
  final String? logo, cover;
}

class ShopCollection {
  ShopCollection.fromJson(Map<String, dynamic> j)
    : id = _str(j['id']),
      name = _str(j['name']),
      description = _str(j['description']),
      image = publicPhoto(j['image']),
      productIds = (j['product_ids'] is List ? j['product_ids'] as List : [])
          .whereType<String>()
          .toSet();
  final String id, name, description;
  final String? image;
  final Set<String> productIds;
}

class StoreCatalog {
  StoreCatalog({
    required this.store,
    required this.products,
    required this.truncated,
    this.collections = const [],
    this.collectionsAvailable = true,
  });
  factory StoreCatalog.fromJson(Map<String, dynamic> j) {
    final shop = PublicStore.fromJson(_map(j['store']));
    if (!validStoreSlug(shop.slug) ||
        shop.id.isEmpty ||
        shop.name.isEmpty ||
        j['products'] is! List) {
      throw const ApiFailure('Loja inválida.');
    }
    final products = (j['products'] as List)
        .take(500)
        .map((v) => StoreProduct.fromJson(_map(v)))
        .where(
          (p) => p.id.isNotEmpty && validStoreSlug(p.slug) && p.name.isNotEmpty,
        )
        .toList();
    if (products.map((p) => p.id).toSet().length != products.length ||
        products.map((p) => p.slug).toSet().length != products.length) {
      throw const ApiFailure('Catálogo inconsistente.');
    }
    return StoreCatalog(
      store: shop,
      products: products,
      truncated: j['truncated'] == true,
      collections: (j['collections'] is List ? j['collections'] as List : [])
          .map((v) => ShopCollection.fromJson(_map(v)))
          .where((c) => c.id.isNotEmpty && c.name.isNotEmpty)
          .take(60)
          .toList(),
      collectionsAvailable: j['collections_state'] != 'unavailable',
    );
  }
  final PublicStore store;
  final List<StoreProduct> products;
  final bool truncated;
  final List<ShopCollection> collections;
  final bool collectionsAvailable;
}

abstract interface class StorefrontBackend {
  Future<StoreCatalog> catalog(String slug);
}

abstract interface class CheckoutBackend {
  Future<Map<String, dynamic>> checkout(
    String slug,
    String action,
    Map<String, dynamic> body,
  );
}

class HttpStorefrontBackend implements StorefrontBackend, CheckoutBackend {
  HttpStorefrontBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    if (_origin.scheme != 'https' &&
        !(_origin.scheme == 'http' &&
            ['localhost', '127.0.0.1'].contains(_origin.host))) {
      throw ArgumentError('Origem inválida.');
    }
    if (_origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem inválida.');
    }
  }
  final http.Client _client;
  final Uri _origin;
  @override
  Future<Map<String, dynamic>> checkout(
    String slug,
    String action,
    Map<String, dynamic> body,
  ) async {
    if (!validStoreSlug(slug) ||
        ![
          'options',
          'quote',
          'submit',
          'recover',
          'gateway-start',
          'gateway-status',
          'track',
          'cep',
        ].contains(action)) {
      throw const ApiFailure('Loja inválida.');
    }
    try {
      final req =
          http.Request(
              'POST',
              _origin.resolve(
                '/api/storefront-native/public/stores/$slug/checkout/$action',
              ),
            )
            ..followRedirects = false
            ..headers['Accept'] = 'application/json'
            ..headers['Content-Type'] = 'application/json'
            ..headers['Cache-Control'] = 'no-store'
            ..body = jsonEncode(body);
      final res = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 18)),
      ).timeout(const Duration(seconds: 18));
      if (res.bodyBytes.length > 100000) {
        throw const ApiFailure('Resposta inválida.');
      }
      final j = _map(jsonDecode(utf8.decode(res.bodyBytes)));
      if (res.statusCode != 200 || j['success'] != true) {
        final message = switch (j['error']) {
          'tracking_not_found' => 'Código inválido, expirado ou de outra loja.',
          'tracking_unavailable' => 'Acompanhamento indisponível no momento.',
          'checkout_disabled' =>
            'Checkout nativo ainda não disponível nesta loja.',
          'cart_changed' || 'quote_changed' =>
            'Preços ou disponibilidade mudaram. Confira a sacola novamente.',
          'coupon_unavailable' => 'Cupom indisponível para esta compra.',
          'delivery_unavailable' =>
            'Entrega indisponível para esse CEP. Escolha retirada ou a loja original.',
          'quote_expired' => 'A revisão expirou. Confira o pedido de novo.',
          'store_closed' => 'A loja está fechada para novos pedidos.',
          'email_required' => 'Informe o e-mail solicitado pela loja.',
          'payment_unavailable' => 'Forma de pagamento indisponível.',
          'gateway_start_unconfirmed' =>
            'Sessão de teste ainda não confirmada. Consulte o estado antes de tentar novamente.',
          'gateway_test_amount' =>
            'Valor fora do limite do piloto de pagamento.',
          'gateway_disabled' => 'Pagamento de teste não habilitado.',
          'gateway_managed_payment' =>
            'Confira o estado no provedor antes de registrar pagamento.',
          'checkout_busy' =>
            'A loja está com pedidos pendentes. Tente mais tarde.',
          'invalid_phone' => 'Confira o telefone.',
          'invalid_email' => 'Confira o e-mail.',
          'invalid_address' => 'Confira o endereço.',
          'cep_disabled' => 'Consulta de CEP não habilitada para esta loja.',
          'cep_address_mismatch' =>
            'O endereço diverge do CEP localizado. Confira rua, bairro, cidade e UF.',
          'cep_review_required' =>
            'Consulte e confirme o CEP ou escolha retirada. Se disponível, use pagamento direto com a loja para revisão de endereço.',
          'operation_conflict' =>
            'Já existe uma operação. Consulte a confirmação.',
          _ =>
            'Não foi possível concluir. Consulte a confirmação antes de tentar novamente.',
        };
        throw ApiFailure(message, status: res.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Conexão interrompida. Confira o estado da operação.',
      );
    }
  }

  @override
  Future<StoreCatalog> catalog(String slug) async {
    if (!validStoreSlug(slug)) throw const ApiFailure('Loja inválida.');
    final req =
        http.Request(
            'GET',
            _origin.resolve(
              '/api/storefront-native/public/stores/$slug/catalog',
            ),
          )
          ..followRedirects = false
          ..headers['Accept'] = 'application/json'
          ..headers['Cache-Control'] = 'no-cache';
    try {
      final response = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 12)),
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode == 404) {
        throw const ApiFailure('Loja não encontrada.', status: 404);
      }
      if (response.statusCode != 200 || response.bodyBytes.length > 4000000) {
        throw const ApiFailure('Não foi possível abrir a vitrine.');
      }
      final j = _map(jsonDecode(utf8.decode(response.bodyBytes)));
      if (j['success'] != true) {
        throw const ApiFailure('Não foi possível abrir a vitrine.');
      }
      return StoreCatalog.fromJson(j);
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Sem conexão com a loja. Tente novamente.');
    }
  }
}
