import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/flows/api.dart';
import 'package:leadcapture_flutter/src/flows/controller.dart';
import 'package:leadcapture_flutter/src/flows/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});
JsonMap historic() => {
  'id': 'legacy1',
  'title': 'Jornada de atendimento',
  'description': 'Estrutura QA',
  'status': 'active',
  'published_version': 3,
  'node_count': 2,
  'updated_at': '2026-12-28T12:00Z',
};

class FlowApi implements FlowBackend {
  final plans = <String, JsonMap>{}, receipts = <String, FlowReceipt>{};
  int writes = 0, simulations = 0, checks = 0;
  bool lost = false;
  JsonMap? last;
  @override
  Future<FlowSnapshot> list(
    Session s,
    String b, {
    int historyOffset = 0,
    int planOffset = 0,
  }) async => FlowSnapshot({
    'history_available': true,
    'plans_available': true,
    'mutation_enabled': true,
    'execution_enabled': false,
    'history_more': false,
    'plans_more': false,
    'history': b == 'brand-a' ? [historic()] : [],
    'plans': b == 'brand-a'
        ? [
            for (final p in plans.values)
              {
                'id': p['id'],
                'title': p['title'],
                'version': p['version'],
                'archived': p['archived'],
                'node_count': objects(object(p['graph'])['nodes']).length,
              },
          ]
        : [],
  });
  @override
  Future<HistoricFlow> detail(Session s, String b, String id) async =>
      HistoricFlow({
        'flow': {
          ...historic(),
          'nodes': [
            {
              'id': 'start',
              'type': 'trigger',
              'subtype': 'message_received',
              'label': 'Entrada',
              'configuration_hidden': true,
            },
            {
              'id': 'end',
              'type': 'end',
              'subtype': 'completed',
              'label': 'Fim',
              'configuration_hidden': true,
            },
          ],
          'connections': [
            {'id': 'edge', 'from': 'start', 'fromHandle': 'main', 'to': 'end'},
          ],
          'omitted_nodes': 0,
          'omitted_connections': 0,
        },
        'runs_available': true,
        'runs_more': false,
        'runs': [
          {
            'id': 'r1',
            'status': 'completed',
            'trigger_subtype': 'message_received',
            'published_version': 3,
            'started_at': '2026-12-28T12:00Z',
          },
        ],
      });
  @override
  Future<FlowPlan> plan(Session s, String b, String id) async =>
      FlowPlan.from(plans[id]!);
  @override
  Future<List<String>> validate(Session s, String b, FlowGraph g) async {
    checks++;
    return g.problems;
  }

  @override
  Future<FlowSimulation> simulate(
    Session s,
    String b,
    FlowGraph graph,
    JsonMap scenario,
  ) async {
    simulations++;
    expect(b, 'brand-a');
    final problems = graph.problems, trace = <JsonMap>[];
    if (problems.isEmpty) {
      var n = graph.nodes.firstWhere((x) => x.type == 'trigger');
      for (int i = 0; i < graph.nodes.length; i++) {
        final h = n.type == 'end'
            ? null
            : n.type == 'condition'
            ? ((scenario['score'] as int) >= (n.data['threshold'] as int)
                  ? 'yes'
                  : 'no')
            : 'main';
        trace.add({
          'node_id': n.id,
          'label': n.label,
          'type': n.type,
          'subtype': n.subtype,
          'handle': h,
          'effect': n.type == 'end'
              ? 'end'
              : n.type == 'condition'
              ? 'static_condition'
              : 'route',
        });
        if (h == null) break;
        n = graph.node(
          graph.edges.firstWhere((e) => e.from == n.id && e.handle == h).to,
        )!;
      }
    }
    return FlowSimulation({
      'valid': problems.isEmpty,
      'errors': problems,
      'trace': trace,
      'outcome': problems.isEmpty ? 'ended' : 'invalid_graph',
      'execution_enabled': false,
      'actions_executed': 0,
    });
  }

  @override
  Future<FlowReceipt> save(Session s, String b, JsonMap body) async {
    writes++;
    last = body;
    expect(b, 'brand-a');
    expect(body['confirm'], true);
    final op = body['operation_id'] as String;
    if (receipts[op] != null) return receipts[op]!;
    final version = (body['version'] as int) + 1;
    plans[body['id']] = {
      ...body,
      'version': version,
      'execution_enabled': false,
    };
    final receipt = FlowReceipt({
      'id': body['id'],
      'operation_id': op,
      'version': version,
    });
    receipts[op] = receipt;
    if (lost) {
      lost = false;
      throw const ApiFailure('Resposta perdida');
    }
    return receipt;
  }

  @override
  Future<FlowReceipt?> receipt(Session s, String b, String op) async =>
      receipts[op];
}

Future<void> tap(WidgetTester t, String text, {Finder? scrollable}) async {
  final base = find.text(text);
  if (base.evaluate().isEmpty && scrollable != null) {
    await t.scrollUntilVisible(base, 240, scrollable: scrollable);
  }
  final f = base.first;
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  test(
    'graph insertion and alternate branch are real; cycle detection, validation and receipt recovery',
    () async {
      final api = FlowApi()..lost = true,
          c = FlowController(session, FakeWorkspace(), api);
      await c.initialize();
      c.create();
      c.edit(c.draft!.copy(title: 'Jornada QA'));
      final first = c.draft!.graph.nodes.first,
          condition = LabNode.create('condition', 'score_check');
      c.select(first.id);
      c.add(condition);
      expect(c.draft!.graph.problems, isNotEmpty);
      final alt = LabNode.create('end', 'cancelled');
      c.add(alt);
      expect(c.connect(condition.id, 'no', alt.id), true);
      expect(c.draft!.graph.problems, isEmpty);
      expect(c.connect(condition.id, 'no', condition.id), false);
      await c.validate();
      expect(c.serverProblems, isEmpty);
      await c.simulate({'score': 20});
      expect(c.simulation!.trace.last['node_id'], alt.id);
      await c.save();
      expect(c.pending, isNotNull);
      expect(api.writes, 1);
      await c.reconcile();
      expect(api.writes, 1);
      expect(c.pending, isNull);
      expect(c.draft!.version, 1);
      expect(c.dirty, false);
      c.close();
      await c.initialize(const BrandChoice('brand-b', 'Outra'));
      expect(c.draft, isNull);
      expect(c.history, isEmpty);
      expect(c.plans, isEmpty);
      c.dispose();
    },
  );
  test('API refuses non-synthetic execution and graph shape invalid', () async {
    final g = FlowGraph.empty(),
        api = HttpFlowBackend(
          origin: 'https://example.invalid',
          client: MockClient((r) async {
            final j = jsonDecode(r.body) as Map;
            expect(r.url.path, '/api/flows-native/simulate');
            expect(j['synthetic'], true);
            expect(j['graph']['nodes'], hasLength(2));
            return http.Response(
              jsonEncode({
                'success': true,
                'brand_id': 'brand-a',
                'valid': true,
                'errors': [],
                'trace': [],
                'outcome': 'ended',
                'execution_enabled': true,
                'actions_executed': 1,
              }),
              200,
            );
          }),
        );
    await expectLater(
      api.simulate(session, 'brand-a', g, {}),
      throwsA(isA<ApiFailure>()),
    );
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('visual editor and actual safe scenario at ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FlowApi();
      await t.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: FlowsPage(
            session: session,
            workspace: FakeWorkspace(),
            api: api,
            onLogout: () async {},
          ),
        ),
      );
      await t.pumpAndSettle();
      await tap(t, 'Jornada de atendimento');
      expect(
        find.text(
          'Grafo registrado no motor de origem. Configurações, dados de sessão e ações reais não são carregados; consulte apenas a estrutura.',
        ),
        findsOneWidget,
      );
      if (size.width < 1000) await tap(t, 'Voltar aos fluxos');
      await tap(t, 'Laboratório');
      await tap(t, 'Novo desenho');
      final name = find.widgetWithText(TextFormField, 'Nome do desenho');
      await t.ensureVisible(name);
      await t.enterText(name, 'Jornada QA');
      await t.pumpAndSettle();
      await tap(t, 'Bloco');
      await tap(t, 'Score mínimo', scrollable: find.byType(Scrollable).last);
      if (size.width < 650) {
        await tap(t, 'Score mínimo');
      }
      // Complete the missing no branch by selecting the existing end.
      final no = find.text('Sem conexão');
      if (no.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          no,
          240,
          scrollable: find.byType(Scrollable).last,
        );
      }
      await t.ensureVisible(no);
      await t.tap(no);
      await t.pumpAndSettle();
      final end = find.text('Encerrado').last;
      await t.tap(end);
      await t.pumpAndSettle();
      if (size.width < 650) await tap(t, 'Concluir configuração');
      final sim = find.text('Simular percurso');
      if (sim.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          sim,
          240,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('flow-composer-scroll')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
      }
      await tap(t, 'Simular percurso');
      await tap(t, 'Executar apenas simulação');
      expect(api.simulations, 1);
      expect(find.text('Caminho concluído'), findsWidgets);
      Navigator.of(t.element(find.text('Resultado do percurso').last)).pop();
      await t.pumpAndSettle();
      await tap(t, 'Salvar desenho');
      await tap(t, 'Confirmar registro');
      expect(api.writes, 1);
      expect(api.plans.length, 1);
      expect(t.takeException(), isNull);
    });
  }
}
