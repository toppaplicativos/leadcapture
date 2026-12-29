import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/operations/quota.dart';
import 'package:leadcapture_flutter/src/operations/readiness.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'campaigns_test.dart' show session;
import 'operational_readiness_test.dart' show fixture;

const brand = 'brand-a',
    id = '11111111111111111111111111111111',
    op = '22222222222222222222222222222222';
JsonMap budget({int held = 0, int consumed = 2, int uncertain = 0}) => {
  'synthetic': true,
  'enabled': true,
  'period': '2026-12',
  'timezone': 'America/Fortaleza',
  'capacity': 3,
  'available': 3 - held - consumed - uncertain,
  'held': held,
  'uncertain': uncertain,
  'consumed': consumed,
  'released': 0,
  'campaign': 2,
  'automation': held + consumed + uncertain - 2,
  'prior_pending': 1,
};
JsonMap report({int held = 0, int consumed = 2, int uncertain = 0}) => {
  'success': true,
  'brand_id': brand,
  'synthetic': true,
  'dispatch_enabled': false,
  'budget': budget(held: held, consumed: consumed, uncertain: uncertain),
  'automation_enabled': true,
  'drafts': [
    {'id': id, 'version': 1, 'seq': 1, 'title': 'Retorno de orçamento'},
  ],
  'reservations': ifRows(held, consumed, uncertain),
};
List<JsonMap> ifRows(int held, int consumed, int uncertain) =>
    held + consumed + uncertain <= 2
    ? []
    : [
        {
          'operation_id': op,
          'source_id': id,
          'source_version': 1,
          'seq': 1,
          'period': '2026-12',
          'state': held == 1
              ? 'held'
              : uncertain == 1
              ? 'uncertain'
              : 'consumed',
          'receipt': consumed == 3 ? 'qa-123' : null,
        },
      ];

class FakeQuota implements QuotaBackend {
  JsonMap data = report();
  List<JsonMap> calls = [];
  bool fail = false;
  @override
  Future<QuotaReport> read(Session s, String b) async => QuotaReport(data, b);
  @override
  Future<QuotaReport> command(Session s, String b, JsonMap body) async {
    calls.add(Map.of(body));
    data = body['action'] == 'reserve' ? report(held: 1) : report(consumed: 3);
    if (fail) {
      fail = false;
      throw const ApiFailure('Resposta interrompida');
    }
    return QuotaReport(data, b);
  }
}

void main() {
  test(
    'shared budget remains QA-only; reject inconsistent, cross-brand or live response',
    () {
      final r = ReadinessReport({...fixture(), 'qa_budget': budget()}, brand);
      expect(r.qaBudget!.available, 1);
      expect(
        () => QaBudget({...budget(), 'available': 3}),
        throwsA(isA<ApiFailure>()),
      );
      expect(
        () => QuotaReport({...report(), 'dispatch_enabled': true}, brand),
        throwsA(isA<ApiFailure>()),
      );
      expect(() => QuotaReport(report(), 'other'), throwsA(isA<ApiFailure>()));
      expect(
        () => ReadinessReport({
          ...fixture(),
          'qa_budget': budget(),
          'pilot_ready': true,
        }, brand),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('manual reservation and receipt at ${size.width}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = FakeQuota();
      await tester.pumpWidget(
        MaterialApp(
          home: QuotaDialog(api: api, session: session, brand: brand),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 de 3 disponíveis'), findsOneWidget);
      final reserve = find.text('Reservar tentativa QA');
      if (size.width < 600) {
        await tester.scrollUntilVisible(
          reserve,
          180,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await Scrollable.ensureVisible(tester.element(reserve), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(reserve);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar QA'));
      await tester.pumpAndSettle();
      expect(api.calls.single['action'], 'reserve');
      expect(api.calls.single['version'], 1);
      if (size.width >= 600) {
        expect(find.text('0 de 3 disponíveis'), findsOneWidget);
      }
      final accept = find.widgetWithText(OutlinedButton, 'Aceite QA');
      if (size.width < 600) {
        await tester.scrollUntilVisible(
          accept,
          140,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await Scrollable.ensureVisible(tester.element(accept), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(accept);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar QA'));
      await tester.pumpAndSettle();
      expect(api.calls.last['action'], 'accept');
      if (size.width < 600) {
        await tester.scrollUntilVisible(
          find.text('Recibo qa-123'),
          140,
          scrollable: find.byType(Scrollable).first,
        );
      }
      expect(find.text('Recibo qa-123'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'interrupted response repeats exact operation, never another reservation',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = FakeQuota()..fail = true;
      await tester.pumpWidget(
        MaterialApp(
          home: QuotaDialog(api: api, session: session, brand: brand),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reservar tentativa QA'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar QA'));
      await tester.pumpAndSettle();
      expect(find.text('Resposta interrompida'), findsOneWidget);
      await tester.tap(find.text('Consultar mesma operação'));
      await tester.pumpAndSettle();
      expect(api.calls.length, 2);
      expect(api.calls.first, api.calls.last);
    },
  );
}
