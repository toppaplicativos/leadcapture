import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/campaigns/api.dart';
import 'package:leadcapture_flutter/src/campaigns/controller.dart';
import 'package:leadcapture_flutter/src/campaigns/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'dart:convert';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});
JsonMap historyRow() => {
  'id': 'historic',
  'title': 'Natal de relacionamento',
  'status': 'completed',
  'uses_ai': false,
  'created_at': '2026-12-26T12:00:00Z',
  'scheduled_at': null,
  'counters': {
    for (final k in campaignCounters.keys) k: k == 'read_count' ? null : 12,
  },
};

class CampaignApi implements CampaignBackend {
  final records = <String, JsonMap>{};
  final receipts = <String, CampaignReceipt>{};
  int writes = 0;
  bool lose = false;
  bool enabled = true;
  JsonMap? last;
  @override
  Future<CampaignSnapshot> list(
    Session s,
    String brand, {
    int historyOffset = 0,
    int planOffset = 0,
  }) async => CampaignSnapshot({
    'history_available': true,
    'plans_available': true,
    'mutation_enabled': enabled,
    'dispatch_enabled': false,
    'history_more': false,
    'plans_more': false,
    'history': brand == 'brand-a' ? [historyRow()] : [],
    'plans': brand == 'brand-a'
        ? [
            for (final p in records.values)
              {
                'id': p['id'],
                'title': p['title'],
                'version': p['version'],
                'archived': p['archived'],
                'updated_at': '2026-12-29T12:00Z',
                'block_count': (p['blocks'] as List).length,
              },
          ]
        : [],
  });
  @override
  Future<CampaignDetail> detail(Session s, String brand, String id) async =>
      CampaignDetail({
        ...historyRow(),
        'blocks': [
          {
            'channel': 'whatsapp',
            'actionType': 'text',
            'content': 'Olá, {{nome}}',
            'uses_ai': false,
            'configuration_available': false,
          },
        ],
        'omitted': 0,
        'message_template': 'Mensagem QA',
      });
  @override
  Future<CampaignPlan> plan(Session s, String brand, String id) async =>
      CampaignPlan.from(records[id]!);
  @override
  Future<CampaignReceipt> save(Session s, String brand, JsonMap body) async {
    expect(brand, 'brand-a');
    expect(body['confirm'], true);
    writes++;
    last = body;
    final op = body['operation_id'] as String;
    if (receipts[op] != null) return receipts[op]!;
    final version = (body['version'] as int) + 1;
    records[body['id']] = {
      ...body,
      'version': version,
      'dispatch_enabled': false,
      'blocks': [
        for (final b in body['blocks'] as List)
          {...object(b), 'useAi': false, 'aiInstruction': ''},
      ],
    };
    final receipt = CampaignReceipt({
      'id': body['id'],
      'version': version,
      'operation_id': op,
    });
    receipts[op] = receipt;
    if (lose) {
      lose = false;
      throw const ApiFailure('Perda de resposta');
    }
    return receipt;
  }

  @override
  Future<CampaignReceipt?> receipt(
    Session s,
    String brand,
    String operation,
  ) async => receipts[operation];
  int reviews = 0;
  @override
  Future<AudienceOptions> audienceOptions(
    Session s,
    String brand,
    CampaignPlan p,
  ) async => AudienceOptions({
    'id': p.id,
    'version': p.version,
    'dispatch_enabled': false,
    'state': 'ready',
    'channels': [
      for (final ch in p.blocks.map((b) => b.channel).toSet())
        {'channel': ch, 'available': ch == 'whatsapp'},
    ],
    'instances': [
      {
        'id': 'fixture-wa',
        'name': 'Conta QA',
        'available': true,
        'status': 'connected',
      },
      {
        'id': 'offline',
        'name': 'Outra conta',
        'available': false,
        'status': 'disconnected',
      },
    ],
  }, p);
  @override
  Future<AudiencePreview> audiencePreview(
    Session s,
    String brand,
    CampaignPlan p,
    String instance,
  ) async {
    expect(brand, 'brand-a');
    expect(instance, 'fixture-wa');
    reviews++;
    return AudiencePreview(
      {
        'id': p.id,
        'version': p.version,
        'channel': 'whatsapp',
        'instance_id': instance,
        'segment': p.strategy!.segment,
        'dispatch_enabled': false,
        'checked_at': '2026-12-29T14:00:00Z',
        'counts': {
          'records': 12,
          'invalid_phone': 1,
          'duplicates': 1,
          'unique_phones': 10,
          'eligible': 4,
          'opted_out': 2,
          'blocked': 1,
          'revoked': 1,
          'self': 0,
          'no_proof': 2,
        },
        'planned': 4,
        'above_cap': 0,
        'minimum_days': 1,
        'daily_cap': p.strategy!.dailyCap,
        'audience_cap': p.strategy!.audienceCap,
      },
      p,
      instance,
    );
  }

  JsonMap? sandbox;
  int sandboxCommands = 0;
  bool loseSandbox = false;
  SandboxRun _sandbox(CampaignPlan p) => SandboxRun({
    'synthetic': true,
    'dispatch_enabled': false,
    'run': jsonDecode(jsonEncode(sandbox)),
  }, p.id);
  @override
  Future<SandboxListing> sandboxList(
    Session s,
    String brand,
    CampaignPlan p,
  ) async => SandboxListing({
    'synthetic': true,
    'dispatch_enabled': false,
    'available': true,
    'enabled': true,
    'runs': sandbox == null
        ? []
        : [
            for (final r in [sandbox!])
              {
                for (final k in [
                  'id',
                  'plan_id',
                  'plan_version',
                  'state',
                  'revision',
                  'title',
                ])
                  k: r[k],
              },
          ],
  }, p);
  @override
  Future<SandboxRun> sandboxDetail(
    Session s,
    String brand,
    CampaignPlan p,
    String id,
  ) async => _sandbox(p);
  @override
  Future<SandboxRun> sandboxCreate(
    Session s,
    String brand,
    CampaignPlan p,
  ) async {
    sandbox ??= {
      'id': 'f' * 32,
      'plan_id': p.id,
      'plan_version': p.version,
      'title': p.title,
      'account': 'sandbox-whatsapp',
      'actor_count': 2,
      'block_count': 1,
      'omitted_count': 0,
      'state': 'paused',
      'revision': 1,
      'source_current': true,
      'mutation_enabled': true,
      'actors': [
        for (int a = 1; a <= 2; a++) {'actor': a, 'consent': true},
      ],
      'tasks': [
        for (int a = 1; a <= 2; a++)
          {
            'seq': a,
            'actor': a,
            'block_order': 1,
            'block_type': 'text',
            'state': 'queued',
            'attempts': 0,
          },
      ],
      'events': <JsonMap>[],
    };
    return _sandbox(p);
  }

  @override
  Future<SandboxRun> sandboxCommand(
    Session s,
    String brand,
    CampaignPlan p,
    JsonMap command,
  ) async {
    final row = sandbox!;
    expect(brand, 'brand-a');
    expect(command['run_id'], row['id']);
    expect(command['revision'], row['revision']);
    sandboxCommands++;
    final tasks = (row['tasks'] as List).cast<JsonMap>(),
        events = (row['events'] as List).cast<JsonMap>();
    final action = command['action'];
    switch (action) {
      case 'start':
        row['state'] = 'running';
        break;
      case 'pause':
        row['state'] = 'paused';
        break;
      case 'process':
        final t = tasks.firstWhere((t) => t['state'] == 'queued');
        t['attempts'] = (t['attempts'] as int) + 1;
        t['state'] = command['scenario'] == 'lost_ack'
            ? 'uncertain'
            : 'confirmed';
        events.add({
          'seq': t['seq'],
          'attempt': t['attempts'],
          'outcome': 'accepted',
          'fake_receipt': 'fake-${'a' * 20}',
        });
        break;
      case 'reconcile':
        tasks.firstWhere((t) => t['state'] == 'uncertain')['state'] =
            'confirmed';
        break;
      case 'withdraw':
        (row['actors'] as List).cast<JsonMap>().firstWhere(
          (a) => a['actor'] == command['actor'],
        )['consent'] = false;
        for (final t in tasks.where(
          (t) => t['actor'] == command['actor'] && t['state'] == 'queued',
        )) {
          t['state'] = 'blocked';
        }
        break;
      case 'stop':
        row['state'] = 'stopped';
        for (final t in tasks.where((t) => t['state'] == 'queued')) {
          t['state'] = 'cancelled';
        }
        break;
      default:
        throw StateError('Unexpected fixture action');
    }
    if (row['state'] != 'stopped' &&
        tasks.every(
          (t) => ['confirmed', 'blocked', 'cancelled'].contains(t['state']),
        )) {
      row['state'] = 'completed';
    }
    row['revision'] = (row['revision'] as int) + 1;
    if (loseSandbox) {
      loseSandbox = false;
      throw const ApiFailure('Resposta perdida.');
    }
    return _sandbox(p);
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
    'lost confirmation is reconciled without second mutation; no draft crosses brand switch',
    () async {
      final api = CampaignApi()..lose = true,
          c = CampaignController(session, FakeWorkspace(), api);
      await c.initialize();
      c.create();
      final d = c.draft!;
      c.edit(
        d.copy(
          title: 'Coleção QA',
          goal: 'Apresentar novidades',
          blocks: [d.blocks.first.copy(content: 'Olá {{nome}}')],
        ),
      );
      await c.save();
      expect(c.pending, isNotNull);
      expect(api.writes, 1);
      await c.initialize(const BrandChoice('brand-b', 'Outra'));
      expect(c.brand!.id, 'brand-a');
      await c.reconcile();
      expect(c.pending, isNull);
      expect(c.draft!.version, 1);
      expect(api.writes, 1);
      expect(c.dirty, false);
      c.close();
      await c.initialize(const BrandChoice('brand-b', 'Outra'));
      expect(c.history, isEmpty);
      expect(c.plans, isEmpty);
      expect(c.draft, isNull);
      c.dispose();
    },
  );
  test(
    'block types and preview are local, invalid options do not become valid; mismatched response rejected',
    () async {
      final b = CampaignBlock(
        id: 'a' * 32,
        channel: 'whatsapp',
        type: 'poll',
        content: 'Olá {{nome}}',
      );
      expect(b.valid, false);
      expect(b.copy(options: ['Sim', 'Não']).valid, true);
      expect(b.copy(options: ['Sim', 'Sim']).valid, false);
      expect(b.preview, contains('Marina (exemplo)'));
      final api = HttpCampaignBackend(
        origin: 'https://example.invalid',
        client: MockClient(
          (r) async => http.Response(
            jsonEncode({'success': true, 'brand_id': 'foreign'}),
            200,
          ),
        ),
      );
      await expectLater(
        api.list(session, 'brand-a'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  test('strategy dates, caps, and funnel ratios fail closed', () {
    final data = {
      'segment': 'opted_in_customers',
      'date': '2027-01-05',
      'time': '09:30',
      'timezone': 'America/Fortaleza',
      'audience_cap': 240,
      'daily_cap': 80,
    };
    final strategy = CampaignStrategy.from(data);
    expect(strategy.minimumDays, 3);
    for (final invalid in [
      {'date': '2027-02-30'},
      {'time': '25:00'},
      {'daily_cap': 241},
      {'segment': 'all_contacts'},
      {'timezone': 'UTC'},
    ]) {
      expect(
        () => CampaignStrategy.from({...data, ...invalid}),
        throwsA(isA<ApiFailure>()),
      );
    }
    final p = CampaignPlan.empty().copy(strategy: strategy);
    expect(p.body('x')['strategy'], data);
    final record = CampaignRecord(historyRow());
    expect(record.rate('read_count', 'delivered_count'), isNull);
    // Even a seemingly perfect legacy delivery count cannot establish a rate.
    expect(record.counters['sent_count'], 12);
    expect(record.counters['delivered_count'], 12);
    expect(record.rate('delivered_count', 'sent_count'), isNull);
    expect(record.rate('replied_count', 'delivered_count'), isNull);
    expect(record.rate('opted_out_count', 'sent_count'), 1);
    expect(
      CampaignRecord({
        ...historyRow(),
        'counters': {...object(historyRow()['counters']), 'sent_count': 0},
      }).rate('opted_out_count', 'sent_count'),
      isNull,
    );
  });
  test(
    'audience report cannot impersonate a different revision or account or misstate counts',
    () {
      final p = CampaignPlan.empty().copy(
        strategy: const CampaignStrategy(
          segment: 'opted_in_customers',
          date: '2027-01-05',
          time: '09:30',
          timezone: 'America/Fortaleza',
          audienceCap: 3,
          dailyCap: 2,
        ),
      );
      final payload = <String, dynamic>{
        'id': p.id,
        'version': p.version,
        'channel': 'whatsapp',
        'instance_id': 'fixture-wa',
        'segment': 'opted_in_customers',
        'dispatch_enabled': false,
        'checked_at': '2026-12-29T14:00:00Z',
        'counts': {
          'records': 2,
          'invalid_phone': 0,
          'duplicates': 0,
          'unique_phones': 2,
          'eligible': 1,
          'opted_out': 0,
          'blocked': 0,
          'revoked': 0,
          'self': 0,
          'no_proof': 1,
        },
        'planned': 1,
        'above_cap': 0,
        'minimum_days': 1,
        'audience_cap': 3,
        'daily_cap': 2,
      };
      expect(AudiencePreview(payload, p, 'fixture-wa').planned, 1);
      for (final patch in [
        {'version': 99},
        {'instance_id': 'foreign'},
        {'dispatch_enabled': true},
        {'planned': 2},
        {
          'counts': {...object(payload['counts']), 'no_proof': 0},
        },
      ]) {
        expect(
          () => AudiencePreview({...payload, ...patch}, p, 'fixture-wa'),
          throwsA(isA<ApiFailure>()),
        );
      }
    },
  );
  test('legacy delivery is unknown even with nonzero read counts', () {
    final record = CampaignRecord({
      ...historyRow(),
      'counters': {
        ...object(historyRow()['counters']),
        'sent_count': 2,
        'delivered_count': 2,
        'read_count': 1,
        'replied_count': 1,
        'opted_out_count': 0,
      },
    });
    expect(record.rate('delivered_count', 'sent_count'), isNull);
    expect(record.rate('read_count', 'delivered_count'), isNull);
    expect(record.rate('replied_count', 'delivered_count'), isNull);
    expect(record.rate('opted_out_count', 'sent_count'), 0);
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('history, planning editor, review and saving at ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = CampaignApi();
      await t.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: CampaignsPage(
            session: session,
            workspace: FakeWorkspace(),
            api: api,
            onLogout: () async {},
          ),
        ),
      );
      await t.pumpAndSettle();
      await tap(t, 'Natal de relacionamento');
      expect(find.text('Histórico • Concluída • 26/12/2026'), findsOneWidget);
      expect(find.text('—'), findsWidgets);
      expect(
        find.textContaining(
          'Histórico legado: confirmação de entrega indisponível',
        ),
        findsOneWidget,
      );
      expect(find.text('Entrega legada*'), findsOneWidget);
      if (size.width < 900) await tap(t, 'Voltar às campanhas');
      await tap(t, 'Planejamentos');
      await tap(t, 'Novo planejamento');
      expect(find.text('Estratégia'), findsOneWidget);
      Finder field(String label) => find.widgetWithText(TextFormField, label);
      await t.ensureVisible(field('Nome da campanha'));
      await t.enterText(field('Nome da campanha'), 'Coleção QA');
      await t.pumpAndSettle();
      await t.ensureVisible(field('Objetivo'));
      await t.enterText(field('Objetivo'), 'Apresentar novidades');
      await t.pumpAndSettle();
      final editorScroll = find
          .descendant(
            of: find.byKey(const PageStorageKey('campaign-editor')),
            matching: find.byType(Scrollable),
          )
          .first;
      final configure = find.text('Definir alcance');
      if (configure.evaluate().isEmpty) {
        await t.scrollUntilVisible(configure, 220, scrollable: editorScroll);
      }
      await tap(t, 'Definir alcance');
      expect(find.text('Público, agenda e limites'), findsOneWidget);
      final cap = field('Teto total de pessoas'),
          daily = field('Teto diário de pessoas');
      await t.ensureVisible(cap);
      await t.enterText(cap, '240');
      await t.pumpAndSettle();
      await t.ensureVisible(daily);
      await t.enterText(daily, '241');
      await t.pumpAndSettle();
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Aplicar planejamento'),
            )
            .onPressed,
        isNull,
      );
      await t.enterText(daily, '80');
      await t.pumpAndSettle();
      await tap(t, 'Aplicar planejamento');
      expect(find.textContaining('240 pessoas no total'), findsOneWidget);
      final content = field('Conteúdo da mensagem');
      if (content.evaluate().isEmpty) {
        await t.scrollUntilVisible(content, 240, scrollable: editorScroll);
      }
      await t.ensureVisible(content);
      await t.enterText(content, 'Olá {{nome}}!');
      await t.pumpAndSettle();
      expect(api.writes, 0);
      await tap(t, 'Salvar planejamento');
      expect(find.text('Salvar planejamento?'), findsOneWidget);
      expect(api.writes, 0);
      await tap(t, 'Confirmar registro');
      expect(api.writes, 1);
      expect(api.records.length, 1);
      expect(api.last!['title'], 'Coleção QA');
      expect(object(api.last!['strategy'])['audience_cap'], 240);
      expect(object(api.last!['strategy'])['daily_cap'], 80);
      final review = find.text('Revisar público elegível');
      if (review.evaluate().isEmpty) {
        await t.scrollUntilVisible(review, -220, scrollable: editorScroll);
      }
      await tap(t, 'Revisar público elegível');
      expect(find.text('Revisão do público'), findsOneWidget);
      await t.tap(find.byType(DropdownButtonFormField<String>).last);
      await t.pumpAndSettle();
      await t.tap(find.text('Conta QA · Conectada (cadastro)').last);
      await t.pumpAndSettle();
      await tap(t, 'Conferir público');
      expect(find.text('Com opt-in comprovado'), findsOneWidget);
      expect(find.text('Resultado da conferência'), findsOneWidget);
      expect(api.reviews, 1);
      expect(api.writes, 1);
      await tap(t, 'Concluir');
      expect(find.text('Revisão do público'), findsNothing);
      final lab = find.text('Laboratório de fila');
      if (lab.evaluate().isEmpty) {
        await t.scrollUntilVisible(lab, 140, scrollable: editorScroll);
      }
      await tap(t, 'Laboratório de fila');
      await tap(t, 'Criar fila de teste');
      await tap(t, 'Criar fila fictícia');
      await tap(t, 'Iniciar');
      final menu = find.byType(DropdownButtonFormField<String>).last;
      await t.ensureVisible(menu);
      await t.tap(menu);
      await t.pumpAndSettle();
      await t.tap(find.text('Perda de confirmação').last);
      await t.pumpAndSettle();
      api.loseSandbox = true;
      await tap(t, 'Processar próxima etapa');
      expect(
        find.text('Novas ações bloqueadas até atualizar o estado.'),
        findsOneWidget,
      );
      expect(find.textContaining('Última leitura confirmada'), findsOneWidget);
      expect(
        find.text('Nenhuma etapa foi aceita pelo simulador.'),
        findsNothing,
      );
      await tap(t, 'Atualizar fila');
      expect(find.text('Em confirmação'), findsWidgets);
      expect(
        t
            .widget<FilledButton>(
              find.ancestor(
                of: find.text('Processar próxima etapa'),
                matching: find.byWidgetPredicate((w) => w is FilledButton),
              ),
            )
            .onPressed,
        isNull,
      );
      await tap(t, 'Pausar');
      await tap(t, 'Consultar recibo');
      expect(api.sandboxCommands, 4);
      expect(api.writes, 1);
      await tap(t, 'Concluir');
      await tap(t, 'Laboratório de fila');
      expect(find.text('Retomar'), findsOneWidget);
      await tap(t, 'Retomar');
      await tap(t, 'Retirar');
      // First actor already accepted; withdrawal there must not erase receipt.
      await tap(t, 'Confirmar retirada');
      await tap(t, 'Concluir');
      expect(t.takeException(), isNull);
    });
  }
}
