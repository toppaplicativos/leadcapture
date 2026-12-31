import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:leadcapture_flutter/main.dart';
import 'entry_test.dart' show FakeBackend, MemoryStore;
import 'workspace_fixture.dart' show FakeWorkspace;
import 'storefront_test.dart' show CartMemory;
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/storefront/api.dart';
import 'package:leadcapture_flutter/src/storefront/tracking.dart';
import 'package:leadcapture_flutter/src/design.dart';

final trackingCode = 'ab' * 32;
final trackStore = PublicStore.fromJson({
  'id': 'store-aurora',
  'slug': 'aurora',
  'name': 'Aurora Studio',
  'primary': '#315443',
  'open': true,
});

class TrackingMemory implements TrackingStorage {
  final entries = <TrackedOrder>[];
  @override
  Future<List<TrackedOrder>> read(String storeId) async => List.of(entries);
  @override
  Future<void> add(String storeId, TrackedOrder order) async {
    entries.removeWhere((x) => x.orderId == order.orderId);
    entries.insert(0, order);
  }

  @override
  Future<void> remove(String storeId, String orderId) async {
    entries.removeWhere((x) => x.orderId == orderId);
  }
}

class TrackingFake implements CheckoutBackend, StorefrontBackend {
  int catalogCalls = 0;
  @override
  Future<StoreCatalog> catalog(String slug) async {
    catalogCalls++;
    return StoreCatalog.fromJson({
      'success': true,
      'store': {
        'id': 'store-aurora',
        'slug': 'aurora',
        'name': 'Aurora Studio',
        'primary': '#315443',
      },
      'products': <dynamic>[],
    });
  }

  final calls = <Map<String, dynamic>>[];
  bool failed = false, delivered = false, foreign = false;
  @override
  Future<Map<String, dynamic>> checkout(
    String slug,
    String action,
    Map<String, dynamic> body,
  ) async {
    expect(slug, 'aurora');
    expect(action, 'track');
    expect(body['store_id'], 'store-aurora');
    calls.add(body);
    if (failed) throw const ApiFailure('indisponível', status: 503);
    expect(body['code'], trackingCode);
    return {
      'success': true,
      'store_id': foreign ? 'foreign' : 'store-aurora',
      'order_id': 'order-qa',
      'stage': delivered ? 'delivered' : 'preparing',
      'total_cents': 10350,
      'shipping_cents': 0,
      'item_count': 1,
      'payment_timing': 'manual',
      'fulfillment': 'pickup',
      'created_at': '2026-12-29T03:10:00Z',
      'tracking_expires_at': DateTime.now()
          .add(const Duration(days: 90))
          .toIso8601String(),
      'reservation_state': 'settled',
      'reservation_expires_at': '2026-12-29T03:40:00Z',
      'milestones': [
        {'stage': 'awaiting_payment', 'at': '2026-12-29T03:10:00Z'},
        {'stage': 'paid_manual', 'at': '2026-12-29T03:12:00Z'},
        {'stage': 'preparing', 'at': '2026-12-29T03:15:00Z'},
        if (delivered) {'stage': 'delivered', 'at': '2026-12-29T03:30:00Z'},
      ],
    };
  }
}

Widget trackingApp(TrackingFake api, TrackingMemory memory, {String? code}) =>
    MaterialApp(
      theme: leadTheme(),
      home: PublicTrackingPage(
        store: trackStore,
        backend: api,
        accent: const Color(0xff315443),
        initialCode: code,
        storage: memory,
      ),
    );
void main() {
  testWidgets(
    'normalização de URL mantém fragmento capturado antes do roteador',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      t.binding.platformDispatcher.defaultRouteNameTestValue =
          '/vitrine/aurora/pedido';
      addTearDown(t.binding.platformDispatcher.clearDefaultRouteNameTestValue);
      final api = TrackingFake();
      await t.pumpWidget(
        LeadCaptureApp(
          backend: FakeBackend(),
          store: MemoryStore(),
          workspace: FakeWorkspace(),
          storefront: api,
          shoppingStore: CartMemory(),
          initialTrackingUri: Uri.parse(
            'https://qa.example/vitrine/aurora/pedido#$trackingCode',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(api.calls.length, 1);
      expect(find.text('Jornada do pedido'), findsOneWidget);
    },
  );

  test('consulta HTTP POST sem bearer e sem código na URL', () async {
    final api = HttpStorefrontBackend(
      client: MockClient((r) async {
        expect(r.method, 'POST');
        expect(
          r.url.path,
          '/api/storefront-native/public/stores/aurora/checkout/track',
        );
        expect(r.url.toString().contains(trackingCode), false);
        expect(r.headers.containsKey('Authorization'), false);
        expect(jsonDecode(r.body), {
          'store_id': 'store-aurora',
          'code': trackingCode,
        });
        return http.Response('{"success":true,"store_id":"store-aurora"}', 200);
      }),
    );
    await api.checkout('aurora', 'track', {
      'store_id': 'store-aurora',
      'code': trackingCode,
    });
  });
  testWidgets(
    'link público com fragmento recupera jornada sem login ou landing',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      t.binding.platformDispatcher.defaultRouteNameTestValue =
          '/vitrine/aurora/pedido#$trackingCode';
      addTearDown(t.binding.platformDispatcher.clearDefaultRouteNameTestValue);
      final api = TrackingFake(), auth = FakeBackend();
      await t.pumpWidget(
        LeadCaptureApp(
          backend: auth,
          store: MemoryStore(),
          workspace: FakeWorkspace(),
          storefront: api,
          shoppingStore: CartMemory(),
        ),
      );
      await t.pumpAndSettle();
      expect(api.catalogCalls, 1);
      expect(api.calls.length, 1);
      expect(auth.loginCalls, 0);
      expect(find.text('Jornada do pedido'), findsOneWidget);
      expect(
        t.state<NavigatorState>(find.byType(Navigator).first).canPop(),
        false,
      );
    },
  );

  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('consulta pública, salvar e atualizar em ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = TrackingFake(), memory = TrackingMemory();
      await t.pumpWidget(trackingApp(api, memory, code: trackingCode));
      await t.pumpAndSettle();
      expect(find.text('Em preparação'), findsWidgets);
      expect(api.calls.length, 1);
      final save = find.text('Salvar neste aparelho');
      await t.ensureVisible(save);
      await t.tap(save);
      await t.pumpAndSettle();
      expect(memory.entries.single.code, trackingCode);
      api.delivered = true;
      final update = find.text('Atualizar andamento');
      await t.ensureVisible(update);
      await t.tap(update);
      await t.pumpAndSettle();
      expect(find.text('Retirado'), findsWidgets);
      expect(api.calls.length, 2);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'código inválido não consulta; resposta de outra marca recusada; atualização falha sem perder contexto',
    (t) async {
      final api = TrackingFake(), memory = TrackingMemory();
      await t.pumpWidget(trackingApp(api, memory));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'abc');
      await t.tap(find.text('Consultar pedido'));
      await t.pumpAndSettle();
      expect(api.calls, isEmpty);
      expect(find.textContaining('64 caracteres'), findsOneWidget);
      api.foreign = true;
      await t.enterText(find.byType(TextField), trackingCode);
      await t.tap(find.text('Consultar pedido'));
      await t.pumpAndSettle();
      expect(find.text('Em preparação'), findsNothing);
      expect(find.textContaining('Não foi possível consultar'), findsOneWidget);
      api.foreign = false;
      await t.tap(find.text('Consultar pedido'));
      await t.pumpAndSettle();
      expect(find.text('Em preparação'), findsWidgets);
      api.failed = true;
      final update = find.text('Atualizar andamento');
      await t.ensureVisible(update);
      await t.tap(update);
      await t.pumpAndSettle();
      expect(find.textContaining('última confirmação'), findsOneWidget);
      expect(find.text('Em preparação'), findsWidgets);
    },
  );
}
