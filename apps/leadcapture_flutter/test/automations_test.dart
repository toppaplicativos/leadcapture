import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/automations/api.dart';
import 'package:leadcapture_flutter/src/automations/controller.dart';
import 'package:leadcapture_flutter/src/automations/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});
JsonMap row(String id, String title, {bool active = true}) => {
  'id': id,
  'title': title,
  'description': 'Regra de teste',
  'active': active,
  'status': active ? 'live' : 'pausado',
  'trigger': {
    'kind': 'event',
    'platform': 'instagram',
    'event': 'comentario',
    'keywords': ['promoção'],
  },
  'step_count': 1,
  'metrics': {'runs': 4, 'sucessos': 3, 'falhas': 1},
  'next_run_at': null,
  'last_run_at': '2026-12-28T12:00:00Z',
};
JsonMap model() => {
  'slug': 'weekly',
  'title': 'Relatório semanal',
  'description': 'Resumo semanal QA',
  'category': 'reports',
  'frequency': 'weekly',
  'cron': '0 8 * * 1',
  'state': null,
};

class AutoApi implements AutomationBackend {
  int simCalls = 0;
  JsonMap? lastStats;
  String? lastMessage;
  @override
  Future<AutomationSnapshot> list(Session s, String b, int offset) async =>
      AutomationSnapshot({
        'execution_enabled': false,
        'definitions_available': true,
        'catalog_available': true,
        'definitions_more': false,
        'definitions': b == 'brand-a'
            ? [row('d1', 'Oferta específica'), row('d2', 'Resposta geral')]
            : [],
        'catalog': [model()],
      });
  @override
  Future<AutomationDetail> detail(
    Session s,
    String b,
    String source,
    String id,
  ) async => AutomationDetail({
    'source': source,
    if (source == 'definition')
      'definition': {
        ...row(id, 'Oferta específica'),
        'steps': [
          {'order': 1, 'type': 'enviar_dm_ig', 'configuration_hidden': true},
        ],
        'limits': {
          'per_actor': 1,
          'cooldown_seconds': 3600,
          'per_hour': 3,
          'per_day': 8,
        },
        'omitted_steps': 0,
      }
    else
      'catalog': model(),
    'runs_available': source == 'definition',
    'runs_more': false,
    'runs': source == 'definition'
        ? [
            {
              'id': 'run1',
              'status': 'success',
              'triggered_by': 'event',
              'started_at': '2026-12-28T12:00:00Z',
              'duration_ms': 1200,
            },
          ]
        : [],
  });
  @override
  Future<AutomationSimulation> simulate(
    Session s,
    String b,
    String event,
    String message,
    JsonMap stats,
  ) async {
    simCalls++;
    lastStats = stats;
    lastMessage = message;
    expect(b, 'brand-a');
    return AutomationSimulation({
      'mode': 'synthetic_definition_gate',
      'platform': 'instagram',
      'event': event,
      'host_timezone': 'UTC',
      'scenario_at': '2026-12-29T12:00:00Z',
      'execution_enabled': false,
      'actual_dispatch_unverified': true,
      'results': [
        {
          'id': 'd1',
          'title': 'Oferta específica',
          'surface': 'dm',
          'keyword_match': true,
          'selected': true,
          'outcome': stats['seconds_since_success'] == null
              ? 'would_pass_definition_gate'
              : 'cooldown',
        },
        {
          'id': 'd2',
          'title': 'Resposta geral',
          'surface': 'dm',
          'keyword_match': true,
          'selected': false,
          'outcome': 'surface_conflict',
        },
      ],
    });
  }

  @override
  Future<AutomationMatrix> compare(
    Session s,
    String b,
    String event,
    String message,
    JsonMap stats,
  ) async {
    final custom = await simulate(s, b, event, message, stats);
    final clean = await simulate(s, b, event, message, {
      'seconds_since_success': null,
    });
    final repeat = await simulate(s, b, event, message, {
      'seconds_since_success': 60,
    });
    return AutomationMatrix({
      'mode': 'synthetic_definition_matrix',
      'platform': 'instagram',
      'event': event,
      'host_timezone': 'UTC',
      'scenario_at': '2026-12-29T12:00:00Z',
      'execution_enabled': false,
      'actual_dispatch_unverified': true,
      'scenarios': [
        {'key': 'custom', 'results': custom.results},
        {'key': 'first_contact', 'results': clean.results},
        {'key': 'repeat_recent', 'results': repeat.results},
        {'key': 'saturation', 'results': repeat.results},
      ],
    });
  }
}

Future<void> tap(WidgetTester t, String label) async {
  final f = find.text(label).first;
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  test(
    'synthetic only, brand switch clears prior simulation and no auto-run',
    () async {
      final api = AutoApi(),
          c = AutomationController(session, FakeWorkspace(), api);
      await c.initialize();
      expect(api.simCalls, 0);
      await c.simulate('comentario', 'promoção', {
        'count_window': 1,
        'count_hour': 1,
        'count_day': 1,
        'seconds_since_success': 60,
      });
      expect(c.simulation!.results.first['outcome'], 'cooldown');
      await c.initialize(const BrandChoice('brand-b', 'Outra'));
      expect(c.simulation, isNull);
      expect(c.definitions, isEmpty);
      expect(api.simCalls, 1);
      c.dispose();
    },
  );
  test(
    'HTTP simulation sends synthetic flag with no real account, refuses unconfirmed execution flag',
    () async {
      final api = HttpAutomationBackend(
        origin: 'https://example.invalid',
        client: MockClient((r) async {
          expect(r.url.path, '/api/automations-native/simulate');
          final body = jsonDecode(r.body) as Map;
          expect(body['synthetic'], true);
          expect(body.containsKey('actor_id'), false);
          expect(r.headers['x-brand-id'], 'brand-a');
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'brand-a',
              'mode': 'synthetic_definition_gate',
              'platform': 'instagram',
              'event': 'comentario',
              'host_timezone': 'UTC',
              'scenario_at': '2026-12-29T12:00:00Z',
              'execution_enabled': true,
              'actual_dispatch_unverified': true,
              'results': [],
            }),
            200,
          );
        }),
      );
      await expectLater(
        api.simulate(session, 'brand-a', 'comentario', 'promoção', {
          'count_window': 0,
          'count_hour': 0,
          'count_day': 0,
          'seconds_since_success': null,
        }),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  test('matrix compares outcomes and clears on context changes', () async {
    final c = AutomationController(session, FakeWorkspace(), AutoApi());
    await c.initialize();
    await c.simulate('comentario', 'promoção', {
      'seconds_since_success': null,
    }, comparison: true);
    expect(c.matrix!.passes('first_contact'), 1);
    expect(c.matrix!.passes('repeat_recent'), 0);
    expect(c.simulation, isNull);
    await c.initialize(const BrandChoice('brand-b', 'Outra'));
    expect(c.matrix, isNull);
    c.dispose();
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('automation history/catalog and scenario at ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = AutoApi();
      await t.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: AutomationsPage(
            session: session,
            workspace: FakeWorkspace(),
            api: api,
            onLogout: () async {},
          ),
        ),
      );
      await t.pumpAndSettle();
      await tap(t, 'Oferta específica');
      expect(find.text('Configuração registrada'), findsOneWidget);
      await tap(t, 'Catálogo');
      await tap(t, 'Relatório semanal');
      expect(find.text('Sem registro neste escopo'), findsWidgets);
      await tap(t, 'Simulador');
      expect(api.simCalls, 0);
      final msg = find.widgetWithText(TextField, 'Mensagem fictícia');
      await t.ensureVisible(msg);
      await t.enterText(msg, 'Quero a promoção!');
      await t.pumpAndSettle();
      final ago = find.widgetWithText(
        TextField,
        'Segundos desde último sucesso',
      );
      if (ago.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          ago,
          240,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await t.ensureVisible(ago);
      await t.enterText(ago, '60');
      await t.pumpAndSettle();
      final btn = find.text('Simular sem executar');
      if (btn.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          btn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await tap(t, 'Simular sem executar');
      if (size.width < 720) await tap(t, 'Ver resultado • 2 regras');
      expect(api.simCalls, 1);
      expect(api.lastStats!['seconds_since_success'], 60);
      expect(find.text('Intervalo mínimo não atingido'), findsOneWidget);
      if (size.width < 720) {
        Navigator.of(
          t.element(find.text('Intervalo mínimo não atingido')),
        ).pop();
        await t.pumpAndSettle();
      }
      final comparison = find.text('Comparar 4 cenários');
      if (comparison.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          comparison,
          200,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await tap(t, 'Comparar 4 cenários');
      if (size.width < 720) await tap(t, 'Ver comparação de cenários');
      expect(find.text('Comparação de cenários'), findsOneWidget);
      expect(find.textContaining('Primeiro contato'), findsWidgets);
      expect(find.textContaining('Repetição em 1 min'), findsWidgets);
      expect(t.takeException(), isNull);
    });
  }
}
