import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'package:leadcapture_flutter/src/automations/draft_api.dart';
import 'package:leadcapture_flutter/src/automations/page.dart';
import 'package:leadcapture_flutter/src/automations/draft_studio.dart';
import 'workspace_fixture.dart';
import 'automations_test.dart' show AutoApi;
import 'desktop_navigation_test.dart' show MemoryDesktopMenuStore;

const session = Session('fixture-token', {'id': 'qa'});

class DraftApi implements AutomationDraftBackend {
  final Map<String, List<RuleDraft>> records = {};
  final Map<String, RuleReceipt> receipts = {};
  int saves = 0, simulations = 0;
  bool lost = false, enabled = true;
  JsonMap summary(RuleDraft d) => {
    'id': d.id,
    'version': d.version,
    'title': d.title,
    'trigger_kind': d.trigger['kind'],
    'step_count': d.steps.length,
    'archived': d.archived,
    'saved_at': '2026-12-29T13:00:00Z',
  };
  @override
  Future<RuleSnapshot> list(Session s, String b, int offset) async =>
      RuleSnapshot({
        'available': true,
        'mutation_enabled': enabled,
        'execution_enabled': false,
        'drafts': b == 'brand-a'
            ? [for (final r in records.values) summary(r.last)]
            : [],
        'more': false,
      });
  @override
  Future<RuleDetail> detail(
    Session s,
    String b,
    String id,
    int? version,
  ) async {
    expect(b, 'brand-a');
    final all = records[id]!, d = version == null ? all.last : all[version - 1];
    return RuleDetail({
      'draft': {
        ...summary(d),
        'definition': d.definition,
        'execution_enabled': false,
      },
      'latest_version': all.length,
      'revisions': all.reversed.map(summary).toList(),
      'execution_enabled': false,
    });
  }

  @override
  Future<RuleReceipt> save(Session s, String b, JsonMap body) async {
    expect(b, 'brand-a');
    expect(body['confirm'], true);
    saves++;
    final id = str(body['id']), op = str(body['operation_id']);
    if (receipts.containsKey(op)) return receipts[op]!;
    final existing = records.putIfAbsent(id, () => []);
    expect(body['version'], existing.length);
    final d = RuleDraft(
      id: id,
      version: existing.length + 1,
      definition: cloneMap(object(body['definition'])),
    );
    expect(d.issues, isEmpty);
    existing.add(d);
    final receipt = RuleReceipt({
      'id': id,
      'operation_id': op,
      'version': d.version,
    });
    receipts[op] = receipt;
    if (lost) {
      lost = false;
      throw const ApiFailure('Resposta perdida.');
    }
    return receipt;
  }

  @override
  Future<RuleReceipt?> receipt(Session s, String b, String operation) async =>
      b == 'brand-a' ? receipts[operation] : null;
  @override
  Future<RuleSimulation> simulate(
    Session s,
    String b,
    RuleDraft d,
    String msg,
    String status,
    String tag,
  ) async {
    expect(b, 'brand-a');
    expect(d.issues, isEmpty);
    simulations++;
    return RuleSimulation({
      'mode': 'synthetic_draft_review',
      'execution_enabled': false,
      'scenario_at': '2026-12-29T13:00:00Z',
      'results': [
        {'key': 'first_contact', 'outcome': 'review_required'},
        {'key': 'missing_consent', 'outcome': 'consent_missing'},
        {'key': 'withdrawn', 'outcome': 'opted_out'},
        {'key': 'saturation', 'outcome': 'daily_limit'},
      ],
    });
  }
}

RuleDraft validDraft() {
  var d = RuleDraft.empty();
  d = d.withField('title', 'Orçamento');
  d = d.withField('trigger', {
    ...d.trigger,
    'keywords': ['orçamento'],
  });
  d = d.withField('pipeline', [
    {...d.steps.first, 'content': 'Olá!'},
  ]);
  return d;
}

void main() {
  test('normalized empty keyword is rejected before saving or simulation', () {
    final d = validDraft();
    for (final keywords in [
      ['\u0301'],
      ['orçamento', 'orc\u0327amento'],
    ]) {
      expect(
        d.withField('trigger', {...d.trigger, 'keywords': keywords}).issues,
        isNotEmpty,
      );
    }
    expect(
      d.withField('trigger', {
        ...d.trigger,
        'keywords': ['orc\u0327amento'],
      }).issues,
      isEmpty,
    );
  });
  test(
    'local validation, canonical trigger, guard conditions and compatibility',
    () {
      final d = validDraft();
      expect(d.issues, isEmpty);
      expect(
        d.withField('conditions', {
          ...d.conditions,
          'consent_required': false,
        }).issues,
        isNotEmpty,
      );
      expect(
        d.withField('trigger', {
          ...d.trigger,
          'keywords': ['promoção', 'promocao'],
        }).issues,
        isNotEmpty,
      );
      expect(
        d.withField('limits', {...d.limits, 'per_hour': 101}).issues,
        isNotEmpty,
      );
      expect(
        d.withField('pipeline', [
          {...d.steps.first, 'type': 'enviar_dm_wa'},
        ]).issues,
        isNotEmpty,
      );
      final agenda = d
          .withField('trigger', scheduleTrigger('semanal'))
          .withField('pipeline', [
            {...d.steps.first, 'target': 'reviewed_audience'},
          ]);
      expect(agenda.issues, isEmpty);
      expect(
        agenda.withField('trigger', {...agenda.trigger, 'weekdays': []}).issues,
        isNotEmpty,
      );
      expect(d.withField('title', 'Novo').changesFrom(d), ['title']);
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'editor inerte, recibo perdido, histórico de revisão em ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = DraftApi(),
            live = AutoApi(),
            nav = MemoryDesktopMenuStore('icons');
        await t.pumpWidget(
          DesktopMenuHost(
            store: nav,
            child: MaterialApp(
              theme: leadTheme(),
              home: AutomationsPage(
                session: session,
                workspace: FakeWorkspace(),
                api: live,
                draftApi: api,
                onLogout: () async {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        Future<void> tap(String label) async {
          final f = find.text(label).first;
          await t.ensureVisible(f);
          await t.tap(f);
          await t.pumpAndSettle();
        }

        Future<void> field(String name, String value) async {
          final f = find.widgetWithText(TextFormField, name);
          if (f.evaluate().isEmpty) {
            final scroll = find
                .descendant(
                  of: find.byKey(
                    PageStorageKey(
                      'rule-editor-${name == 'Nome da regra' || name.startsWith('Palavras') ? 0 : 2}',
                    ),
                  ),
                  matching: find.byType(Scrollable),
                )
                .first;
            await t.scrollUntilVisible(f, 180, scrollable: scroll);
          }
          await t.ensureVisible(f);
          await t.enterText(f, value);
          await t.pumpAndSettle();
        }

        await tap('Editor');
        await tap('Nova regra');
        await field('Nome da regra', 'Orçamento QA');
        await field('Palavras-chave (separadas por vírgula)', 'orçamento');
        if (size.width >= 1160) {
          await t.tap(find.byKey(const ValueKey('desktop-menu-expanded')));
          await t.pumpAndSettle();
          expect(
            find.byKey(const Key('desktop-expanded-rail')),
            findsOneWidget,
          );
          expect(find.text('Orçamento QA'), findsWidgets);
          await t.tap(find.byKey(const ValueKey('desktop-menu-icons')));
          await t.pumpAndSettle();
        }
        await tap('Continuar');
        expect(find.text('Quem pode passar?'), findsOneWidget);
        await tap('Continuar');
        await field('Conteúdo planejado', 'Olá, {{nome}}!');
        await tap('Continuar');
        expect(find.text('Revisão do projeto'), findsOneWidget);
        expect(api.saves, 0);
        api.lost = true;
        await tap('Salvar revisão');
        await tap('Confirmar revisão');
        expect(api.saves, 1);
        expect(api.records.values.single.length, 1);
        if (size.width >= 1160) {
          final target = find.byKey(const ValueKey('desktop-tool-/dashboard'));
          await t.ensureVisible(target);
          await t.pumpAndSettle();
          await t.tap(target);
          await t.pumpAndSettle();
          expect(
            find.text('Confirme o recibo do projeto antes de sair.'),
            findsOneWidget,
          );
          expect(find.byType(RuleStudio), findsOneWidget);
          ScaffoldMessenger.of(
            t.element(find.byType(RuleStudio)),
          ).hideCurrentSnackBar();
          await t.pumpAndSettle();
        }
        expect(find.text('Verificar recibo'), findsOneWidget);
        await tap('Verificar recibo');
        expect(api.saves, 1);
        final studio = t.state<RuleStudioState>(find.byType(RuleStudio));
        expect(studio.pending, isNull, reason: studio.error);
        expect(studio.draft?.version, 1, reason: studio.error);
        expect(studio.info, 'Revisão 1 salva. Sem execução.');
        await tap('1 · Gatilho');
        await field('Nome da regra', 'R');
        final name = find.widgetWithText(TextFormField, 'Nome da regra');
        expect(
          t
              .widget<EditableText>(
                find.descendant(of: name, matching: find.byType(EditableText)),
              )
              .focusNode
              .hasFocus,
          isTrue,
          reason:
              'Notices must not remove input focus on the first new character.',
        );
        await field('Nome da regra', 'Orçamento QA revisado');
        await tap('4 · Revisão');
        await tap('Salvar revisão');
        await tap('Confirmar revisão');
        expect(api.records.values.single.length, 2);
        final cmp = find.text('Comparar').first;
        if (cmp.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            cmp,
            300,
            scrollable: find
                .descendant(
                  of: find.byKey(const PageStorageKey('rule-editor-3')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        }
        await t.ensureVisible(cmp);
        await t.pumpAndSettle();
        await t.tap(cmp);
        await t.pumpAndSettle();
        expect(studio.previous?.version, 1, reason: studio.error);
        expect(studio.draft?.changesFrom(studio.previous!), ['title']);
        expect(api.records.values.single.first.title, 'Orçamento QA');
        expect(live.simCalls, 0);
        expect(t.takeException(), isNull);
      },
    );
  }
}
