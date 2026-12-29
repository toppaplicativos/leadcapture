import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/storefront/api.dart';
import 'package:leadcapture_flutter/src/storefront/checkout.dart';
import 'package:leadcapture_flutter/src/storefront/controller.dart';
import 'storefront_test.dart' show ShopFake, CartMemory;

class MemoryReceipt implements CheckoutStorage {
  Map<String, dynamic>? record;
  bool blocked = false;
  @override
  Future<Map<String, dynamic>?> read(String id) async => record;
  @override
  Future<void> write(String id, Map<String, dynamic> value) async {
    if (blocked) throw StateError('storage blocked');
    record = Map.of(value);
  }

  @override
  Future<void> clear(String id) async => record = null;
}

class CheckoutFake implements CheckoutBackend {
  final calls = <String>[];
  final receipt = MemoryReceipt();
  bool lost = false,
      altered = false,
      disabled = false,
      committed = false,
      timed = false,
      expired = false;
  final holdDeadline = DateTime.now()
      .add(const Duration(minutes: 15))
      .toUtc()
      .toIso8601String();
  Map<String, dynamic>? lastInput;
  String get operation => 'ab' * 32;
  @override
  Future<Map<String, dynamic>> checkout(
    String slug,
    String action,
    Map<String, dynamic> body,
  ) async {
    calls.add(action);
    switch (action) {
      case 'options':
        if (disabled) throw const ApiFailure('Checkout ainda indisponível.');
        return {
          'store_id': 'store-aurora',
          'payment_timing': 'manual',
          'pickup_address': 'Rua QA 10',
          'delivery': true,
          'payments': ['pix', 'cartao'],
          if (timed) 'reservation_minutes': 15,
        };
      case 'quote':
        lastInput = body;
        return {
          'store_id': 'store-aurora',
          'operation': operation,
          'quote_revision': 'cd' * 32,
          'payment_timing': 'manual',
          'items': [
            {
              'listing_id': 'kit',
              'name': 'Kit',
              'quantity': 2,
              'price_cents': 8000,
              'total_cents': 16000,
            },
          ],
          'subtotal_cents': 16000,
          'discount_cents': 1000,
          'shipping_cents': 0,
          'total_cents': altered ? 1 : 15000,
          'pickup_address': 'Rua QA 10',
          if (timed) 'reservation_minutes': 15,
        };
      case 'submit':
        expect(receipt.record!['operation'], operation);
        expect(body['checkout'], lastInput);
        expect(body['confirm'], true);
        committed = true;
        if (lost) throw const ApiFailure('Conexão perdida.');
        return result;
      case 'recover':
        expect(body['operation'], operation);
        if (committed) return result;
        return {'stage': body['retire'] == true ? 'retired' : 'unknown'};
      default:
        throw StateError('unexpected $action');
    }
  }

  Map<String, dynamic> get result => {
    'store_id': 'store-aurora',
    'order_id': 'order-qa',
    'stage': expired ? 'cancelled' : 'awaiting_payment',
    'total_cents': 15000,
    if (timed) ...{
      'reservation_expires_at': holdDeadline,
      'reservation_state': expired ? 'released' : 'held',
      'reservation_release_reason': expired ? 'expired' : null,
    },
  };
}

Future<ShopController> setup() async {
  final s = ShopController(ShopFake(), CartMemory(), 'aurora');
  await s.load();
  await s.change(s.find('kit')!, 2);
  return s;
}

Future<void> mount(
  WidgetTester t,
  ShopController shop,
  CheckoutFake api, {
  Size size = const Size(390, 844),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      home: CheckoutPage(
        shop: shop,
        backend: api,
        accent: const Color(0xff315443),
        legacy: () {},
        storage: api.receipt,
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> click(WidgetTester t, String label) async {
  final f = find.text(label).first;
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> fill(WidgetTester t) async {
  await t.enterText(find.byType(TextFormField).at(0), 'Cliente QA');
  await t.enterText(find.byType(TextFormField).at(1), '85900000000');
  await t.enterText(find.byType(TextFormField).at(2), 'qa@example.invalid');
  await click(t, 'Continuar para entrega');
  await t.enterText(find.byType(TextFormField).last, 'QA10');
  await click(t, 'Autorizo o uso dos meus dados para este pedido.');
  await click(t, 'Revisar pedido');
}

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'reserva temporária, consulta e expiração sem apagar nova sacola ${size.width}',
      (t) async {
        final shop = await setup(), api = CheckoutFake()..timed = true;
        await mount(t, shop, api, size: size);
        await fill(t);
        expect(find.textContaining('reservado por 15 minutos'), findsOneWidget);
        await click(t, r'Confirmar pedido • R$ 150,00');
        expect(find.text('Prazo da reserva'), findsOneWidget);
        expect(shop.cart, isEmpty);
        expect(api.receipt.record?['accepted_order_id'], 'order-qa');
        await shop.change(shop.find('kit')!, 2);
        api.expired = true;
        await click(t, 'Atualizar confirmação');
        expect(find.text('Reserva expirada'), findsOneWidget);
        expect(shop.cart['kit'], 2);
        expect(api.calls.where((x) => x == 'submit').length, 1);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        shop.dispose();
      },
    );
  }

  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'checkout data, pickup, review and confirmed receipt ${size.width}',
      (t) async {
        final shop = await setup(), api = CheckoutFake();
        await mount(t, shop, api, size: size);
        expect(find.text('Seus dados'), findsOneWidget);
        await fill(t);
        expect(find.text('Tudo certo?'), findsOneWidget);
        expect(api.calls, ['options', 'quote']);
        await click(t, r'Confirmar pedido • R$ 150,00');
        expect(find.text('Pedido recebido!'), findsOneWidget);
        expect(shop.cart, isEmpty);
        expect(api.calls, ['options', 'quote', 'submit']);
        expect(
          jsonEncode(api.receipt.record).contains('qa@example.invalid'),
          false,
        );
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        shop.dispose();
      },
    );
  }
  testWidgets(
    'lost confirmation recovers by token after route recreation, no resubmit',
    (t) async {
      final shop = await setup(), api = CheckoutFake()..lost = true;
      await mount(t, shop, api);
      await fill(t);
      await click(t, r'Confirmar pedido • R$ 150,00');
      expect(find.text('Conferindo seu pedido'), findsOneWidget);
      expect(shop.cart['kit'], 2);
      expect(api.receipt.record!.containsKey('customer'), false);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await mount(t, shop, api);
      expect(find.text('Pedido recebido!'), findsOneWidget);
      expect(shop.cart, isEmpty);
      expect(api.calls.where((x) => x == 'submit').length, 1);
      expect(api.calls.last, 'recover');
      await t.pumpWidget(const SizedBox());
      shop.dispose();
    },
  );
  testWidgets('inconsistent quote blocks confirmation', (t) async {
    final shop = await setup(), api = CheckoutFake()..altered = true;
    await mount(t, shop, api);
    await fill(t);
    expect(find.textContaining('Cotação inconsistente'), findsOneWidget);
    expect(api.calls, ['options', 'quote']);
    expect(api.receipt.record, isNull);
    await t.pumpWidget(const SizedBox());
    shop.dispose();
  });
  testWidgets('cannot submit when operation persistence fails', (t) async {
    final shop = await setup(), api = CheckoutFake();
    api.receipt.blocked = true;
    await mount(t, shop, api);
    await fill(t);
    await click(t, r'Confirmar pedido • R$ 150,00');
    expect(api.calls, ['options', 'quote']);
    expect(shop.cart['kit'], 2);
    await t.pumpWidget(const SizedBox());
    shop.dispose();
  });
  testWidgets('disabled store no quote or write', (t) async {
    final shop = await setup(), api = CheckoutFake()..disabled = true;
    await mount(t, shop, api);
    expect(find.text('Abrir loja original'), findsOneWidget);
    expect(api.calls, ['options']);
    await t.pumpWidget(const SizedBox());
    shop.dispose();
  });
  test(
    'checkout http POST no bearer, no PII in URL, redirects rejected',
    () async {
      final api = HttpStorefrontBackend(
        client: MockClient((req) async {
          expect(req.method, 'POST');
          expect(
            req.url.path,
            '/api/storefront-native/public/stores/aurora/checkout/quote',
          );
          expect(req.url.query, isEmpty);
          expect(req.headers.containsKey('Authorization'), false);
          expect(req.followRedirects, false);
          expect(jsonDecode(req.body)['store_id'], 'store-aurora');
          return http.Response('{"success":true}', 200);
        }),
      );
      await api.checkout('aurora', 'quote', {'store_id': 'store-aurora'});
      await expectLater(
        api.checkout('../b', 'quote', {}),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
}
