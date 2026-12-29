import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:leadcapture_flutter/main.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/inventory/api.dart';
import 'package:leadcapture_flutter/src/inventory/controller.dart';
import 'package:leadcapture_flutter/src/inventory/page.dart';
import 'package:leadcapture_flutter/src/orders/operations.dart';
import 'dashboard_test.dart' show Ws;
import 'desktop_navigation_test.dart' show MemoryDesktopMenuStore;
import 'entry_test.dart' show FakeBackend, MemoryStore;

const s = Session('fixture-token', {'id': 'qa'});
JsonMap product(
  String id, {
  String status = 'normal',
  int current = 10,
  int reserved = 2,
}) => {
  'id': id,
  'name': id == 'p1' ? 'Kit QA' : 'Produto divergente',
  'type': 'physical_product',
  'unit': 'unidade',
  'active': true,
  'status': status,
  'stock_current': current,
  'stock_reserved': reserved,
  'stock_available': current - reserved,
  'stock_min': 3,
  'catalog_available': current - reserved,
  'reserved_sum': reserved,
  'reservation_count': 1,
  'mirror_count': 1,
  'mirror_available': current - reserved,
};
JsonMap movement = {
  'id': 'm1',
  'product_id': 'p1',
  'product_name': 'Kit QA',
  'type': 'entrada',
  'source': 'manual',
  'quantity': 5,
  'stock_before': 5,
  'stock_after': 10,
  'reason': 'Reposição QA',
  'created_at': '2026-12-29T10:00:00Z',
};

class Mark implements OrderOperationMarker {
  final map = <String, String>{};
  bool fail = false;
  @override
  Future<String?> read(Session s, String b) async => map[b];
  @override
  Future<void> put(Session s, String b, String id) async {
    if (fail) throw StateError('fail');
    map[b] = id;
  }

  @override
  Future<void> clear(Session s, String b) async => map.remove(b);
}

class Api implements InventoryBackend {
  int current = 10, reserved = 2, posts = 0, quotes = 0;
  bool lost = false, invalidQuote = false;
  JsonMap? receipt;
  Completer<JsonMap>? delayed;
  JsonMap list(String b, String page) => {
    'brand_id': b,
    'page': int.parse(page),
    'total_products': 2,
    'reconciled': 1,
    'alerts': 0,
    'review': 1,
    'untracked': 0,
    'current': current,
    'reserved': reserved,
    'available': current - reserved,
    'total': 2,
    'items': [product('p1', current: current), product('p2', status: 'review')],
  };
  JsonMap detail(String b, String id) => {
    'brand_id': b,
    'product': product(
      id,
      current: current,
      status: id == 'p1' ? 'normal' : 'review',
    ),
    'editable': id == 'p1',
    'movements': [movement],
    'reservations': [
      {
        'id': 'r',
        'order_id': 'order-qa',
        'quantity': 2,
        'status_pedido': 'aguardando_pagamento',
      },
    ],
  };
  @override
  Future<JsonMap> get(
    Session s,
    String b,
    String path, [
    Map<String, String>? params,
  ]) async {
    if (path == '') return list(b, params!['page']!);
    if (path == '/movements') {
      return {
        'brand_id': b,
        'page': 1,
        'total': 1,
        'items': [movement],
      };
    }
    if (path == '/expeditions') {
      return {
        'brand_id': b,
        'page': 1,
        'total': 1,
        'available': true,
        'operations_enabled': false,
        'ready': 1,
        'preparing': 0,
        'in_transit': 0,
        'delivered': 0,
        'items': [
          {
            'order_id': 'order-qa',
            'stage': 'ready',
            'items_count': 1,
            'total_units': 2,
          },
        ],
      };
    }
    if (path.startsWith('/receipts/')) {
      return {'brand_id': b, 'receipt': receipt};
    }
    return delayed != null ? delayed!.future : detail(b, path.split('/').last);
  }

  @override
  Future<JsonMap> post(Session s, String b, String path, JsonMap body) async {
    if (path.endsWith('/quote')) {
      quotes++;
      final n = body['action'] == 'entry'
          ? current + (body['quantity'] as int)
          : body['action'] == 'exit'
          ? current - (body['quantity'] as int)
          : body['quantity'];
      return {
        'brand_id': b,
        'quote': {
          'product_id': 'p1',
          ...body,
          'revision': 'a' * 64,
          'before': {
            'current': current,
            'reserved': reserved,
            'available': current - reserved,
          },
          'after': {
            'current': invalidQuote ? n + 1 : n,
            'reserved': reserved,
            'available': (invalidQuote ? n + 1 : n) - reserved,
          },
        },
      };
    }
    if (path.endsWith('/move')) {
      posts++;
      expect(body['confirm'], true);
      expect(body['revision'], 'a' * 64);
      final before = current;
      current += (body['movement']['quantity'] as int);
      receipt = {
        'operation_id': body['operation_id'],
        'product_id': 'p1',
        'state': 'confirmed',
        'before': {
          'current': before,
          'reserved': reserved,
          'available': before - reserved,
        },
        'after': {
          'current': current,
          'reserved': reserved,
          'available': current - reserved,
        },
      };
      if (lost) throw const ApiFailure('ACK perdido');
    }
    return {'brand_id': b, 'receipt': receipt};
  }
}

void main() {
  const move = {'action': 'entry', 'quantity': 5, 'reason': 'Reposição QA'};
  test('HTTP explicit scope refuses mismatched organization', () async {
    final a = HttpInventoryBackend(
      origin: 'https://api.example.invalid',
      client: MockClient((r) async {
        expect(r.headers['x-brand-id'], 'brand-a');
        expect(r.headers['authorization'], 'Bearer fixture-token');
        return http.Response(
          jsonEncode({'success': true, 'brand_id': 'brand-b'}),
          200,
        );
      }),
    );
    await expectLater(a.get(s, 'brand-a', ''), throwsA(isA<ApiFailure>()));
  });
  test(
    'quote verified before any write; lost ACK recover without replay; reservations unchanged',
    () async {
      final a = Api()..lost = true, c = InventoryController(s, Ws(), a, Mark());
      await c.initialize();
      await c.select('p1');
      final q = await c.review(move);
      expect(q?['after']['available'], 13);
      expect(a.posts, 0);
      await c.apply(move, q!);
      expect(c.pending, isNotNull);
      expect(a.posts, 1);
      await c.apply(move, q);
      expect(a.posts, 1);
      await c.recover();
      expect(c.pending, isNull);
      expect(c.receipt?['after']['reserved'], 2);
      expect(c.detail?['product']['stock_available'], 13);
      expect(a.posts, 1);
      c.dispose();
    },
  );
  test(
    'divergence, storage failure, stale/mismatched quote cannot write',
    () async {
      final a = Api(),
          m = Mark()..fail = true,
          c = InventoryController(s, Ws(), a, m);
      await c.initialize();
      await c.select('p2');
      expect(c.canWrite, false);
      expect(await c.review(move), isNull);
      await c.select('p1');
      a.invalidQuote = true;
      expect(await c.review(move), isNull);
      a.invalidQuote = false;
      final q = await c.review(move);
      await c.apply(move, q!);
      expect(a.posts, 0);
      c.dispose();
    },
  );
  test('switch brand drops old stock detail', () async {
    final a = Api(), c = InventoryController(s, Ws(), a, Mark());
    await c.initialize();
    a.delayed = Completer();
    final old = c.select('p1');
    await c.initialize(const BrandChoice('brand-b', 'B'));
    a.delayed!.complete(a.detail('brand-a', 'p1'));
    await old;
    expect(c.brand!.id, 'brand-b');
    expect(c.detail, isNull);
    c.dispose();
  });
  testWidgets('deep link estoque returns after authenticating', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    FlutterSecureStorage.setMockInitialValues({});
    final auth = FakeBackend();
    await t.pumpWidget(
      LeadCaptureApp(
        backend: auth,
        store: MemoryStore(),
        workspace: Ws(),
        inventory: Api(),
        desktopMenuStore: MemoryDesktopMenuStore(),
      ),
    );
    await t.pumpAndSettle();
    unawaited(
      t.state<NavigatorState>(find.byType(Navigator)).pushNamed('/estoque'),
    );
    await t.pumpAndSettle();
    expect(find.text('Entrar no painel'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).first, 'qa@example.invalid');
    await t.enterText(find.byType(TextFormField).last, 'fixture-password');
    await t.ensureVisible(find.text('Entrar na organização'));
    await t.tap(find.text('Entrar na organização'));
    await t.pumpAndSettle();
    expect(find.byType(InventoryPage), findsOneWidget);
    expect(find.text('Kit QA'), findsOneWidget);
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('stock responsive, movement review and queue ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final a = Api();
      await t.pumpWidget(
        DesktopMenuHost(
          store: MemoryDesktopMenuStore(),
          child: MaterialApp(
            theme: leadTheme(),
            home: InventoryPage(
              session: s,
              workspace: Ws(),
              backend: a,
              marker: Mark(),
              onLogout: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Kit QA'), findsOneWidget);
      await t.tap(find.text('Kit QA'));
      await t.pumpAndSettle();
      expect(find.text('Ficha de estoque'), findsOneWidget);
      await t.ensureVisible(find.text('Registrar movimento'));
      await t.tap(find.text('Registrar movimento'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('stock-quantity')), '5');
      await t.enterText(find.byKey(const Key('stock-reason')), 'Reposição QA');
      await t.ensureVisible(find.text('Revisar movimento'));
      await t.tap(find.text('Revisar movimento'));
      await t.pumpAndSettle();
      expect(a.posts, 0);
      expect(find.text('10 → 15'), findsOneWidget);
      expect(find.text('2 → 2'), findsOneWidget);
      await t.tap(find.text('Confirmar movimentação'));
      await t.pumpAndSettle();
      expect(a.posts, 1);
      expect(
        find.text('Movimentação confirmada. Reservas preservadas.'),
        findsWidgets,
      );
      if (size.width < 690) {
        await t.ensureVisible(find.byTooltip('Voltar ao estoque'));
        await t.tap(find.byTooltip('Voltar ao estoque'));
        await t.pumpAndSettle();
      }
      await t.tap(find.text('Histórico'));
      await t.pumpAndSettle();
      expect(find.text('Histórico do inventário'), findsOneWidget);
      await t.tap(find.text('Expedição'));
      await t.pumpAndSettle();
      expect(find.text('Fila de expedição'), findsOneWidget);
      expect(find.text('Pedido #ORDER-QA'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
