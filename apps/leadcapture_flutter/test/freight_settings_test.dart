import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/store_settings/freight.dart';

const session = Session('fixture-token', {'id': 'qa'});
JsonMap logistics() => {
  'shipping_mode': 'both',
  'delivery_fee': 20,
  'delivery_radius_km': 40,
  'free_shipping_above': 160,
  'free_shipping_min_weight_kg': 5,
  'free_shipping_max_distance_km': 15,
  'default_eta_minutes': 60,
  'delivery_time_text': 'Hoje',
  'frete_texto': 'Entrega conforme CEP',
  'expedition_phone': '85900000000',
  'cep_provider': 'auto',
  'origin': {
    'cep': '60123456',
    'address': 'Rua QA, 10',
    'city': 'Fortaleza',
    'state': 'CE',
  },
  'tiers': [
    {
      'id': 'short',
      'label': 'Curta distância',
      'mode': 'fixed',
      'from_km': 0,
      'to_km': 5,
      'fixed_fee': 12,
      'base_fee': null,
      'price_per_km': null,
      'eta_minutes': 60,
    },
    {
      'id': 'long',
      'label': 'Longa distância',
      'mode': 'per_km',
      'from_km': 5,
      'to_km': 40,
      'fixed_fee': null,
      'base_fee': 10,
      'price_per_km': 2.5,
      'eta_minutes': 120,
    },
  ],
};

class Fake implements FreightSettingsBackend {
  bool enabled = true, conflict = false;
  int saves = 0, previews = 0;
  JsonMap? sent;
  Completer<JsonMap>? delayed;
  JsonMap lg = logistics();
  JsonMap p = {
    'enabled': false,
    'pickup_address': 'Retirada QA',
    'delivery_prefixes': ['60123'],
    'delivery_cents': 1200,
  };
  JsonMap detail(String b) => {
    'success': true,
    'brand_id': b,
    'store': {
      'id': 'sa',
      'name': 'Aurora QA',
      'slug': 'aurora',
      'status': 'active',
    },
    'revision': 'x' * 64,
    'logistics': lg,
    'pilot': p,
    'mutation_enabled': enabled,
  };
  @override
  Future<JsonMap> get(Session s, String b, String path) async => path == ''
      ? {
          'success': true,
          'brand_id': b,
          'stores': [
            {
              'id': 'sa',
              'name': 'Aurora QA',
              'slug': 'aurora',
              'status': 'active',
            },
          ],
          'mutation_enabled': enabled,
        }
      : detail(b);
  @override
  Future<JsonMap> patch(Session s, String b, String path, JsonMap body) async {
    saves++;
    sent = body;
    if (conflict) {
      throw const ApiFailure(
        'Outra edição foi salva. Atualize e confira antes de tentar novamente.',
        status: 409,
      );
    }
    lg = object(body['logistics']);
    if (body['pilot'] != null) {
      p = {...p, ...object(body['pilot'])};
    }
    return detail(b);
  }

  @override
  Future<JsonMap> preview(
    Session s,
    String b,
    String path,
    JsonMap body,
  ) async {
    previews++;
    return delayed?.future ??
        Future.value({
          'success': true,
          'brand_id': b,
          'preview': {
            'ok': true,
            'fee': 12,
            'eta_minutes': 60,
            'tier': 'Curta distância',
            'kind': 'simulation',
          },
        });
  }
}

Widget screen(Fake f) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: NativeFreightPanel(
          session: session,
          brandId: 'a',
          storeId: 'sa',
          backend: f,
        ),
      ),
    ),
  ),
);
void size(WidgetTester tester, double w, double h) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(w, h);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Finder field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);
Future<void> reveal(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
}

void main() {
  for (final w in [390.0, 820.0, 1440.0]) {
    testWidgets('frete adapta campos à largura ${w.toInt()}, sem overflow', (
      t,
    ) async {
      size(t, w, 900);
      await t.pumpWidget(screen(Fake()));
      await t.pumpAndSettle();
      expect(find.text('Frete & entrega'), findsOneWidget);
      expect(find.text('Modalidades'), findsOneWidget);
      expect(find.text('Faixas por distância'), findsOneWidget);
      expect(find.text('Checkout nativo'), findsOneWidget);
      expect(t.takeException(), null);
    });
  }
  testWidgets('salva alteração e preserva o piloto quando não solicitado', (
    t,
  ) async {
    size(t, 1440, 900);
    final f = Fake();
    await t.pumpWidget(screen(f));
    await t.pumpAndSettle();
    final fee = field('Taxa de contingência');
    await reveal(t, fee);
    await t.enterText(fee, '25,50');
    final save = find.text('Salvar frete');
    await reveal(t, save);
    await t.tap(save);
    await t.pumpAndSettle();
    expect(f.saves, 1);
    expect(f.sent!['logistics']['delivery_fee'], 25.5);
    expect(f.sent!.containsKey('pilot'), false);
    expect(find.text('Configurações de frete salvas.'), findsOneWidget);
    expect(t.takeException(), null);
  });
  testWidgets('simula sem salvar e distingue estimativa de cotação real', (
    t,
  ) async {
    size(t, 1440, 900);
    final f = Fake();
    await t.pumpWidget(screen(f));
    await t.pumpAndSettle();
    final sim = find.text('Simular frete');
    await reveal(t, sim);
    await t.tap(sim);
    await t.pumpAndSettle();
    expect(f.previews, 1);
    expect(f.saves, 0);
    expect(find.text('FRETE ESTIMADO'), findsOneWidget);
    expect(find.text('R\$ 12,00'), findsOneWidget);
  });
  testWidgets('piloto de configuração desabilitado mantém modo consulta', (
    t,
  ) async {
    size(t, 390, 844);
    final f = Fake()..enabled = false;
    await t.pumpWidget(screen(f));
    await t.pumpAndSettle();
    final save = t.widget<FilledButton>(
      find
          .ancestor(
            of: find.text('Salvar frete'),
            matching: find.byWidgetPredicate((w) => w is FilledButton),
          )
          .first,
    );
    expect(save.onPressed, null);
    expect(t.widget<TextField>(field('Taxa de contingência')).enabled, false);
    expect(f.saves, 0);
  });
  testWidgets('conflito de revisão não finge salvo', (t) async {
    size(t, 1440, 900);
    final f = Fake()..conflict = true;
    await t.pumpWidget(screen(f));
    await t.pumpAndSettle();
    await t.tap(find.text('Salvar frete'));
    await t.pumpAndSettle();
    expect(find.textContaining('Outra edição foi salva.'), findsOneWidget);
    expect(find.text('Configurações de frete salvas.'), findsNothing);
  });
  test(
    'HTTP envia marca e bearer; rejeita resposta de outra organização',
    () async {
      final api = HttpFreightSettingsBackend(
        client: MockClient((req) async {
          expect(req.url.path, '/api/freight-settings-native/sa');
          expect(req.headers['authorization'], 'Bearer fixture-token');
          expect(req.headers['x-brand-id'], 'a');
          return http.Response(
            jsonEncode({'success': true, 'brand_id': 'b'}),
            200,
          );
        }),
      );
      await expectLater(
        api.get(session, 'a', '/sa'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
}
