import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/campaigns/api.dart';
import 'package:leadcapture_flutter/src/campaigns/consent_lab.dart';
import 'campaigns_test.dart' show session;

final plan = CampaignPlan(
  id: '1' * 32,
  version: 1,
  title: 'Coleção QA',
  goal: 'Teste',
  audience: 'Fictício',
  archived: false,
  blocks: [CampaignBlock(id: '2' * 32, channel: 'whatsapp', type: 'text')],
);
JsonMap base(String id) => {
  'id': id,
  'plan_id': plan.id,
  'plan_version': 1,
  'revision': 1,
  'source_current': true,
  'mutation_enabled': true,
  'account': 'QA-CONTA',
  'sender': 'QA-REMETENTE',
  'portfolio': 'QA-NEGOCIO',
  'actor': 'QA-1',
  'alias': 'QA.BSUID-1',
  'purpose': 'marketing',
  'notice': 'qa-marketing-v1',
  'notice_text': 'Aceito novidades de teste. Posso cancelar.',
  'channel': 'unverified',
  'consent': 'absent',
  'suppressed': false,
  'clock': 0,
  'challenge_expires_at': null,
  'proof_ref': null,
  'proof_alias': null,
  'verified_at': null,
  'would_eligible': false,
  'events': <JsonMap>[],
};
JsonMap result(JsonMap data) => {
  'synthetic': true,
  'dispatch_enabled': false,
  'run': data,
};

class LabApi implements ConsentLabBackend {
  JsonMap? state;
  bool lost = false;
  int commands = 0;
  @override
  Future<ConsentLabListing> consentLabList(
    Session s,
    String b,
    CampaignPlan p,
  ) async => ConsentLabListing({
    'synthetic': true,
    'dispatch_enabled': false,
    'available': true,
    'enabled': true,
    'plan_id': p.id,
    'version': p.version,
    'runs': state == null
        ? []
        : [
            {
              'id': state!['id'],
              'revision': state!['revision'],
              'created_at': '2026-12-29T00:00:00Z',
            },
          ],
  }, p);
  @override
  Future<ConsentLabRun> consentLabDetail(
    Session s,
    String b,
    CampaignPlan p,
    String id,
  ) async => ConsentLabRun(result(state!), p, id);
  @override
  Future<ConsentLabRun> consentLabCreate(
    Session s,
    String b,
    CampaignPlan p,
    String id,
  ) async {
    expect(b, 'brand-a');
    state = base(id);
    return ConsentLabRun(result(state!), p, id);
  }

  @override
  Future<ConsentLabRun> consentLabCommand(
    Session s,
    String b,
    CampaignPlan p,
    JsonMap c,
  ) async {
    expect(c['revision'], state!['revision']);
    commands++;
    final n = (state!['revision'] as int) + 1;
    final e = state!['events'] as List<JsonMap>;
    String outcome = 'state_blocked';
    switch (c['action']) {
      case 'authorize':
        state!['channel'] = 'authorized';
        outcome = 'channel_verified';
        break;
      case 'first_accept':
        state!['consent'] = 'pending';
        state!['challenge_expires_at'] = 600;
        outcome = 'challenge_issued';
        break;
      case 'confirm':
        if (c['scenario'] == 'valid') {
          state!['consent'] = 'verified';
          state!['proof_ref'] = 'a' * 24;
          state!['proof_alias'] = state!['alias'];
          state!['verified_at'] = 0;
          state!['would_eligible'] = true;
          outcome = 'proof_verified';
        } else {
          outcome = 'channel_mismatch';
        }
        break;
      case 'withdraw':
        state!['suppressed'] = true;
        state!['consent'] = 'withdrawn';
        state!['would_eligible'] = false;
        outcome = 'suppression_recorded';
        break;
      case 'rotate_alias':
        state!['alias'] = 'QA.BSUID-2';
        outcome = 'suppression_preserved';
        break;
    }
    state!['revision'] = n;
    e.add({
      'revision': n,
      'action': c['action'],
      'outcome': outcome,
      'event_ref': 'a' * 24,
      'clock_seconds': 0,
    });
    if (lost) {
      lost = false;
      throw const ApiFailure('Resposta perdida');
    }
    return ConsentLabRun(result(state!), p, str(state!['id']));
  }
}

void main() {
  test('scope and decision validation fail closed', () {
    final id = '3' * 32, r = base(id);
    expect(ConsentLabRun(result(r), plan, id).eligible, false);
    for (final patch in [
      {'would_eligible': true},
      {'plan_version': 2},
      {'account': 'actual'},
      {'revision': 2},
      {'suppressed': true},
    ]) {
      expect(
        () => ConsentLabRun(result({...r, ...patch}), plan, id),
        throwsA(isA<ApiFailure>()),
      );
    }
    expect(
      () => ConsentLabRun({...result(r), 'dispatch_enabled': true}, plan, id),
      throwsA(isA<ApiFailure>()),
    );
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('QA lifecycle and lost acknowledgement ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = LabApi();
      await t.pumpWidget(
        MaterialApp(
          home: ConsentLabDialog(
            api: api,
            session: session,
            brand: 'brand-a',
            plan: plan,
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label);
        if (f.evaluate().isNotEmpty) {
          await t.ensureVisible(f);
          await t.pumpAndSettle();
        }
        if (!f.hitTestable().evaluate().isNotEmpty) {
          final list = find.byType(ListView).first;
          await t.scrollUntilVisible(
            f,
            180,
            scrollable: find
                .descendant(of: list, matching: find.byType(Scrollable))
                .first,
          );
          await t.pumpAndSettle();
        }
        await t.tap(f.hitTestable().first);
        await t.pumpAndSettle();
      }

      await tap('Criar ensaio fictício');
      await tap('Criar ensaio QA');
      await tap('Autorizar canal QA');
      await tap('Registrar aceite inicial QA');
      api.lost = true;
      await tap('Confirmar desafio QA');
      expect(find.text('Atualizar antes de continuar'), findsOneWidget);
      expect(api.commands, 3);
      await tap('Atualizar antes de continuar');
      expect(api.commands, 3);
      if (size.width < 1000) {
        await tap('Evidências');
        expect(find.text('Apto apenas no ensaio'), findsWidgets);
        await tap('Etapas');
      } else {
        expect(find.text('Apto apenas no ensaio'), findsOneWidget);
      }
      await tap('Proteções');
      await tap('Retirar consentimento QA');
      await tap('Trocar identidade QA');
      if (size.width < 1000) await tap('Evidências');
      expect(find.text('Envio bloqueado'), findsWidgets);
      expect(find.text('Bloqueio preservado na nova identidade'), findsWidgets);
      expect(api.commands, 5);
      expect(t.takeException(), isNull);
    });
  }
}
