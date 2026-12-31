import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/operations/readiness.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'campaigns_test.dart' show session;

JsonMap row(
  String id,
  String area,
  String state,
  String evidence,
  String reason, {
  int? count,
  bool more = false,
  String? action,
}) => {
  'id': id,
  'area': area,
  'state': state,
  'evidence': evidence,
  'reason': reason,
  'count': count,
  'more': more,
  'action': action,
};
JsonMap fixture() => {
  'success': true,
  'brand_id': 'brand-a',
  'mode': 'read_only_preflight',
  'dispatch_enabled': false,
  'pilot_ready': false,
  'checked_at': '2026-12-29T20:56:00.000Z',
  'modules': {'campaigns': true, 'automations': true},
  'monthly_plan_limit': 200,
  'shared_usage_verified': false,
  'checks': [
    row(
      'campaign_planning',
      'campaigns',
      'observed',
      'configuration',
      'enabled',
      count: 3,
      action: 'campaigns',
    ),
    row(
      'audience_sources',
      'campaigns',
      'unknown',
      'configuration',
      'schema_missing',
      action: 'campaigns',
    ),
    row(
      'sender_record',
      'campaigns',
      'observed',
      'legacy',
      'connected_record',
      count: 1,
    ),
    row(
      'queue_configuration',
      'campaigns',
      'observed',
      'configuration',
      'enabled',
      count: 1,
      action: 'campaigns',
    ),
    row(
      'queue_reconciliation',
      'campaigns',
      'blocked',
      'qa',
      'unresolved_attempts',
      count: 1,
      action: 'campaigns',
    ),
    row(
      'queue_receipts',
      'campaigns',
      'observed',
      'qa',
      'fake_receipts',
      count: 1,
      action: 'campaigns',
    ),
    row(
      'legacy_campaigns',
      'campaigns',
      'blocked',
      'legacy',
      'legacy_active',
      count: 1,
      action: 'campaigns',
    ),
    row(
      'automation_editor',
      'automations',
      'observed',
      'configuration',
      'enabled',
      count: 2,
      action: 'automations',
    ),
    row(
      'automation_replay',
      'automations',
      'unknown',
      'qa',
      'replay_not_persisted',
      action: 'automations',
    ),
    row(
      'legacy_automations',
      'automations',
      'blocked',
      'legacy',
      'legacy_active',
      count: 200,
      more: true,
      action: 'automations',
    ),
    row(
      'trusted_consent',
      'pilot',
      'blocked',
      'implementation',
      'trusted_ingress_missing',
    ),
    row(
      'official_sender',
      'pilot',
      'blocked',
      'implementation',
      'official_sender_unverified',
    ),
    row(
      'shared_budget',
      'pilot',
      'blocked',
      'implementation',
      'shared_quota_missing',
    ),
    row(
      'worker',
      'pilot',
      'blocked',
      'implementation',
      'native_worker_missing',
    ),
    row(
      'callback',
      'pilot',
      'blocked',
      'implementation',
      'official_callback_missing',
    ),
    row(
      'rollback',
      'pilot',
      'unknown',
      'implementation',
      'staging_rollback_unverified',
    ),
  ],
};

class FixtureReadiness implements ReadinessBackend {
  bool fail = false;
  int calls = 0;
  @override
  Future<ReadinessReport> report(Session s, String brand) async {
    expect(brand, 'brand-a');
    calls++;
    if (fail) throw const ApiFailure('Leitura interrompida');
    return ReadinessReport(fixture(), brand);
  }
}

void main() {
  test(
    'strict snapshot forbids crossing brand, partial checks, readiness and optimistic status',
    () {
      final f = fixture();
      expect(ReadinessReport(f, 'brand-a').count('blocked'), 8);
      final bad = [
        {'pilot_ready': true},
        {'dispatch_enabled': true},
        {'brand_id': 'foreign'},
        {'shared_usage_verified': true},
        {'checks': objects(f['checks']).take(10).toList()},
        {
          'checks': [
            for (final r in objects(f['checks']))
              r['id'] == 'trusted_consent' ? {...r, 'state': 'observed'} : r,
          ],
        },
        {
          'checks': [
            for (final r in objects(f['checks']))
              r['id'] == 'queue_receipts'
                  ? {...r, 'more': true, 'count': 1}
                  : r,
          ],
        },
        {
          'checks': [
            for (final r in objects(f['checks']))
              r['id'] == 'sender_record'
                  ? {...r, 'action': 'https://attacker.invalid'}
                  : r,
          ],
        },
      ];
      for (final patch in bad) {
        expect(
          () => ReadinessReport({...f, ...patch}, 'brand-a'),
          throwsA(isA<ApiFailure>()),
        );
      }
    },
  );
  test(
    'readiness client posts no input and uses exact scoped route, no redirects',
    () async {
      final api = HttpReadinessBackend(
        origin: Uri.parse('https://api.example.invalid'),
        client: MockClient((r) async {
          expect(r.url.path, '/api/operations-native/readiness');
          expect(r.method, 'POST');
          expect(r.headers['x-brand-id'], 'brand-a');
          expect(r.headers['authorization'], 'Bearer fixture-token');
          expect(r.followRedirects, false);
          expect(r.body, '{}');
          return http.Response(jsonEncode(fixture()), 200);
        }),
      );
      expect((await api.report(session, 'brand-a')).monthlyLimit, 200);
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'filtered pilot gaps and lost refresh stay blocked ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = FixtureReadiness();
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReadinessDialog(
                api: api,
                session: session,
                brand: 'brand-a',
                brandName: 'Aurora QA',
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Piloto real bloqueado'), findsOneWidget);
        expect(find.text('200 / mês'), findsOneWidget);
        final pilot = find.widgetWithText(ChoiceChip, 'Piloto real');
        await t.ensureVisible(pilot);
        await t.tap(pilot);
        await t.pumpAndSettle();
        expect(find.text('Consentimento verificável'), findsOneWidget);
        expect(find.text('Canal registrado'), findsNothing);
        final unknown = find.widgetWithText(ChoiceChip, 'Sem prova');
        await t.ensureVisible(unknown);
        await t.tap(unknown);
        await t.pumpAndSettle();
        expect(find.text('Homologação e reversão'), findsOneWidget);
        expect(find.text('Consentimento verificável'), findsNothing);
        api.fail = true;
        final refresh = find.text('Atualizar diagnóstico');
        await t.tap(refresh);
        await t.pumpAndSettle();
        expect(find.text('Diagnóstico não confirmado'), findsOneWidget);
        expect(find.text('O piloto permanece bloqueado.'), findsOneWidget);
        expect(find.text('200 / mês'), findsNothing);
        api.fail = false;
        await t.tap(refresh);
        await t.pumpAndSettle();
        expect(find.text('Piloto real bloqueado'), findsOneWidget);
        expect(api.calls, 3);
        expect(t.takeException(), isNull);
      },
    );
  }
}
