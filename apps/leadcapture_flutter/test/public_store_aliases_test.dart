import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/storefront/api.dart';
import 'package:leadcapture_flutter/src/storefront/checkout.dart';
import 'package:leadcapture_flutter/src/storefront/page.dart';
import 'package:leadcapture_flutter/src/storefront/public_destination.dart';
import 'package:leadcapture_flutter/src/storefront/public_entries.dart';
import 'package:leadcapture_flutter/src/storefront/public_legacy_handoff.dart';
import 'package:leadcapture_flutter/src/storefront/tracking.dart';
import 'storefront_test.dart' show payload, CartMemory;
import 'checkout_test.dart' show CheckoutFake, MemoryReceipt;
import 'tracking_test.dart' show TrackingMemory, trackingCode;

class PublicAliasFake implements StorefrontBackend, CheckoutBackend {
  final calls = <String>[], body = <Map<String, dynamic>>[];
  final checkoutApi = CheckoutFake();
  final catalogSlugs = <String>[];
  bool available = true, fail = false;
  int price = 8000;
  @override
  Future<StoreCatalog> catalog(String slug) async {
    catalogSlugs.add(slug);
    if (fail) throw StateError('QA failure');
    return StoreCatalog.fromJson(
      payload(
        slug == 'old-aurora' ? 'aurora' : slug,
        price: price,
        available: available,
      ),
    );
  }

  @override
  Future<Map<String, dynamic>> checkout(
    String slug,
    String action,
    Map<String, dynamic> input,
  ) async {
    expect(slug, 'aurora');
    calls.add(action);
    body.add(input);
    expect(input['store_id'], 'store-aurora');
    return checkoutApi.checkout(slug, action, input);
  }
}

class ScopedMarker implements CheckoutStorage {
  final record = <String, Map<String, dynamic>>{};
  final reads = <String>[];
  @override
  Future<Map<String, dynamic>?> read(String id) async {
    reads.add(id);
    return record[id];
  }

  @override
  Future<void> write(String id, Map<String, dynamic> v) async {
    record[id] = Map.of(v);
  }

  @override
  Future<void> clear(String id) async {
    record.remove(id);
  }
}

final captureKey = GlobalKey();
Widget app(
  String initial,
  PublicAliasFake api,
  CartMemory cart,
  CheckoutStorage receipt, {
  Uri? capturedUri,
}) {
  Route<dynamic>? route(RouteSettings s, {bool initial = false}) =>
      publicStoreRoute(
        s,
        backend: api,
        shoppingStore: cart,
        capturedUri: initial ? capturedUri : null,
        checkoutStorage: receipt,
        trackingStorage: TrackingMemory(),
      );
  return RepaintBoundary(
    key: captureKey,
    child: MaterialApp(
      theme: leadTheme(),
      debugShowCheckedModeBanner: false,
      initialRoute: initial,
      onGenerateInitialRoutes: (name) => [
        route(RouteSettings(name: name), initial: true)!,
      ],
      onGenerateRoute: route,
    ),
  );
}

Future<void> cap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_PUBLIC_ALIAS_CAPTURE_DIR'];
  if (dir == null) return;
  await t.pumpAndSettle();
  await t.runAsync(() async {
    final image =
        await (captureKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 1.5);
    final b = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(b!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final f = Platform.environment['LC_MATERIAL_ICONS'];
    if (f != null) {
      final bytes = await File(f).readAsBytes();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  test(
    'public aliases exact allowlist, canonical paths, admin never intercepted',
    () {
      for (final prefix in ['loja', 'catalogo', 'vitrine']) {
        expect(
          PublicStoreDestination.parse('/$prefix/aurora')!.canonicalPath,
          '/vitrine/aurora/',
        );
        expect(
          PublicStoreDestination.parse(
            '/$prefix/aurora/produto/kit',
          )!.canonicalPath,
          '/vitrine/aurora/produto/kit',
        );
        expect(
          PublicStoreDestination.parse('/$prefix/aurora/checkout')!.kind,
          PublicStoreKind.checkout,
        );
        expect(
          PublicStoreDestination.parse('/$prefix/aurora/cart')!.canonicalPath,
          '/vitrine/aurora/sacola',
        );
        expect(
          PublicStoreDestination.parse('/$prefix/aurora/clube')!.kind,
          PublicStoreKind.club,
        );
        expect(
          PublicStoreDestination.parse(
            '/$prefix/aurora/historico',
          )!.canonicalPath,
          '/vitrine/aurora/pedido',
        );
        expect(
          PublicStoreDestination.parse('/$prefix/aurora/pedido')!.kind,
          PublicStoreKind.tracking,
        );
      }
      for (final path in [
        '/loja',
        '/dashboard',
        '/afiliados',
        '/catalogo',
        '/vitrine',
        '/catalogo/aurora/admin',
        '/loja/aurora/produto/kit/checkout',
        '/loja/../dashboard',
        '/catalogo/aurora%2fadmin',
        '/loja//aurora',
        'https://evil.invalid/loja/aurora',
        '//evil.invalid/loja/aurora',
        '/loja/Aurora',
      ]) {
        expect(PublicStoreDestination.parse(path), isNull, reason: path);
      }
    },
  );
  test(
    'only valid referral query survives; tracking bearer never route metadata or legacy handoff',
    () {
      final d = PublicStoreDestination.parse(
        '/loja/aurora/produto/kit?ref=abc&cupom=VIP&phone=999&email=private&token=abc#secret',
      )!;
      expect(d.routeName, '/vitrine/aurora/produto/kit?ref=abc&cupom=VIP');
      expect(
        PublicStoreDestination.parse(
          '/catalogo/aurora/checkout?ref=one&ref=two',
        )!.routeName,
        '/vitrine/aurora/checkout?ref_invalid=1',
      );
      final track = PublicStoreDestination.parse(
        '/loja/aurora/pedido?phone=999&order_number=private#$trackingCode',
      )!;
      expect(track.trackingCode, trackingCode);
      expect(track.routeName, '/vitrine/aurora/pedido');
      expect(
        PublicStoreDestination.parse(
          '/loja/aurora/pedido',
          capturedUri: Uri.parse(
            'https://qa.invalid/loja/aurora/pedido#$trackingCode',
          ),
        )!.trackingCode,
        trackingCode,
      );
      expect(
        PublicStoreDestination.parse(
          '/loja/outra/pedido',
          capturedUri: Uri.parse(
            'https://qa.invalid/loja/aurora/pedido#$trackingCode',
          ),
        )!.trackingCode,
        isNull,
      );
      expect(
        PublicStoreDestination.parse(
          '/loja/aurora/pedido?code=$trackingCode',
        )!.trackingCode,
        isNull,
      );
      expect(
        PublicStoreDestination.parse(
          '/loja/aurora/historico#$trackingCode',
        )!.trackingCode,
        isNull,
      );
      expect(
        legacyPublicStoreUri(
          '/loja/aurora/pedido?phone=999#$trackingCode',
          origin: 'https://legacy.invalid',
          currentUri: Uri.parse('https://flutter.invalid'),
        ),
        Uri.parse('https://legacy.invalid/catalogo/aurora/historico'),
      );
      expect(
        legacyPublicStoreUri(
          '/loja/aurora/checkout?ref=one&ref=two',
          origin: 'https://legacy.invalid',
        ),
        isNull,
      );
      expect(
        legacyPublicStoreUri(
          '/loja/aurora/clube',
          origin: 'https://flutter.invalid',
          currentUri: Uri.parse('https://flutter.invalid/vitrine/aurora/clube'),
        ),
        isNull,
      );
    },
  );
  testWidgets(
    'cold alias catalog/product resolves same immutable store; route metadata sanitized',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = PublicAliasFake(), cart = CartMemory();
      await t.pumpWidget(
        app(
          '/loja/old-aurora/produto/kit?ref=valid&phone=TEST_PRIVATE',
          api,
          cart,
          MemoryReceipt(),
        ),
      );
      await t.pumpAndSettle();
      expect(api.catalogSlugs, ['old-aurora']);
      expect(find.text('Kit essencial'), findsWidgets);
      final state = t.widget<StorefrontPage>(find.byType(StorefrontPage));
      expect(state.referral.parameters, {'ref': 'valid'});
      expect(
        ModalRoute.of(t.element(find.byType(StorefrontPage)))!.settings.name,
        '/vitrine/old-aurora/produto/kit?ref=valid',
      );
      expect(api.calls, isEmpty);
    },
  );
  testWidgets(
    'cart alias restores and opens existing native bag without order calls',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = PublicAliasFake(),
          cart = CartMemory()..map['store-aurora'] = {'kit': 2};
      await t.pumpWidget(
        app('/catalogo/old-aurora/cart', api, cart, MemoryReceipt()),
      );
      await t.pumpAndSettle();
      expect(find.text('Sua sacola'), findsOneWidget);
      expect(find.text('Kit essencial'), findsWidgets);
      expect(find.textContaining('R\$ 160,00'), findsWidgets);
      expect(api.calls, isEmpty);
      expect(t.takeException(), isNull);
      await cap(t, 'cart-390');
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'cold checkout alias validates catalog, only options, ${size.width.toInt()}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = PublicAliasFake(),
            cart = CartMemory()..map['store-aurora'] = {'kit': 2};
        final marker = ScopedMarker();
        await t.pumpWidget(
          app(
            '/loja/old-aurora/checkout?email=TEST_PRIVATE',
            api,
            cart,
            marker,
          ),
        );
        await t.pumpAndSettle();
        expect(api.catalogSlugs, ['old-aurora', 'old-aurora']);
        expect(api.calls, ['options']);
        expect(api.body.single, {'store_id': 'store-aurora'});
        expect(find.text('Seus dados'), findsOneWidget);
        expect(marker.reads.every((x) => x == 'store-aurora'), true);
        expect(t.takeException(), isNull);
        await cap(t, 'checkout-${size.width.toInt()}');
        await t.tap(find.byTooltip('Voltar à vitrine'));
        await t.pumpAndSettle();
        expect(find.byType(StorefrontPage), findsOneWidget);
        expect(api.calls, ['options']);
      },
    );
  }
  testWidgets(
    'empty cart and referral blocked, no options, no uncredited order',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = PublicAliasFake(), cart = CartMemory();
      await t.pumpWidget(
        app('/catalogo/aurora/checkout', api, cart, MemoryReceipt()),
      );
      await t.pumpAndSettle();
      expect(find.text('Sua sacola está vazia.'), findsOneWidget);
      expect(api.calls, isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      cart.map['store-aurora'] = {'kit': 2};
      await t.pumpWidget(
        app('/loja/aurora/checkout?ref=affiliate', api, cart, MemoryReceipt()),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('loja original'), findsWidgets);
      expect(api.calls, isEmpty);
    },
  );
  testWidgets(
    'pending marker recovery works with empty cart and referral, no new order',
    (t) async {
      final api = PublicAliasFake(),
          cart = CartMemory(),
          marker = ScopedMarker();
      marker.record['store-aurora'] = {
        'operation': api.checkoutApi.operation,
        'cart': {'kit': 2},
      };
      await t.pumpWidget(
        app('/loja/old-aurora/checkout?ref=affiliate', api, cart, marker),
      );
      await t.pumpAndSettle();
      expect(api.calls, ['recover']);
      expect(api.body.single['operation'], api.checkoutApi.operation);
      expect(api.calls.contains('submit'), false);
    },
  );
  testWidgets(
    'legacy order phone query ignored; secure fragment reaches only scoped tracking request',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = PublicAliasFake();
      await t.pumpWidget(
        app(
          '/catalogo/old-aurora/pedido?phone=private&order_number=sensitive',
          api,
          CartMemory(),
          MemoryReceipt(),
        ),
      );
      await t.pumpAndSettle();
      expect(api.calls, isEmpty);
      expect(find.text('Código seguro do pedido'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await t.pumpWidget(
        app(
          '/loja/old-aurora/pedido',
          api,
          CartMemory(),
          MemoryReceipt(),
          capturedUri: Uri.parse(
            'https://qa.invalid/loja/old-aurora/pedido#$trackingCode',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(api.calls, ['track']);
      expect(api.body.single, {
        'store_id': 'store-aurora',
        'code': trackingCode,
      });
      final route = ModalRoute.of(
        t.element(find.byType(PublicTrackingEntry)),
      )!.settings.name;
      expect(route, '/vitrine/old-aurora/pedido');
      expect(route, isNot(contains(trackingCode)));
      await cap(t, 'tracking-820');
      await t.tap(find.byTooltip('Voltar à vitrine'));
      await t.pumpAndSettle();
      expect(find.byType(StorefrontPage), findsOneWidget);
    },
  );
  testWidgets(
    'club identity verified without member lookup/join or benefits invented',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = PublicAliasFake();
      await t.pumpWidget(
        app(
          '/loja/old-aurora/clube?phone=private&ref=from-affiliate',
          api,
          CartMemory(),
          MemoryReceipt(),
        ),
      );
      await t.pumpAndSettle();
      expect(api.catalogSlugs, ['old-aurora']);
      expect(api.calls, isEmpty);
      expect(find.text('Clube da loja'), findsOneWidget);
      expect(
        find.textContaining('ainda não estão confirmados'),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
      await cap(t, 'club-390');
    },
  );
}
