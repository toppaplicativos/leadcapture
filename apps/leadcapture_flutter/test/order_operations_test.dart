import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/orders/operations.dart';
import 'package:leadcapture_flutter/src/orders/operations_page.dart';
import 'package:leadcapture_flutter/src/design.dart';

const session = Session('qa-token', {'id': 'qa'});
const sale = {
  'customer_name': 'Cliente QA',
  'customer_phone': null,
  'customer_email': null,
  'payment_method': 'pix',
  'channel': 'Balcão',
  'items': [
    {'product_id': 'kit', 'quantity': 1},
  ],
};

class Marker implements OrderOperationMarker {
  String? value;
  bool fail = false;
  @override
  Future<String?> read(Session s, String b) async => value;
  @override
  Future<void> put(Session s, String b, String id) async {
    if (fail) throw StateError('storage unavailable');
    value = id;
  }

  @override
  Future<void> clear(Session s, String b) async {
    value = null;
  }
}

class Api implements OrderOpsBackend {
  bool enabled = true, lose = false;
  String? addressStatus;
  int writes = 0;
  String stage = 'awaiting_payment';
  int rev = 1;
  final receipts = <String, JsonMap>{};
  final calls = <String>[];
  @override
  Future<JsonMap> get(
    Session s,
    String b,
    String path, [
    Map<String, String>? q,
  ]) async {
    expect(b, 'brand-a');
    calls.add('GET $path');
    if (path == '/capability') return {'enabled': enabled};
    if (path == '/catalog') {
      return {
        'products': [
          {
            'id': 'kit',
            'name': 'Kit QA',
            'price_cents': 12500,
            'promo_cents': null,
            'stock_quantity': 8,
          },
        ],
      };
    }
    if (path == '/notices') {
      return {
        'notices': [
          {
            'order_id': 'order-qa',
            'event': stage,
            'created_at': '2026-12-28T23:00:00Z',
          },
        ],
      };
    }
    if (path.startsWith('/receipts/')) {
      return {'receipt': receipts[path.split('/').last]};
    }
    if (path == '/orders/order-qa') {
      return {
        'operation': {
          'order_id': 'order-qa',
          'stage': stage,
          'revision': rev,
          'total_cents': 12500,
          if (addressStatus != null) ...{
            'address_status': addressStatus,
            'delivery_address': {
              'street': 'Rua QA',
              'number': '42',
              'district': 'QA',
              'city': 'Fortaleza',
              'state': 'CE',
              'cep': '60123456',
              'complement': '',
            },
          },
          'actions': stage == 'awaiting_payment'
              ? [
                  addressStatus == 'manual_review'
                      ? 'confirm_address'
                      : 'record_payment',
                  'cancel',
                ]
              : stage == 'paid_manual'
              ? ['prepare']
              : [],
        },
      };
    }
    return {};
  }

  @override
  Future<JsonMap> post(Session s, String b, String path, JsonMap body) async {
    expect(b, 'brand-a');
    calls.add('POST $path');
    if (path == '/quote') {
      return {
        'quote_revision': 'a' * 64,
        'total_cents': 12500,
        'items': [
          {
            'name': 'Kit QA',
            'quantity': 1,
            'total_cents': 12500,
            'tracked': true,
          },
        ],
      };
    }
    if (path.endsWith('/retire')) {
      final id = path.split('/')[2];
      return {
        'receipt': receipts.putIfAbsent(
          id,
          () => {
            'operation_id': id,
            'order_id': '',
            'revision': 0,
            'stage': 'retired',
          },
        ),
      };
    }
    expect(body['confirm'], true);
    writes++;
    final id = str(body['operation_id']);
    if (path.endsWith('/transition')) {
      expect(body['revision'], rev);
      if (body['action'] == 'confirm_address') {
        expect(addressStatus, 'manual_review');
        addressStatus = 'merchant_confirmed';
      } else {
        stage = 'paid_manual';
      }
      rev++;
    }
    final r = {
      'operation_id': id,
      'order_id': 'order-qa',
      'stage': stage,
      'revision': rev,
      'total_cents': 12500,
    };
    receipts[id] = r;
    if (lose) {
      lose = false;
      throw const ApiFailure('Resposta perdida');
    }
    return {'receipt': r};
  }
}

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('merchant reviews address before payment at ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = Api()..addressStatus = 'manual_review';
      await t.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: OrderOperationsPage(
            session: session,
            brand: 'brand-a',
            brandName: 'Aurora QA',
            backend: api,
            marker: Marker(),
            orderId: 'order-qa',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('REVISÃO DE ENDEREÇO'), findsOneWidget);
      expect(find.text('Registrar recebimento externo'), findsNothing);
      final button = find.text('Confirmar endereço revisado');
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
      expect(api.writes, 0);
      expect(find.textContaining('verificou com o cliente'), findsOneWidget);
      await t.tap(find.text('Confirmar').last);
      await t.pumpAndSettle();
      expect(api.writes, 1);
      expect(api.stage, 'awaiting_payment');
      expect(api.addressStatus, 'merchant_confirmed');
      await t.ensureVisible(find.text('Registrar recebimento externo'));
      await t.pumpAndSettle();
      expect(find.text('Registrar recebimento externo'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  test(
    'quote only does not write; marker before POST; lost response recovered without second mutation',
    () async {
      final api = Api()..lose = true,
          marker = Marker(),
          c = OrderOpsController(session, 'brand-a', api, marker);
      await c.initialize();
      await c.preview(Map<String, dynamic>.from(sale));
      expect(api.writes, 0);
      await c.submit();
      expect(api.writes, 1);
      expect(marker.value, isNotNull);
      expect(c.pending, marker.value);
      await c.submit();
      expect(api.writes, 1);
      c.dispose();
      final resumed = OrderOpsController(session, 'brand-a', api, marker);
      await resumed.initialize();
      expect(resumed.orderId, 'order-qa');
      expect(resumed.operation?['stage'], 'awaiting_payment');
      expect(marker.value, isNull);
      expect(api.writes, 1);
      resumed.dispose();
    },
  );
  test(
    'storage failure fails closed; disabled pilot and unknown marker blocked',
    () async {
      final api = Api(),
          marker = Marker()..fail = true,
          c = OrderOpsController(session, 'brand-a', api, marker);
      await c.initialize();
      await c.preview(Map<String, dynamic>.from(sale));
      await c.submit();
      expect(api.writes, 0);
      c.dispose();
      final m = Marker()..value = 'b' * 32,
          other = OrderOpsController(session, 'brand-a', api, m);
      await other.initialize();
      expect(other.pending, 'b' * 32);
      await other.recover(retire: true);
      expect(m.value, isNull);
      expect(other.receipt?['stage'], 'retired');
      expect(api.writes, 0);
      other.dispose();
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'PDV responsive quote and explicit confirmation ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = Api(), marker = Marker();
        await t.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: OrderOperationsPage(
              session: session,
              brand: 'brand-a',
              brandName: 'Aurora QA',
              backend: api,
              marker: marker,
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('Adicionar Kit QA'));
        await t.pumpAndSettle();
        if (size.width < 740) {
          await t.tap(find.text('Revisar carrinho (1)'));
          await t.pumpAndSettle();
        }
        await t.ensureVisible(
          find.widgetWithText(TextField, 'Nome do cliente'),
        );
        await t.enterText(
          find.widgetWithText(TextField, 'Nome do cliente'),
          'Cliente QA',
        );
        await t.pumpAndSettle();
        await t.ensureVisible(find.text('Revisar valores'));
        await t.tap(find.text('Revisar valores'));
        await t.pumpAndSettle();
        expect(api.writes, 0);
        await t.ensureVisible(find.text('Confirmar pedido'));
        await t.pumpAndSettle();
        await t.tap(find.text('Confirmar pedido'));
        await t.pumpAndSettle();
        expect(find.text('Registrar pedido?'), findsOneWidget);
        expect(api.writes, 0);
        await t.tap(find.text('Confirmar pedido').last);
        await t.pumpAndSettle();
        expect(api.writes, 1);
        expect(find.text('Acompanhar operação'), findsOneWidget);
        expect(find.text('Aguardando pagamento'), findsWidgets);
        expect(t.takeException(), isNull);
      },
    );
  }
}
