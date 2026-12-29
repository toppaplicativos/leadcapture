import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/campaigns/api.dart';
import 'package:leadcapture_flutter/src/campaigns/sandbox_queue.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'campaigns_test.dart' show CampaignApi, session;

final plan = CampaignPlan(
  id: 'b' * 32,
  version: 1,
  title: 'Coleção QA',
  goal: 'QA',
  audience: 'QA',
  archived: false,
  blocks: CampaignPlan.empty().blocks,
);
JsonMap payload({
  bool active = true,
  bool channel = false,
  bool review = false,
  String decision = 'pending',
}) => {
  'synthetic': true,
  'dispatch_enabled': false,
  'run': {
    'id': 'a' * 32,
    'plan_id': plan.id,
    'plan_version': 1,
    'revision': 1,
    'title': plan.title,
    'account': 'sandbox-whatsapp',
    'state': 'paused',
    'source_current': true,
    'mutation_enabled': true,
    'integrated': true,
    'actor_count': 1,
    'block_count': 1,
    'omitted_count': 0,
    'actors': [
      {'actor': 1, 'consent': decision == 'granted'},
    ],
    'tasks': [
      {
        'seq': 1,
        'actor': 1,
        'block_order': 1,
        'block_type': 'text',
        'state': decision == 'withdrawn' ? 'blocked' : 'queued',
        'attempts': 0,
        'lease_expired': false,
      },
    ],
    'events': [],
    'gates': {
      'active': active,
      'channel': channel,
      'review': review,
      'channel_revision': 2,
      'decisions': active
          ? [
              {'actor': 1, 'decision': decision},
            ]
          : [],
      'reason': !active
          ? 'gate_unavailable'
          : !channel
          ? 'channel_blocked'
          : !review
          ? 'review_required'
          : null,
    },
  },
};

class GateApi extends CampaignApi {
  GateApi(this.raw);
  JsonMap raw;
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
    'integrated_available': true,
    'runs': [
      {'id': 'a' * 32, 'plan_id': p.id, 'plan_version': 1, 'state': 'paused'},
    ],
  }, p);
  @override
  Future<SandboxRun> sandboxDetail(
    Session s,
    String brand,
    CampaignPlan p,
    String id,
  ) async => SandboxRun(raw, p.id, runId: id);
}

void main() {
  test(
    'three separate controls, invalid or missing gate response fails closed',
    () {
      final noChannel = SandboxRun(payload(), plan.id);
      expect(noChannel.gateReady, false);
      expect(noChannel.nextConsent, false);
      final noReview = SandboxRun(
        payload(channel: true, decision: 'granted'),
        plan.id,
      );
      expect(noReview.gateReady, false);
      expect(noReview.nextConsent, true);
      final noConsent = SandboxRun(
        payload(channel: true, review: true),
        plan.id,
      );
      expect(noConsent.gateReady, true);
      expect(noConsent.nextConsent, false);
      final all = SandboxRun(
        payload(channel: true, review: true, decision: 'granted'),
        plan.id,
      );
      expect(all.gateReady && all.nextConsent, true);
      final unavailable = SandboxRun(payload(active: false), plan.id);
      expect(unavailable.gateReady, false);
      for (final patch in [
        {'gates': null},
        {'integrated': false},
        {
          'gates': {
            ...object(object(payload()['run'])['gates']),
            'review': true,
          },
        },
        {
          'gates': {
            ...object(object(payload()['run'])['gates']),
            'decisions': [
              {'actor': 1, 'decision': 'granted'},
            ],
          },
        },
      ]) {
        final raw = payload();
        expect(
          () => SandboxRun({
            ...raw,
            'run': {...object(raw['run']), ...patch},
          }, plan.id),
          throwsA(isA<ApiFailure>()),
        );
      }
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'protected queue is visibly blocked until all requirements are met ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = GateApi(payload(channel: true, review: true));
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SandboxQueueDialog(
                api: api,
                session: session,
                brand: 'brand-a',
                plan: plan,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Proteções da fila'), findsOneWidget);
        expect(find.text('BLOQUEADO'), findsOneWidget);
        final start = find.ancestor(
          of: find.text('Iniciar'),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        );
        await t.ensureVisible(start);
        await t.pumpAndSettle();
        expect(t.widget<FilledButton>(start).onPressed, isNull);
        api.raw = payload(channel: true, review: true, decision: 'granted');
        final refresh = find.text('Atualizar fila');
        await t.ensureVisible(refresh);
        await t.tap(refresh);
        await t.pumpAndSettle();
        expect(find.text('LIBERADO QA'), findsOneWidget);
        expect(t.widget<FilledButton>(start).onPressed, isNotNull);
        expect(t.takeException(), isNull);
      },
    );
  }
}
