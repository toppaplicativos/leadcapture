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
    testWidgets(
      'history, planning editor, review and saving at ${size.width}',
      (t) async {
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
        expect(t.takeException(), isNull);
      },
    );
  }
}
