import 'dart:async';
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
import 'tracking_test.dart' show TrackingMemory, trackingCode;
import 'package:leadcapture_flutter/src/storefront/tracking.dart';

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
  bool gatewayAvailable = false,
      gatewayChosen = false,
      gatewayOpened = false,
      gatewayPaid = false,
      maliciousLink = false;
  bool trackingEnabled = false;
  bool postalEnabled = false, postalUnavailable = false;
  Completer<Map<String, dynamic>>? postalWait;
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
          'payments': [
            'pix',
            'cartao',
            if (gatewayAvailable) 'cartao_online_teste',
          ],
          if (gatewayAvailable) 'gateway_test_available': true,
          if (timed) 'reservation_minutes': 15,
          if (postalEnabled) ...{
            'cep_lookup': true,
            'cep_policy': 'manual_review',
          },
        };
      case 'cep':
        expect(body.keys.toSet(), {'store_id', 'cep'});
        if (postalWait != null) return postalWait!.future;
        return {
          'store_id': 'store-aurora',
          'cep': body['cep'],
          'provider': 'viacep',
          'status': postalUnavailable ? 'unavailable' : 'found',
          'reference': postalUnavailable
              ? null
              : {
                  'cep': body['cep'],
                  'street': 'Rua QA',
                  'district': 'Bairro QA',
                  'city': 'Fortaleza',
                  'state': 'CE',
                },
        };
      case 'quote':
        lastInput = body;
        gatewayChosen = body['payment'] == 'cartao_online_teste';
        return {
          'store_id': 'store-aurora',
          'operation': operation,
          'quote_revision': 'cd' * 32,
          'payment_timing': gatewayChosen ? 'gateway_test' : 'manual',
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
          if (postalEnabled &&
              (body['fulfillment'] as Map)['method'] == 'delivery')
            'address_status': postalUnavailable
                ? 'manual_review'
                : 'cep_matched',
          if (timed || gatewayChosen)
            'reservation_minutes': gatewayChosen ? 45 : 15,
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
      case 'track':
        expect(body['code'], trackingCode);
        return {
          'success': true,
          'store_id': 'store-aurora',
          'order_id': 'order-qa',
          'stage': 'awaiting_payment',
          'total_cents': 15000,
          'shipping_cents': 0,
          'item_count': 2,
          'payment_timing': 'manual',
          'fulfillment': 'pickup',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'tracking_expires_at': DateTime.now()
              .add(const Duration(days: 90))
              .toUtc()
              .toIso8601String(),
          'milestones': [
            {
              'stage': 'awaiting_payment',
              'at': DateTime.now().toUtc().toIso8601String(),
            },
          ],
        };
      case 'gateway-start':
        expect(body['operation'], operation);
        expect(gatewayChosen, true);
        gatewayOpened = true;
        return {
          ...result,
          'gateway_url': maliciousLink
              ? 'https://evil.test/c/pay/cs_test_qa1234567890'
              : 'https://checkout.stripe.com/c/pay/cs_test_qa1234567890',
        };
      case 'gateway-status':
        expect(body['operation'], operation);
        return result;
      default:
        throw StateError('unexpected $action');
    }
  }

  Map<String, dynamic> get result => {
    'store_id': 'store-aurora',
    'order_id': 'order-qa',
    'stage': expired
        ? 'cancelled'
        : gatewayPaid
        ? 'paid_gateway_test'
        : 'awaiting_payment',
    'total_cents': 15000,
    if (postalEnabled &&
        (lastInput?['fulfillment'] as Map?)?['method'] == 'delivery')
      'address_status': postalUnavailable ? 'manual_review' : 'cep_matched',
    if (trackingEnabled) ...{
      'tracking_code': trackingCode,
      'tracking_expires_at': DateTime.now()
          .add(const Duration(days: 90))
          .toUtc()
          .toIso8601String(),
    },
    if (gatewayChosen) ...{
      'payment_timing': 'gateway_test',
      'gateway_state': gatewayPaid
          ? 'paid_test'
          : gatewayOpened
          ? 'open'
          : 'reserved',
    },
    if (timed || gatewayChosen) ...{
      'reservation_expires_at': holdDeadline,
      'reservation_state': expired
          ? 'released'
          : gatewayPaid
          ? 'settled'
          : 'held',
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
  Future<bool> Function(Uri)? openGateway,
  TrackingStorage trackingStorage = const SecureTrackingStorage(),
  bool hasReferral = false,
  bool referralInvalid = false,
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
        hasReferral: hasReferral,
        referralInvalid: referralInvalid,
        storage: api.receipt,
        openGateway: openGateway,
        trackingStorage: trackingStorage,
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

Future<void> enterAddressField(
  WidgetTester t,
  String label,
  String text,
) async {
  // Field semantics label is the surrounding InputDecorator, not a public property of TextFormField.
  final finder = find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );
  await t.ensureVisible(finder);
  await t.enterText(finder, text);
  await t.pumpAndSettle();
}

Future<void> startDelivery(WidgetTester t) async {
  await t.enterText(find.byType(TextFormField).at(0), 'Cliente QA');
  await t.enterText(find.byType(TextFormField).at(1), '85900000000');
  await click(t, 'Continuar para entrega');
  await click(t, 'Receber no endereço');
}

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('CEP fills address and preserves number at ${size.width}', (
      t,
    ) async {
      final shop = await setup(), api = CheckoutFake()..postalEnabled = true;
      await mount(t, shop, api, size: size);
      await startDelivery(t);
      await enterAddressField(t, 'CEP', '60123-456');
      await enterAddressField(t, 'Número', '42');
      await click(t, 'Buscar CEP');
      expect(find.textContaining('CEP localizado'), findsOneWidget);
      expect(find.text('Rua QA'), findsOneWidget);
      expect(find.text('Fortaleza'), findsOneWidget);
      expect(find.text('42'), findsOneWidget);
      await click(t, 'Autorizo o uso dos meus dados para este pedido.');
      await click(t, 'Revisar pedido');
      expect(find.textContaining('CEP confere com o endereço'), findsOneWidget);
      expect((api.lastInput!['fulfillment'] as Map)['number'], '42');
      expect((api.lastInput!['fulfillment'] as Map)['cep'], '60123-456');
      await click(t, r'Confirmar pedido • R$ 150,00');
      expect(find.text('Pedido recebido!'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      shop.dispose();
    });
  }
  testWidgets(
    'postal outage permits manual review, never tells customer to pay early',
    (t) async {
      final shop = await setup(),
          api = CheckoutFake()
            ..postalEnabled = true
            ..postalUnavailable = true;
      await mount(t, shop, api);
      await startDelivery(t);
      await enterAddressField(t, 'CEP', '60123-459');
      await click(t, 'Buscar CEP');
      expect(find.textContaining('Consulta indisponível'), findsOneWidget);
      for (final entry in {
        'Cidade': 'Fortaleza',
        'UF': 'CE',
        'Rua / avenida': 'Rua QA',
        'Número': '42',
        'Bairro': 'Bairro QA',
      }.entries) {
        await enterAddressField(t, entry.key, entry.value);
      }
      await click(t, 'Autorizo o uso dos meus dados para este pedido.');
      await click(t, 'Revisar pedido');
      expect(find.text('Endereço em revisão'), findsOneWidget);
      await click(t, r'Confirmar pedido • R$ 150,00');
      expect(
        find.textContaining('Não efetue pagamento antes da confirmação'),
        findsOneWidget,
      );
      await t.pumpWidget(const SizedBox());
      shop.dispose();
    },
  );
  testWidgets(
    'late lookup response cannot overwrite a newly typed CEP or number',
    (t) async {
      final shop = await setup(),
          api = CheckoutFake()
            ..postalEnabled = true
            ..postalWait = Completer<Map<String, dynamic>>();
      await mount(t, shop, api);
      await startDelivery(t);
      await enterAddressField(t, 'CEP', '60123-456');
      final button = find.text('Buscar CEP');
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pump();
      final cep = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'CEP',
      );
      await t.ensureVisible(cep);
      await t.enterText(cep, '60123-457');
      await t.pump();
      api.postalWait!.complete({
        'store_id': 'store-aurora',
        'cep': '60123456',
        'status': 'found',
        'reference': {
          'cep': '60123456',
          'city': 'Fortaleza',
          'state': 'CE',
          'street': 'Rua QA',
          'district': 'Bairro QA',
        },
      });
      await t.pumpAndSettle();
      expect(find.text('Rua QA'), findsNothing);
      expect(find.textContaining('CEP localizado'), findsNothing);
      await t.pumpWidget(const SizedBox());
      shop.dispose();
    },
  );

  testWidgets(
    'pedido confirmado salva código na história e abre jornada sem login',
    (t) async {
      final shop = await setup(),
          api = CheckoutFake()..trackingEnabled = true,
          memory = TrackingMemory();
      await mount(t, shop, api, trackingStorage: memory);
      await fill(t);
      await click(t, r'Confirmar pedido • R$ 150,00');
      expect(memory.entries.single.code, trackingCode);
      await click(t, 'Acompanhar pedido');
      expect(find.text('Jornada do pedido'), findsOneWidget);
      expect(api.calls.last, 'track');
      expect(api.calls.where((x) => x == 'submit').length, 1);
      await t.pumpWidget(const SizedBox());
      shop.dispose();
    },
  );

  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'gateway teste explícito, link seguro e confirmação somente do servidor ${size.width}',
      (t) async {
        final shop = await setup(),
            api = CheckoutFake()..gatewayAvailable = true;
        final opened = <Uri>[];
        await mount(
          t,
          shop,
          api,
          size: size,
          openGateway: (uri) async {
            opened.add(uri);
            return true;
          },
        );
        await t.enterText(find.byType(TextFormField).at(0), 'Cliente QA');
        await t.enterText(find.byType(TextFormField).at(1), '85900000000');
        await click(t, 'Continuar para entrega');
        await click(t, 'Cartão online • TESTE');
        await click(t, 'Autorizo o uso dos meus dados para este pedido.');
        await click(t, 'Revisar pedido');
        expect(
          find.textContaining('Somente sandbox hospedado'),
          findsOneWidget,
        );
        await click(t, r'Confirmar pedido • R$ 150,00');
        expect(
          find.text('AMBIENTE DE TESTE • Não use cartão real.'),
          findsOneWidget,
        );
        expect(opened, isEmpty);
        await click(t, 'Preparar sessão de teste');
        expect(opened, isEmpty);
        await click(t, 'Abrir pagamento de teste');
        expect(opened.single.host, 'checkout.stripe.com');
        expect(
          find.textContaining('Pedido de teste reservado'),
          findsOneWidget,
        );
        api.gatewayPaid = true;
        await click(t, 'Atualizar confirmação');
        expect(
          find.textContaining('Pagamento de teste confirmado pelo provedor'),
          findsOneWidget,
        );
        expect(api.calls.where((x) => x == 'submit').length, 1);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        shop.dispose();
      },
    );
  }
  testWidgets('checkout não abre link de pagamento fora de Stripe teste', (
    t,
  ) async {
    final shop = await setup(),
        api = CheckoutFake()
          ..gatewayAvailable = true
          ..maliciousLink = true;
    final opened = <Uri>[];
    await mount(
      t,
      shop,
      api,
      openGateway: (uri) async {
        opened.add(uri);
        return true;
      },
    );
    await t.enterText(find.byType(TextFormField).at(0), 'Cliente QA');
    await t.enterText(find.byType(TextFormField).at(1), '85900000000');
    await click(t, 'Continuar para entrega');
    await click(t, 'Cartão online • TESTE');
    await click(t, 'Autorizo o uso dos meus dados para este pedido.');
    await click(t, 'Revisar pedido');
    await click(t, r'Confirmar pedido • R$ 150,00');
    await click(t, 'Preparar sessão de teste');
    expect(
      find.textContaining('Link de pagamento de teste inválido'),
      findsOneWidget,
    );
    expect(find.text('Abrir pagamento de teste'), findsNothing);
    expect(opened, isEmpty);
    await t.pumpWidget(const SizedBox());
    shop.dispose();
  });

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
  testWidgets(
    'referred and ambiguous links never open new native checkout options',
    (tester) async {
      final shop = await setup(), api = CheckoutFake();
      addTearDown(shop.dispose);
      await mount(tester, shop, api, hasReferral: true);
      expect(api.calls, isEmpty);
      expect(
        find.text('Compras com indicação são concluídas na loja original.'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'invalid referral requires original link and never calls checkout',
    (tester) async {
      final shop = await setup(), api = CheckoutFake();
      addTearDown(shop.dispose);
      await mount(tester, shop, api, hasReferral: true, referralInvalid: true);
      expect(api.calls, isEmpty);
      expect(
        find.text('Indicação inválida. Abra novamente o link original.'),
        findsOneWidget,
      );
    },
  );
}
