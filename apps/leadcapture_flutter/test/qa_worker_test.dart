import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/operations/worker.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'campaigns_test.dart' show session;

const brand = 'brand-a',
    run = '11111111111111111111111111111111',
    id = '22222222222222222222222222222222';
JsonMap report({String? state}) => {
  'success': true,
  'brand_id': brand,
  'available': true,
  'enabled': true,
  'synthetic': true,
  'dispatch_enabled': false,
  'runs': state == null
      ? [
          {'id': run, 'title': 'Campanha QA', 'plan_version': 1, 'revision': 7},
        ]
      : [],
  'jobs': state == null
      ? []
      : [
          {
            'id': id,
            'run_id': run,
            'run_revision': 7,
            'plan_version': 1,
            'title': 'Campanha QA',
            'state': state,
            'claims': state == 'queued' ? 0 : 1,
            'reason': state == 'queued'
                ? 'queued'
                : state == 'completed'
                ? 'receipt_confirmed'
                : 'uncertain',
          },
        ],
};

class FakeWorker implements WorkerBackend {
  JsonMap data = report();
  List<({String action, JsonMap body})> calls = [];
  bool lose = false;
  @override
  Future<WorkerReport> request(
    Session s,
    String brand,
    String act,
    JsonMap b,
  ) async {
    calls.add((action: act, body: Map.of(b)));
    if (act == 'worker-enqueue') data = report(state: 'queued');
    if (act == 'worker-pulse') {
      data = report(state: 'completed');
      if (lose) {
        lose = false;
        throw const ApiFailure('Resposta interrompida');
      }
    }
    return WorkerReport(data, brand);
  }
}

void main() {
  test('contract rejects cross-brand and false live state', () {
    expect(WorkerReport(report(state: 'queued'), brand).active, 1);
    expect(
      () => WorkerReport({...report(), 'dispatch_enabled': true}, brand),
      throwsA(isA<ApiFailure>()),
    );
    expect(() => WorkerReport(report(), 'foreign'), throwsA(isA<ApiFailure>()));
    expect(
      () => WorkerReport(report(state: 'sending'), brand),
      throwsA(isA<ApiFailure>()),
    );
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('enqueue and execute controlled task ${size.width}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeWorker();
      await t.pumpWidget(
        MaterialApp(
          home: WorkerDialog(api: api, session: session, brand: brand),
        ),
      );
      await t.pumpAndSettle();
      final add = find.text('Adicionar etapa QA');
      if (size.width < 600) {
        await t.scrollUntilVisible(
          add,
          140,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await Scrollable.ensureVisible(t.element(add), alignment: .5);
      await t.pumpAndSettle();
      await t.tap(add);
      await t.pumpAndSettle();
      await t.tap(find.text('Confirmar QA'));
      await t.pumpAndSettle();
      expect(api.calls.last.body['revision'], 7);
      final pulse = find.text('Executar lote QA');
      if (size.width < 600) {
        await t.scrollUntilVisible(
          pulse,
          140,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await Scrollable.ensureVisible(t.element(pulse), alignment: .5);
      await t.pumpAndSettle();
      await t.tap(pulse);
      await t.pumpAndSettle();
      await t.tap(find.text('Confirmar QA'));
      await t.pumpAndSettle();
      expect(api.calls.last.action, 'worker-pulse');
      final receipt = find.text('Recibo persistido e reconciliado');
      if (size.width < 600) {
        await t.scrollUntilVisible(
          receipt,
          150,
          scrollable: find.byType(Scrollable).first,
        );
      }
      expect(receipt, findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'lost pulse response requires reading state; no automatic new pulse',
    (t) async {
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeWorker()
        ..data = report(state: 'queued')
        ..lose = true;
      await t.pumpWidget(
        MaterialApp(
          home: WorkerDialog(api: api, session: session, brand: brand),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Executar lote QA'));
      await t.pumpAndSettle();
      await t.tap(find.text('Confirmar QA'));
      await t.pumpAndSettle();
      expect(find.text('Resposta interrompida'), findsOneWidget);
      expect(find.text('Consultar mesma operação'), findsNothing);
      await t.tap(find.text('Conferir estado atual'));
      await t.pumpAndSettle();
      expect(api.calls.where((x) => x.action == 'worker-pulse').length, 1);
      expect(find.text('Recibo persistido e reconciliado'), findsOneWidget);
    },
  );
}
