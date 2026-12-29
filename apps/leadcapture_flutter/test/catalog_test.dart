import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/catalog/api.dart';
import 'package:leadcapture_flutter/src/catalog/controller.dart';
import 'package:leadcapture_flutter/src/catalog/page.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'dashboard_test.dart' show Ws;
import 'entry_test.dart' show FakeBackend, MemoryStore;
import 'package:leadcapture_flutter/main.dart';
import 'desktop_navigation_test.dart' show MemoryDesktopMenuStore;

const s = Session('fixture-token', {'id': 'qa'});
JsonMap product(String id) => {
  'id': id,
  'name': 'Kit QA',
  'category_id': 'cat',
  'category_name': 'Cuidados',
  'type': 'physical_product',
  'status': 'draft',
  'active': false,
  'price_cents': 12345,
  'promo_cents': 11500,
  'unit': 'unidade',
  'description': 'Descrição QA',
  'stock_quantity': null,
  'variant_count': 0,
  'image_url': 'data:image/png;base64,AAAA',
};
JsonMap list(String b, String p, {bool enabled = true}) => {
  'brand_id': b,
  'page': int.parse(p),
  'catalog_count': 1,
  'active_count': 0,
  'draft_count': 1,
  'attention_count': 0,
  'total': 1,
  'products': [product('draft-1')],
  'categories': [
    {'id': 'cat', 'name': 'Cuidados'},
  ],
  'mutation_enabled': enabled,
};
JsonMap detail(String b, String id) => {
  'brand_id': b,
  'product': product(id),
  'editable': true,
  'revision': 'a' * 64,
  'variants': [],
  'price_tables': [],
  'advanced': {},
};

class Marker extends CatalogMarker {
  final values = <String, String>{};
  bool fail = false;
  @override
  Future<String?> read(Session s, String b) async => values[b];
  @override
  Future<void> put(Session s, String b, String id) async {
    if (fail) throw StateError('failure');
    values[b] = id;
  }

  @override
  Future<void> clear(Session s, String b) async => values.remove(b);
}

class Api implements CatalogBackend {
  bool enabled = true, lost = false;
  int posts = 0;
  JsonMap? receipt;
  Completer<JsonMap>? delayed;
  @override
  Future<JsonMap> get(
    Session s,
    String b,
    String path, [
    Map<String, String>? params,
  ]) async {
    if (path == '') return list(b, params!['page']!, enabled: enabled);
    if (path.startsWith('/receipts/')) {
      return {'brand_id': b, 'receipt': receipt};
    }
    return delayed != null ? delayed!.future : detail(b, path.substring(1));
  }

  @override
  Future<JsonMap> post(Session s, String b, String path, JsonMap body) async {
    posts++;
    expect(body['confirm'], true);
    if (path == '/drafts') {
      receipt = {
        'state': 'saved',
        'operation_id': body['operation_id'],
        'product_id': 'draft-1',
      };
      if (lost) throw const ApiFailure('ACK perdido');
    }
    return {'brand_id': b, 'receipt': receipt};
  }
}

void main() {
  testWidgets(
    'protected catalog deep link returns to native catalog after login',
    (t) async {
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
          catalog: Api(),
          desktopMenuStore: MemoryDesktopMenuStore(),
        ),
      );
      await t.pumpAndSettle();
      unawaited(
        t.state<NavigatorState>(find.byType(Navigator)).pushNamed('/produtos'),
      );
      await t.pumpAndSettle();
      expect(find.text('Entrar no painel'), findsOneWidget);
      await t.enterText(find.byType(TextFormField).first, 'qa@example.invalid');
      await t.enterText(find.byType(TextFormField).last, 'fixture-password');
      await t.ensureVisible(find.text('Entrar na organização'));
      await t.tap(find.text('Entrar na organização'));
      await t.pumpAndSettle();
      expect(auth.loginCalls, 1);
      expect(find.byType(CatalogPage), findsOneWidget);
      expect(find.text('Kit QA'), findsOneWidget);
    },
  );

  test('integer cent parsing rejects ambiguous and invalid prices', () {
    expect(cents('123,45'), 12345);
    expect(cents('0'), 0);
    expect(cents('1,2'), 120);
    expect(cents('1.234,56'), isNull);
    expect(cents('-1'), isNull);
    expect(cents('1,234'), isNull);
  });
  test('HTTP enforces brand on read and write', () async {
    final api = HttpCatalogBackend(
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
    await expectLater(api.get(s, 'brand-a', ''), throwsA(isA<ApiFailure>()));
    await expectLater(
      api.post(s, 'brand-a', '/drafts', {}),
      throwsA(isA<ApiFailure>()),
    );
  });
  test(
    'lost acknowledgement recovers same receipt without duplicate save',
    () async {
      final a = Api()..lost = true,
          m = Marker(),
          c = CatalogController(s, Ws(), a, m);
      await c.initialize();
      await c.save({'name': 'QA'});
      expect(c.pending, isNotNull);
      expect(a.posts, 1);
      await c.save({'name': 'Second'});
      expect(a.posts, 1);
      await c.recover();
      expect(c.pending, isNull);
      expect(c.detail?['product']['id'], 'draft-1');
      expect(a.posts, 1);
      c.dispose();
    },
  );
  test('storage error and disabled pilot prevent writes', () async {
    final a = Api(),
        m = Marker()..fail = true,
        c = CatalogController(s, Ws(), a, m);
    await c.initialize();
    await c.save({'name': 'QA'});
    expect(a.posts, 0);
    a.enabled = false;
    await c.load();
    expect(c.canWrite, false);
    await c.save({'name': 'QA'});
    expect(a.posts, 0);
    c.dispose();
  });
  test('brand changes discard stale details', () async {
    final a = Api(), c = CatalogController(s, Ws(), a, Marker());
    await c.initialize();
    a.delayed = Completer<JsonMap>();
    final old = c.select('draft-1');
    await c.initialize(const BrandChoice('brand-b', 'B'));
    a.delayed!.complete(detail('brand-a', 'draft-1'));
    await old;
    expect(c.brand!.id, 'brand-b');
    expect(c.detail, isNull);
    c.dispose();
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('catalog list and detail ${size.width}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = Api();
      await t.pumpWidget(
        DesktopMenuHost(
          store: MemoryDesktopMenuStore(),
          child: MaterialApp(
            theme: leadTheme(),
            home: CatalogPage(
              session: s,
              workspace: Ws(),
              backend: api,
              marker: Marker(),
              onLogout: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Kit QA'), findsOneWidget);
      await t.tap(find.text('Kit QA'));
      await t.pumpAndSettle();
      expect(find.text('Ficha da oferta'), findsOneWidget);
      expect(find.text('Preço e disponibilidade'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'draft editor validates promo and returns exact cents without publish',
    (t) async {
      JsonMap? result;
      await t.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showDialog<JsonMap>(
                    context: c,
                    builder: (_) => const DraftEditor(
                      categories: [
                        {'id': 'cat', 'name': 'Cuidados'},
                      ],
                    ),
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Abrir'));
      await t.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await t.enterText(fields.at(0), 'Novo QA');
      await t.enterText(fields.at(1), '123,45');
      await t.enterText(fields.at(2), '150');
      await t.ensureVisible(find.text('Salvar sem publicar'));
      await t.tap(find.text('Salvar sem publicar'));
      await t.pumpAndSettle();
      expect(result, isNull);
      expect(
        find.text('Confira nome, preço e promoção inferior ao preço base.'),
        findsOneWidget,
      );
      await t.enterText(fields.at(2), '120,00');
      await t.ensureVisible(find.text('Salvar sem publicar'));
      await t.tap(find.text('Salvar sem publicar'));
      await t.pumpAndSettle();
      expect(result?['name'], 'Novo QA');
      expect(result?['price_cents'], 12345);
      expect(result?['promo_cents'], 12000);
      expect(result?.containsKey('active'), false);
    },
  );
}
