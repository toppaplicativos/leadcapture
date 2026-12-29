import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/store_settings/api.dart';
import 'package:leadcapture_flutter/src/store_settings/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/main.dart';
import 'dashboard_test.dart' show Ws;
import 'entry_test.dart' show FakeBackend, MemoryStore;

const session = Session('fixture-token', {'id': 'qa'});

class SettingsFake implements StoreSettingsBackend {
  final calls = <String>[];
  JsonMap identity = {
    'brand_name': 'Aurora QA',
    'store_name': 'Aurora Studio',
    'slogan': 'Sua rotina, seu cuidado',
    'description': 'Seleção QA',
    'logo_url': '',
    'cover_image': '',
    'primary_color': '#315443',
    'secondary_color': '#BDE3CF',
    'whatsapp_phone': '85900000000',
  };
  JsonMap prefs = {
    'open': true,
    'collect_email': true,
    'collect_address': true,
    'announcement_enabled': true,
    'announcement_text': 'Semana Aurora',
    'pwa_enabled': true,
    'pwa_title': 'Aurora App',
    'pwa_subtitle': 'Seu catálogo',
    'category_carousel': true,
    'category_shape': 'rounded',
  };
  JsonMap methods = {
    'allow_pix': true,
    'allow_card': true,
    'allow_boleto': false,
    'allow_wallet': false,
  };
  bool enabled = true, lost = false;
  JsonMap? last;
  String? lastPath;
  JsonMap detail(String b) => {
    'success': true,
    'brand_id': b,
    'store_id': 'sa',
    'slug': 'aurora',
    'status': 'active',
    'identity': Map.of(identity),
    'preferences': Map.of(prefs),
    'identity_revision': 'a' * 64,
    'preferences_revision': 'b' * 64,
    'mutation_enabled': enabled,
  };
  JsonMap payments(String b) => {
    'success': true,
    'brand_id': b,
    'currency': 'BRL',
    'configured': true,
    'mutation_enabled': enabled,
    'auto_approve_orders': false,
    'revision': 'c' * 64,
    'methods': [
      for (final t in ['pix', 'card', 'boleto', 'wallet'])
        {
          'type': t,
          'allowed': methods['allow_$t'],
          'configured': true,
          'max_installments': 1,
          'fee_cents': 0,
          'fee_percentage': 0,
          'interest_percentage': 0,
        },
    ],
    'gateways': [],
    'pix': null,
  };
  @override
  Future<JsonMap> get(Session s, String b, String path) async {
    calls.add('$b:$path');
    if (path == '/stores') {
      return {
        'success': true,
        'brand_id': b,
        'stores': [
          {
            'id': 'sa',
            'name': 'Aurora Studio',
            'slug': 'aurora',
            'status': 'active',
          },
        ],
        'mutation_enabled': enabled,
      };
    }
    if (path == '/payments') return payments(b);
    return detail(b);
  }

  @override
  Future<JsonMap> save(Session s, String b, String path, JsonMap body) async {
    last = body;
    lastPath = path;
    calls.add('save:$b:$path');
    if (lost) {
      lost = false;
      throw const ApiFailure('Conexão perdida.');
    }
    if (path.endsWith('/identity')) {
      identity.addAll(object(body['patch']));
    } else if (path.endsWith('/preferences')) {
      prefs.addAll(object(body['patch']));
    } else if (path == '/payments') {
      methods.addAll(object(body['patch']));
    }
    return path == '/payments' ? payments(b) : detail(b);
  }
}

Future<void> mount(
  WidgetTester t,
  SettingsFake api,
  Size size, {
  int tab = 0,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      home: StoreSettingsPage(
        session: session,
        workspace: Ws(),
        backend: api,
        onLogout: () async {},
        initialTab: tab,
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
}

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'identity actual changes, confirmation and reload ${size.width}',
      (t) async {
        final api = SettingsFake();
        await mount(t, api, size);
        expect(find.text('Central da loja'), findsOneWidget);
        expect(find.text('Identidade da marca'), findsOneWidget);
        final f = find.widgetWithText(TextFormField, 'Slogan');
        await t.ensureVisible(f);
        await t.enterText(f, 'Nova frase QA');
        await t.pumpAndSettle();
        await tapVisible(t, find.text('Salvar alterações'));
        expect(find.text('Salvar identidade?'), findsOneWidget);
        await t.tap(find.text('Confirmar alterações'));
        await t.pumpAndSettle();
        expect(api.lastPath, '/stores/sa/identity');
        expect(api.last!['patch'], {'slogan': 'Nova frase QA'});
        expect(api.last!['confirm'], true);
        expect(api.identity['slogan'], 'Nova frase QA');
        expect(
          find.text('Configurações salvas e confirmadas.'),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'payment preference isolated route, lost response retries same operation',
    (t) async {
      final api = SettingsFake()..lost = true;
      await mount(t, api, const Size(820, 1180), tab: 2);
      expect(api.calls, ['brand-a:/payments']);
      await tapVisible(t, find.text('Pix'));
      await tapVisible(t, find.text('Salvar alterações'));
      await t.tap(find.text('Confirmar alterações'));
      await t.pumpAndSettle();
      final old = api.last!['operation_id'];
      await tapVisible(t, find.text('Repetir consulta / salvar'));
      expect(api.last!['operation_id'], old);
      expect(api.methods['allow_pix'], false);
      expect(api.lastPath, '/payments');
    },
  );
  testWidgets('vitrine controls persist, gate read-only', (t) async {
    final api = SettingsFake();
    await mount(t, api, const Size(390, 844));
    await tapVisible(t, find.text('Vitrine'));
    await tapVisible(t, find.text('Loja aberta para pedidos'));
    await tapVisible(t, find.text('Salvar alterações'));
    await t.tap(find.text('Confirmar alterações'));
    await t.pumpAndSettle();
    expect(api.lastPath, '/stores/sa/preferences');
    expect(api.prefs['open'], false);
    await t.pumpWidget(const SizedBox());
    final disabled = SettingsFake()..enabled = false;
    await mount(t, disabled, const Size(390, 844));
    expect(find.textContaining('Modo de consulta'), findsOneWidget);
    expect(
      t
          .widget<TextFormField>(find.widgetWithText(TextFormField, 'Slogan'))
          .enabled,
      false,
    );
  });
  test(
    'HTTP explicitly scopes token and brand, rejects mismatched returned brand',
    () async {
      final api = HttpStoreSettingsBackend(
        client: MockClient((r) async {
          expect(r.headers['x-brand-id'], 'brand-a');
          expect(r.headers['Authorization'], 'Bearer fixture-token');
          expect(r.followRedirects, false);
          expect(r.url.path, '/api/store-settings-native/payments');
          return http.Response(
            jsonEncode({'success': true, 'brand_id': 'brand-b'}),
            200,
          );
        }),
      );
      await expectLater(
        api.get(session, 'brand-a', '/payments'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  testWidgets('protected /pagamentos direct route uses native settings', (
    t,
  ) async {
    final api = SettingsFake(), store = MemoryStore()..value = 'fixture-token';
    await t.pumpWidget(
      LeadCaptureApp(
        backend: FakeBackend(),
        workspace: Ws(),
        store: store,
        storeSettings: api,
      ),
    );
    await t.pumpAndSettle();
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    nav.pushNamed('/pagamentos');
    await t.pumpAndSettle();
    expect(find.text('Central da loja'), findsOneWidget);
    expect(find.text('Métodos aceitos'), findsOneWidget);
  });
}
