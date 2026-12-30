import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/main.dart';
import 'package:leadcapture_flutter/src/storefront/api.dart';
import 'package:leadcapture_flutter/src/storefront/controller.dart';
import 'package:leadcapture_flutter/src/storefront/page.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'dashboard_test.dart' show Ws;
import 'entry_test.dart' show FakeBackend, MemoryStore;

Map<String, dynamic> product(
  String id,
  String name, {
  int price = 8000,
  int limit = 6,
  String category = 'Cuidados',
  bool eligible = true,
  String status = 'observed',
}) => {
  'id': id,
  'slug': id,
  'name': name,
  'category': category,
  'price_cents': price,
  'compare_cents': 10000,
  'currency': 'BRL',
  'type': 'physical',
  'availability': status,
  'cart_eligible': eligible,
  'purchase_limit': limit,
  'description': 'Descrição de teste',
  'images': [],
};
Map<String, dynamic> payload(
  String slug, {
  int price = 8000,
  int limit = 6,
  bool available = true,
}) => {
  'success': true,
  'store': {
    'id': 'store-$slug',
    'slug': slug,
    'name': slug == 'aurora' ? 'Aurora Studio' : 'Outra Loja',
    'description': 'Cuidados para o dia a dia',
    'primary': '#315443',
  },
  'products': [
    product(
      'kit',
      'Kit essencial',
      price: price,
      limit: limit,
      eligible: available,
      status: available ? 'observed' : 'confirm',
    ),
    product('serum', 'Sérum premium', category: 'Acessórios', price: 4500),
    product(
      'esgotado',
      'Produto esgotado',
      eligible: false,
      status: 'unavailable',
      limit: 0,
    ),
  ],
  'truncated': false,
};

class ShopFake implements StorefrontBackend {
  int calls = 0, price = 8000, limit = 6;
  bool available = true, fail = false;
  @override
  Future<StoreCatalog> catalog(String slug) async {
    calls++;
    if (fail) throw const ApiFailure('Falha de conexão.');
    return StoreCatalog.fromJson(
      payload(slug, price: price, limit: limit, available: available),
    );
  }
}

class CartMemory implements ShoppingStore {
  final map = <String, Map<String, int>>{};
  @override
  Future<Map<String, int>> read(String key) async => Map.of(map[key] ?? {});
  @override
  Future<void> write(String key, Map<String, int> lines) async {
    map[key] = Map.of(lines);
  }
}

void main() {
  test(
    'public request exact route, GET only, no Authorization or brand header',
    () async {
      final api = HttpStorefrontBackend(
        client: MockClient((req) async {
          expect(req.method, 'GET');
          expect(
            req.url.path,
            '/api/storefront-native/public/stores/aurora/catalog',
          );
          expect(req.headers.containsKey('Authorization'), false);
          expect(req.headers.containsKey('X-Brand-Id'), false);
          expect(req.followRedirects, false);
          return http.Response(
            jsonEncode(payload('aurora')),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final result = await api.catalog('aurora');
      expect(result.store.name, 'Aurora Studio');
      expect(result.products.first.priceLabel, r'R$ 80,00');
      await expectLater(api.catalog('../other'), throwsA(isA<ApiFailure>()));
    },
  );
  test('catalog rejects duplicated identifiers and invalid store', () {
    final j = payload('aurora');
    j['products'] = [product('a', 'A'), product('a', 'B')];
    expect(() => StoreCatalog.fromJson(j), throwsA(isA<ApiFailure>()));
    expect(publicPhoto('https://user:pass@host.invalid/file.png'), isNull);
    expect(publicPhoto('/uploads/../private.png'), isNull);
  });
  test(
    'cart stored by immutable store id; bounded amount and no unknown stock',
    () async {
      final db = CartMemory(),
          backend = ShopFake(),
          a = ShopController(backend, db, 'aurora');
      await a.load();
      final p = a.find('kit')!;
      await a.change(p, 7);
      expect(a.count, 0);
      await a.change(p, 2);
      expect(a.count, 2);
      expect(a.subtotal, 16000);
      await a.change(a.find('esgotado')!, 1);
      expect(a.count, 2);
      final b = ShopController(backend, db, 'outra');
      await b.load();
      expect(b.count, 0);
      await b.change(b.find('kit')!, 1);
      expect(b.count, 1);
      final a2 = ShopController(backend, db, 'aurora');
      await a2.load();
      expect(a2.count, 2);
      expect(a2.cartValid, true);
      a.dispose();
      b.dispose();
      a2.dispose();
    },
  );
  test(
    'review detects changed price, quantity and network, no order write',
    () async {
      final api = ShopFake(), c = ShopController(api, CartMemory(), 'aurora');
      await c.load();
      await c.change(c.find('kit')!, 3);
      expect(await c.review(), true);
      api.price = 9000;
      expect(await c.review(), false);
      expect(c.subtotal, 27000);
      expect(await c.review(), true);
      api.limit = 2;
      expect(await c.review(), false);
      expect(c.cartValid, false);
      await c.change(c.find('kit')!, 2);
      expect(c.cartValid, true);
      api.fail = true;
      expect(await c.review(), false);
      expect(c.cartValid, false);
      expect(c.subtotal, 0);
      api.fail = false;
      await c.load();
      expect(c.count, 2);
      c.dispose();
    },
  );
  for (final width in [390.0, 820.0, 1440.0]) {
    testWidgets('public landing layout and functional search at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(
        width,
        width == 390
            ? 844
            : width == 820
            ? 1180
            : 900,
      );
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: StorefrontPage(
            slug: 'aurora',
            backend: ShopFake(),
            storage: CartMemory(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Aurora Studio'), findsWidgets);
      expect(find.text('Kit essencial'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Sérum');
      await tester.pumpAndSettle();
      expect(find.text('Sérum premium'), findsOneWidget);
      expect(find.text('Kit essencial'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'installed store slash route loads public catalog without login',
    (tester) async {
      tester.binding.platformDispatcher.defaultRouteNameTestValue =
          '/vitrine/aurora/';
      addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
      );
      final api = ShopFake();
      await tester.pumpWidget(
        LeadCaptureApp(
          backend: FakeBackend(),
          store: MemoryStore(),
          workspace: Ws(),
          storefront: api,
          shoppingStore: CartMemory(),
        ),
      );
      await tester.pumpAndSettle();
      expect(api.calls, 1);
      expect(find.text('Aurora Studio'), findsWidgets);
      expect(find.text('Kit essencial'), findsOneWidget);
      expect(
        tester.state<NavigatorState>(find.byType(Navigator).first).canPop(),
        false,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'initial buyer deep link loads one public catalogue without landing',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.platformDispatcher.defaultRouteNameTestValue =
          '/vitrine/aurora/produto/kit';
      addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
      );
      final api = ShopFake();
      await tester.pumpWidget(
        LeadCaptureApp(
          backend: FakeBackend(),
          store: MemoryStore(),
          workspace: Ws(),
          storefront: api,
          shoppingStore: CartMemory(),
        ),
      );
      await tester.pumpAndSettle();
      expect(api.calls, 1);
      expect(find.text('Kit essencial'), findsOneWidget);
      expect(
        tester.state<NavigatorState>(find.byType(Navigator).first).canPop(),
        false,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'direct public product route, add to bag, fresh review and no payment',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = ShopFake();
      final routes = LeadCaptureApp(
        backend: FakeBackend(),
        store: MemoryStore(),
        workspace: Ws(),
        storefront: backend,
        shoppingStore: CartMemory(),
      );
      // Use a real app navigator; opening a public detail does not require session.
      await tester.pumpWidget(routes);
      await tester.pumpAndSettle();
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.pushNamed('/vitrine/aurora/produto/kit');
      await tester.pumpAndSettle();
      expect(find.text('Kit essencial'), findsOneWidget);
      expect(find.text('Adicionar à sacola'), findsOneWidget);
      await tester.tap(find.text('Adicionar à sacola'));
      await tester.pumpAndSettle();
      expect(find.text('Sua sacola'), findsOneWidget);
      await tester.tap(find.text('Revisar sacola'));
      await tester.pumpAndSettle();
      expect(find.text('Revisão da compra'), findsOneWidget);
      expect(find.text('Preços e disponibilidade consultados'), findsOneWidget);
      expect(backend.calls, 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('referred product route survives a cold app reopen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    final api = ShopFake();
    Widget app() => LeadCaptureApp(
      backend: FakeBackend(),
      store: MemoryStore(),
      workspace: Ws(),
      storefront: api,
      shoppingStore: CartMemory(),
    );
    tester.binding.platformDispatcher.defaultRouteNameTestValue =
        '/vitrine/aurora/?ref=QA_42&cupom=QA10';
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Kit essencial'));
    await tester.tap(find.text('Kit essencial'));
    await tester.pumpAndSettle();
    final detail = find.byType(StorefrontPage).last;
    final name = ModalRoute.of(tester.element(detail))!.settings.name!;
    expect(name, '/vitrine/aurora/produto/kit?ref=QA_42&cupom=QA10');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    tester.binding.platformDispatcher.defaultRouteNameTestValue = name;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final restored = tester.widget<StorefrontPage>(find.byType(StorefrontPage));
    expect(restored.shared, isNull);
    expect(restored.referral.parameters, {'ref': 'QA_42', 'cupom': 'QA10'});
    expect(restored.referral.hasContext, true);
    expect(tester.takeException(), isNull);
  });
}
