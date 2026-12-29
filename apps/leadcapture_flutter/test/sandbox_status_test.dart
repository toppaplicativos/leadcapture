import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/campaigns/api.dart';
import 'package:leadcapture_flutter/src/campaigns/sandbox_status.dart';
import 'campaigns_test.dart' show session;

final run = SandboxRun({
  'synthetic': true,
  'dispatch_enabled': false,
  'run': {
    'id': '1' * 32,
    'plan_id': '2' * 32,
    'plan_version': 1,
    'revision': 3,
    'title': 'Coleção QA',
    'account': 'sandbox-whatsapp',
    'state': 'running',
    'source_current': true,
    'mutation_enabled': true,
    'status_enabled': true,
    'actor_count': 1,
    'block_count': 2,
    'omitted_count': 0,
    'actors': [
      {'actor': 1, 'consent': true},
    ],
    'tasks': [
      {
        'seq': 1,
        'actor': 1,
        'block_order': 1,
        'block_type': 'text',
        'state': 'uncertain',
        'attempts': 1,
        'lease_expired': false,
      },
      {
        'seq': 2,
        'actor': 1,
        'block_order': 2,
        'block_type': 'text',
        'state': 'queued',
        'attempts': 0,
        'lease_expired': false,
      },
    ],
    'events': [],
  },
}, '2' * 32);

class StatusApi implements SandboxStatusBackend {
  final List<JsonMap> events = [];
  bool lost = false;
  int calls = 0;
  JsonMap proof() {
    final matched = events.where((e) => e['outcome'] == 'matched').toList();
    String? when(String kind) =>
        matched.where((e) => e['status'] == kind).firstOrNull?['occurred_at']
            as String?;
    final read = when('read'),
        sent = when('sent'),
        delivered = when('delivered'),
        failed = when('failed');
    final accepted = matched.isNotEmpty,
        conflict = failed != null && (read != null || delivered != null);
    return {
      'synthetic': true,
      'dispatch_enabled': false,
      'available': true,
      'enabled': true,
      'run_id': run.id,
      'plan_id': run.data['plan_id'],
      'plan_version': 1,
      'revision': 3 + events.length,
      'queue_state': 'running',
      'source_current': true,
      'counts': {
        'attempts': 1,
        'accepted': accepted ? 1 : 0,
        'uncertain': accepted ? 0 : 1,
        'sent': sent != null && !conflict ? 1 : 0,
        'delivered': !conflict && (delivered != null || read != null) ? 1 : 0,
        'read': !conflict && read != null ? 1 : 0,
        'failed': !conflict && failed != null ? 1 : 0,
        'conflict': conflict ? 1 : 0,
        'quarantined': events
            .where(
              (e) => ![
                'matched',
                'duplicate_event',
                'no_event',
              ].contains(e['outcome']),
            )
            .length,
        'duplicates': events
            .where((e) => e['outcome'] == 'duplicate_event')
            .length,
      },
      'attempts': [
        {
          'seq': 1,
          'attempt': 1,
          'actor': 1,
          'correlation': 'qa-${'3' * 32}',
          'message_id': 'qa-msg-${'4' * 32}',
          'created_at': '2026-12-29T18:00:00.000Z',
          'accepted': accepted,
          'task_state': accepted ? 'confirmed' : 'uncertain',
          'consent': true,
          'status': conflict
              ? 'conflict'
              : read != null
              ? 'read'
              : delivered != null
              ? 'delivered'
              : failed != null
              ? 'failed'
              : sent != null
              ? 'sent'
              : 'uncertain',
          'sent_at': sent,
          'delivered_at': delivered,
          'read_at': read,
          'failed_at': failed,
          'delivery_implied': !conflict && read != null && delivered == null,
          'conflict': conflict,
          'delivered': !conflict && (read != null || delivered != null),
          'read': !conflict && read != null,
          'failed': !conflict && failed != null,
        },
      ],
      'events': List.of(events),
    };
  }

  @override
  Future<SandboxStatusReport> sandboxStatus(
    Session s,
    String b,
    SandboxRun r,
  ) async => SandboxStatusReport(proof(), r);
  @override
  Future<SandboxStatusReport> sandboxStatusCommand(
    Session s,
    String b,
    SandboxRun r,
    JsonMap c,
  ) async {
    expect(b, 'brand-a');
    expect(c['revision'], 3 + events.length);
    calls++;
    final kind = str(c['status']),
        variant = str(c['scenario']),
        duplicate = events.any(
          (e) => e['status'] == kind && e['outcome'] == 'matched',
        );
    final outcome = variant == 'silence'
        ? 'no_event'
        : variant != 'valid'
        ? 'scope_mismatch'
        : duplicate
        ? 'duplicate_event'
        : 'matched';
    final second = {'sent': 1, 'delivered': 2, 'read': 3, 'failed': 4}[kind]!;
    events.add({
      'seq': 1,
      'attempt': 1,
      'run_revision': 4 + events.length,
      'event_id': outcome == 'no_event'
          ? null
          : 'qa-evt-${second.toString() * 32}',
      'status': kind,
      'scenario': variant,
      'outcome': outcome,
      'occurred_at': outcome == 'no_event'
          ? null
          : '2026-12-29T18:00:0$second.000Z',
      'received_at': '2026-12-29T18:01:00.000Z',
    });
    if (lost) {
      lost = false;
      throw const ApiFailure('Resposta perdida');
    }
    return SandboxStatusReport(proof(), r);
  }
}

void main() {
  test(
    'report rejects manufactured delivery timestamp, wrong scope, duplicate counters',
    () {
      final api = StatusApi(), raw = api.proof();
      expect(SandboxStatusReport(raw, run).counts['uncertain'], 1);
      for (final patch in [
        {'run_id': 'wrong'},
        {'dispatch_enabled': true},
        {
          'counts': {...object(raw['counts']), 'delivered': 1},
        },
        {
          'attempts': [
            {
              ...objects(raw['attempts']).first,
              'delivered_at': '2026-12-29T18:00:02Z',
            },
          ],
        },
      ]) {
        expect(
          () => SandboxStatusReport({...raw, ...patch}, run),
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
    testWidgets('callback recovery and duplicate ${size.width}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = StatusApi();
      await t.pumpWidget(
        MaterialApp(
          home: SandboxStatusDialog(
            api: api,
            session: session,
            brand: 'brand-a',
            run: run,
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label);
        if (f.evaluate().isNotEmpty) {
          await t.ensureVisible(f.first);
          await t.pumpAndSettle();
        }
        if (f.hitTestable().evaluate().isEmpty) {
          final list = find.byType(ListView).first;
          await t.scrollUntilVisible(
            f,
            170,
            scrollable: find
                .descendant(of: list, matching: find.byType(Scrollable))
                .first,
          );
          await t.pumpAndSettle();
        }
        await t.tap(f.hitTestable().first);
        await t.pumpAndSettle();
      }

      api.lost = true;
      await tap('Receber evento QA');
      expect(api.calls, 1);
      expect(find.text('Atualizar antes de continuar'), findsOneWidget);
      await tap('Atualizar antes de continuar');
      expect(api.calls, 1);
      if (size.width < 1000) {
        await tap('Evidências');
      }
      expect(find.text('Lido QA'), findsWidgets);
      expect(
        find.text('Inferida pela leitura · hora desconhecida'),
        findsOneWidget,
      );
      if (size.width < 1000) {
        await tap('Simular retorno');
      }
      await tap('Receber evento QA');
      expect(api.calls, 2);
      if (size.width < 1000) {
        await tap('Evidências');
      }
      expect(find.text('Retorno duplicado ignorado'), findsOneWidget);
      expect(api.proof()['counts']['read'], 1);
      expect(t.takeException(), isNull);
    });
  }
}
