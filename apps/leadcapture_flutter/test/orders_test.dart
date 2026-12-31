import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/orders/api.dart';
import 'package:leadcapture_flutter/src/orders/controller.dart';
import 'package:leadcapture_flutter/src/orders/page.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'dashboard_test.dart' show Ws;
import 'desktop_navigation_test.dart' show MemoryDesktopMenuStore;

const s = Session('fixture-token', {'id': 'qa'});
JsonMap row(String id) => {
  'id': id,
  'customer_name': 'Cliente QA',
  'business_status': 'em_preparacao',
  'canonical_status': 'criado',
  'payment_state': 'review',
  'total_cents': 12500,
  'channel': 'Site',
  'payment_method': 'pix',
  'created_at': '2026-12-28T10:00:00Z',
};
JsonMap list(String brand, String page) => {
  'success': true,
  'brand_id': brand,
  'period': {'days': 30, 'zone': 'America/Sao_Paulo'},
  'page': int.parse(page),
  'orders': [row('order-1')],
  'period_count': 1,
  'total': 1,
  'placed_cents': 12500,
  'pending_count': 0,
  'review_count': 1,
};
JsonMap detail(String brand, String id) => {
  'success': true,
  'brand_id': brand,
  'order': row(id),
  'items': [
    {'name': 'Kit QA', 'quantity': 2, 'unit_cents': 6250, 'total_cents': 12500},
  ],
  'timeline': [],
  'payment_records_state': 'available',
  'payment_records': {'records': 1, 'marked_paid_records': 0},
  'confirmed_net_cents': null,
};

class Api implements OrdersBackend {
  final calls = <String>[];
  Completer<JsonMap>? delayed;
  bool fail = false;
  @override
  Future<JsonMap> list(Session s, String brand, Map<String, String> f) async {
    calls.add(
      '$brand:${f['status']}:${f['search']}:${f['page']}:${f['payment_state']}',
    );
    if (fail) throw const ApiFailure('Falha simulada');
    return globalList(brand, f['page']!);
  }

  @override
  Future<JsonMap> detail(Session s, String brand, String id) async {
    calls.add('$brand:$id');
    return delayed != null ? delayed!.future : globalDetail(brand, id);
  }
}

JsonMap globalList(String b, String p) => list(b, p);
JsonMap globalDetail(String b, String id) => detail(b, id);
void main() {
  test('HTTP exact scope and GET only; return mismatch refused', () async {
    final api = HttpOrdersBackend(
      origin: 'https://api.example.invalid',
      client: MockClient((req) async {
        expect(req.method, 'GET');
        expect(req.headers['x-brand-id'], 'brand-a');
        expect(req.headers['authorization'], 'Bearer fixture-token');
        return http.Response(
          jsonEncode(
            req.url.path.endsWith('orders-native')
                ? list('brand-b', '1')
                : detail('brand-a', 'different'),
          ),
          200,
        );
      }),
    );
    await expectLater(
      api.list(s, 'brand-a', {
        'page': '1',
        'days': '30',
        'zone': 'America/Sao_Paulo',
      }),
      throwsA(isA<ApiFailure>()),
    );
    await expectLater(
      api.detail(s, 'brand-a', 'order-1'),
      throwsA(isA<ApiFailure>()),
    );
  });
  test(
    'organization switch discards late order detail and resets filters',
    () async {
      final api = Api(), state = OrdersController(s, Ws(), api);
      await state.initialize();
      await state.filter(query: 'Ana', state: 'pago');
      api.delayed = Completer<JsonMap>();
      final old = state.select('order-1');
      await state.initialize(const BrandChoice('brand-b', 'B'));
      api.delayed!.complete(detail('brand-a', 'order-1'));
      await old;
      expect(state.brand!.id, 'brand-b');
      expect(state.detail, isNull);
      expect(state.selected, isNull);
      expect(state.search, '');
      expect(state.status, '');
      state.dispose();
    },
  );
  test(
    'failed refresh clears prior rows rather than showing misleading state',
    () async {
      final api = Api(), state = OrdersController(s, Ws(), api);
      await state.initialize();
      await state.select('order-1');
      expect(state.detail, isNotNull);
      api.fail = true;
      await state.refresh();
      expect(state.snapshot, isNull);
      expect(state.detail, isNull);
      expect(state.error, 'Falha simulada');
      state.dispose();
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('orders responsive list and detail ${size.width}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = Api(), ws = Ws();
      await t.pumpWidget(
        DesktopMenuHost(
          store: MemoryDesktopMenuStore(),
          child: MaterialApp(
            theme: leadTheme(),
            home: OrdersPage(
              session: s,
              workspace: ws,
              backend: api,
              onLogout: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Pedidos e vendas'), findsOneWidget);
      expect(find.text('Cliente QA'), findsOneWidget);
      if (size.width == 390) {
        t.view.viewInsets = const FakeViewPadding(bottom: 320);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.byType(TextField), findsOneWidget);
        t.view.resetViewInsets();
        await t.pumpAndSettle();
      }
      await t.tap(find.text('Revisar pagamento'));
      await t.pumpAndSettle();
      expect(api.calls.last.endsWith(':review'), isTrue);
      await t.tap(find.text('Revisar pagamento'));
      await t.pumpAndSettle();
      expect(api.calls.last.endsWith(':'), isTrue);
      await t.tap(find.text('Cliente QA'));
      await t.pumpAndSettle();
      expect(find.text('Revisar pagamento'), findsWidgets);
      expect(find.text('Situação e pagamento'), findsOneWidget);
      if (size.width >= 1160) {
        final count = api.calls.length;
        await t.tap(find.byKey(const ValueKey('desktop-menu-icons')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('desktop-icon-rail')), findsOneWidget);
        expect(find.text('Situação e pagamento'), findsOneWidget);
        expect(api.calls.length, count);
      }
      expect(ws.chatCalls, 0);
      expect(t.takeException(), isNull);
      await t.tap(find.byTooltip('Voltar aos pedidos'));
      await t.pumpAndSettle();
      expect(find.text('Pedidos recentes'), findsOneWidget);
    });
  }
}
