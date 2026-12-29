import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/automations/draft_api.dart';
import 'package:leadcapture_flutter/src/automations/laboratory.dart';
import 'automation_drafts_test.dart' show validDraft, session;

JsonMap proof(RuleDraft rule, JsonMap input) {
  final start = DateTime.parse(input['start_at']);
  return {
    'mode': 'synthetic_sequence_lab',
    'execution_enabled': false,
    'id': rule.id,
    'version': rule.version,
    'scenario': input['scenario'],
    'start_at': input['start_at'],
    'end_at': start.add(Duration(hours: input['hours'])).toIso8601String(),
    'timezone': 'America/Fortaleza',
    'occurrence_count': 0,
    'truncated': false,
    'counts': {
      'triggers': 1,
      'admitted': 1,
      'excluded': 0,
      'review': 1,
      'blocked': 0,
      'pending': 0,
      'duplicates': 0,
    },
    'rows': [
      {
        'at': input['start_at'],
        'actor': 'QA-1',
        'event': 'evento-1',
        'kind': 'trigger',
        'outcome': 'admitted',
      },
      {
        'at': input['start_at'],
        'actor': 'QA-1',
        'event': 'evento-1',
        'kind': 'step',
        'outcome': 'review_required',
        'step': 1,
        'action': rule.steps.first['type'],
        'target': rule.steps.first['target'],
      },
    ],
  };
}

class LabApi implements AutomationLabBackend {
  int calls = 0;
  bool fail = false;
  @override
  Future<RuleLabReport> laboratory(
    Session s,
    String brand,
    RuleDraft rule,
    JsonMap input,
  ) async {
    expect(s.token, session.token);
    expect(brand, 'brand-a');
    expect(rule.version, 1);
    calls++;
    if (fail) throw const ApiFailure('Simulação indisponível');
    return RuleLabReport(proof(rule, input), rule, input);
  }
}

void main() {
  test('report is pinned to revision and validates metrics and rows', () {
    final rule = validDraft().atVersion(1);
    final input = {
      'scenario': 'single',
      'start_at': '2027-01-05T23:00:00.000Z',
      'hours': 6,
    };
    final result = proof(rule, input);
    expect(RuleLabReport(result, rule, input).counts['review'], 1);
    for (final patch in [
      {'execution_enabled': true},
      {'version': 2},
      {'id': 'wrong'},
      {
        'counts': {...object(result['counts']), 'review': 2},
      },
      {'end_at': '2027-01-06T05:45:00.000Z'},
      {
        'rows': [
          ...objects(result['rows']),
          {'actor': 'phone', 'kind': 'trigger'},
        ],
      },
    ]) {
      expect(
        () => RuleLabReport({...result, ...patch}, rule, input),
        throwsA(isA<ApiFailure>()),
      );
    }
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('laboratory replay and exception filter ${size.width}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final rule = validDraft().atVersion(1), api = LabApi();
      await tester.pumpWidget(
        MaterialApp(
          home: AutomationLaboratory(
            session: session,
            brand: 'brand-a',
            rule: rule,
            api: api,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Reproduzir cenário'));
      await tester.tap(find.text('Reproduzir cenário'));
      await tester.pumpAndSettle();
      expect(api.calls, 1);
      expect(find.text('Resultado do laboratório'), findsOneWidget);
      await tester.ensureVisible(find.text('Só exceções'));
      await tester.tap(find.text('Só exceções'));
      await tester.pumpAndSettle();
      expect(
        find.text('Nenhum evento neste intervalo ou filtro.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
