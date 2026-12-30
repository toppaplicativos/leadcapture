import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/operations/worker.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'campaigns_test.dart' show session;

const brand = 'brand-a',
    run = '11111111111111111111111111111111',
    id = '22222222222222222222222222222222';
JsonMap data(
  String desired,
  String observed,
  int revision, {
  bool enabled = true,
  int pulses = 0,
}) => {
  'success': true,
  'brand_id': brand,
  'available': true,
  'enabled': true,
  'synthetic': true,
  'dispatch_enabled': false,
  'runs': [
    {'id': run, 'title': 'Campanha QA', 'plan_version': 1, 'revision': 7},
  ],
  'jobs': [
    {
      'id': id,
      'run_id': run,
      'run_revision': 7,
      'plan_version': 1,
      'title': 'Campanha QA',
      'state': 'queued',
      'claims': 0,
      'reason': 'queued',
    },
  ],
  'supervision': {
    'enabled': enabled,
    'desired': desired,
    'observed': observed,
    'revision': revision,
    'epoch': revision - 1,
    'pulses': pulses,
    'heartbeat_at': observed == 'online' ? '2027-01-01T12:00:00Z' : null,
    'last_pulse_at': null,
    'last_result': null,
  },
};

class FakeSupervisor implements WorkerBackend {
  JsonMap value = data('stopped', 'stopped', 1);
  final calls = <({String action, JsonMap body})>[];
  @override
  Future<WorkerReport> request(
    Session s,
    String brand,
    String action,
    JsonMap body,
  ) async {
    calls.add((action: action, body: Map.of(body)));
    if (action == 'worker-supervisor-control') {
      final state = body['action'] == 'pause'
          ? 'paused'
          : body['action'] == 'stop'
          ? 'stopped'
          : 'running';
      value = data(
        state,
        state == 'running' ? 'waiting' : state,
        (body['revision'] as int) + 1,
      );
    }
    return WorkerReport(value, brand);
  }
}

void main() {
  test(
    'supervision rejects false online, missing heartbeat, foreign brand and live dispatch',
    () {
      expect(
        WorkerReport(
          data('running', 'waiting', 2),
          brand,
        ).supervision!.observed,
        'waiting',
      );
      expect(
        () => WorkerReport(data('paused', 'online', 2), brand),
        throwsA(isA<ApiFailure>()),
      );
      expect(
        () => WorkerReport({
          ...data('stopped', 'stopped', 1),
          'dispatch_enabled': true,
        }, brand),
        throwsA(isA<ApiFailure>()),
      );
      expect(
        () => WorkerReport(data('stopped', 'stopped', 1), 'foreign'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'start distinct from observed, read-only heartbeat, pause/resume/stop ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = FakeSupervisor();
        await t.pumpWidget(
          MaterialApp(
            home: WorkerDialog(api: api, session: session, brand: brand),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Iniciar contínuo QA'));
        await t.pumpAndSettle();
        await t.tap(find.text('Confirmar QA'));
        await t.pumpAndSettle();
        expect(find.text('Aguardando processo'), findsOneWidget);
        api.value = data('running', 'online', 2, pulses: 5);
        await t.pump(const Duration(seconds: 4));
        await t.pumpAndSettle();
        expect(find.text('Processo ativo'), findsOneWidget);
        expect(api.calls.where((x) => x.action == 'worker-pulse'), isEmpty);
        await t.tap(find.text('Pausar contínuo'));
        await t.pumpAndSettle();
        await t.tap(find.text('Confirmar QA'));
        await t.pumpAndSettle();
        expect(find.text('Pausado'), findsOneWidget);
        await t.tap(find.text('Retomar contínuo'));
        await t.pumpAndSettle();
        await t.tap(find.text('Confirmar QA'));
        await t.pumpAndSettle();
        await t.tap(find.text('Parar contínuo'));
        await t.pumpAndSettle();
        await t.tap(find.text('Confirmar QA'));
        await t.pumpAndSettle();
        expect(find.text('Parado'), findsOneWidget);
        expect(
          api.calls
              .where((x) => x.action == 'worker-supervisor-control')
              .map((x) => x.body['action'])
              .toList(),
          ['start', 'pause', 'resume', 'stop'],
        );
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
