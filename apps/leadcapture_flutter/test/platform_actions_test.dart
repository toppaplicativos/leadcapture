import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/notifications/page.dart';
import 'package:leadcapture_flutter/src/platform_actions/api.dart';
import 'package:leadcapture_flutter/src/platform_actions/controller.dart';
import 'package:leadcapture_flutter/src/orders/operations.dart'
    show OrderOperationMarker;
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'notifications_test.dart' as notices;
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});
JsonMap task(
  String id,
  String title, {
  String status = 'open',
  String priority = 'high',
  bool evidence = false,
  String route = '/mensagens',
}) => {
  'id': id,
  'title': title,
  'description': 'Conferir a tarefa antes de registrar o estado.',
  'status': status,
  'priority': priority,
  'action_type': 'reply_lead',
  'created_at': '2026-12-29T08:00:00.000000Z',
  'due_at': '2026-12-29T08:10:00.000000Z',
  'completed_at': status == 'completed' ? '2026-12-29T08:20:00.000000Z' : null,
  'overdue': status == 'open',
  'requires_confirmation': true,
  'requires_evidence': evidence,
  'revision': 'a' * 64,
  'actions': status == 'completed'
      ? []
      : [
          if (status != 'in_progress') 'in_progress',
          if (status != 'waiting') 'waiting',
          if (!evidence) ...['completed', 'cancelled'],
        ],
  'completion_note': null,
  'route': route,
};

class Marker implements OrderOperationMarker {
  String? value;
  bool fail = false;
  @override
  Future<String?> read(Session s, String b) async => value;
  @override
  Future<void> put(Session s, String b, String op) async {
    if (fail) throw StateError('blocked');
    value = op;
  }

  @override
  Future<void> clear(Session s, String b) async {
    value = null;
  }
}

class Api implements PlatformActionsBackend {
  List<JsonMap> items = [
    task('a1', 'Responder cliente'),
    task('a2', 'Revisar evidência', priority: 'critical', evidence: true),
    task('a3', 'Conferir estoque', status: 'in_progress', route: '/estoque'),
  ];
  final receipts = <String, JsonMap>{};
  int writes = 0;
  bool lost = false, enabled = true;
  @override
  Future<TaskSnapshot> list(
    Session s,
    String brand, {
    required String filter,
    required String search,
    required int offset,
  }) async {
    expect(brand, 'brand-a');
    final open = items
        .where((x) => !['completed', 'cancelled'].contains(x['status']))
        .toList();
    final rows = items
        .where(
          (x) =>
              (filter == 'closed'
                  ? ['completed', 'cancelled'].contains(x['status'])
                  : filter == 'all'
                  ? true
                  : open.contains(x)) &&
              (filter != 'overdue' || x['overdue'] == true) &&
              (search.isEmpty || str(x['title']).contains(search)),
        )
        .toList();
    return TaskSnapshot(
      {
        'filter': filter,
        'offset': offset,
        'items': rows,
        'counts': {
          'open': open.length,
          'overdue': open.where((x) => x['overdue'] == true).length,
          'closed': items.length - open.length,
        },
        'mutation_enabled': enabled,
        'more': false,
      },
      filter,
      offset,
    );
  }

  @override
  Future<TaskReceipt> transition(
    Session s,
    String brand,
    PlatformTask t,
    String target,
    String note,
    String operation,
  ) async {
    expect(brand, 'brand-a');
    expect(t.actions.contains(target), true);
    writes++;
    final row = items.firstWhere((x) => x['id'] == t.id);
    row['status'] = target;
    row['overdue'] = false;
    row['revision'] = 'b' * 64;
    row['completion_note'] = note.isEmpty ? null : note;
    row['actions'] = target == 'completed' || target == 'cancelled'
        ? []
        : [
            if (target != 'in_progress') 'in_progress',
            if (target != 'waiting') 'waiting',
            if (row['requires_evidence'] == false) ...[
              'completed',
              'cancelled',
            ],
          ];
    final reply = {
      'operation_id': operation,
      'state': 'committed',
      'task': Map<String, dynamic>.of(row),
    };
    receipts[operation] = reply;
    if (lost) {
      lost = false;
      throw const ApiFailure('Resposta perdida.');
    }
    return TaskReceipt(reply, operation);
  }

  @override
  Future<TaskReceipt> recover(
    Session s,
    String brand,
    String operation, {
    bool retire = false,
  }) async {
    final row = receipts[operation];
    return TaskReceipt(
      row ??
          {'operation_id': operation, 'state': retire ? 'retired' : 'unknown'},
      operation,
    );
  }
}

Future<void> tap(WidgetTester t, String text) async {
  final f = find.text(text).first;
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  test(
    'lost receipt persists before POST and recovers without duplicate; unknown marker may be retired',
    () async {
      final api = Api()..lost = true,
          marker = Marker(),
          c = TaskController(session, 'brand-a', api, marker);
      await c.initialize();
      c.choose(c.items.first);
      await expectLater(
        c.transition(c.selected!, 'in_progress', ''),
        throwsA(isA<ApiFailure>()),
      );
      expect(marker.value, isNotNull);
      expect(api.writes, 1);
      expect(c.editable, false);
      c.dispose();
      final restored = TaskController(session, 'brand-a', api, marker);
      await restored.initialize();
      expect(restored.items.first.status, 'in_progress');
      expect(marker.value, isNull);
      expect(api.writes, 1);
      restored.dispose();
      marker.value = 'a' * 32;
      final unknown = TaskController(session, 'brand-a', api, marker);
      await unknown.initialize();
      expect(unknown.pending, 'a' * 32);
      await unknown.recover(retire: true);
      expect(marker.value, isNull);
      expect(unknown.pending, isNull);
      expect(api.writes, 1);
      unknown.dispose();
    },
  );
  test(
    'storage failure prevents any mutation and evidence blocks unsafe state',
    () async {
      final api = Api(),
          marker = Marker()..fail = true,
          c = TaskController(session, 'brand-a', api, marker);
      await c.initialize();
      c.choose(c.items.first);
      await expectLater(
        c.transition(c.selected!, 'in_progress', ''),
        throwsA(isA<ApiFailure>()),
      );
      expect(api.writes, 0);
      expect(c.blocked, true);
      expect(
        PlatformTask(
          task('ev', 'Evidência', evidence: true),
        ).actions.contains('completed'),
        false,
      );
      c.dispose();
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'task tab, explicit start, complete and evidence restriction at ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = Api();
        await t.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: NotificationsPage(
              session: session,
              workspace: FakeWorkspace(),
              backend: notices.Api(),
              actionsBackend: api,
              taskMarker: Marker(),
              onLogout: () async {},
            ),
          ),
        );
        await t.pumpAndSettle();
        await tap(t, 'Tarefas');
        expect(find.text('Tarefas da operação'), findsOneWidget);
        await tap(t, 'Responder cliente');
        expect(find.text('Abrir Mensagens'), findsOneWidget);
        await tap(t, 'Iniciar tarefa');
        expect(find.text('Iniciar tarefa?'), findsOneWidget);
        expect(api.writes, 0);
        await tap(t, 'Confirmar status');
        expect(api.writes, 1);
        expect(find.text('Colocar em espera'), findsOneWidget);
        await tap(t, 'Concluir tarefa');
        expect(find.text('Concluir tarefa?'), findsOneWidget);
        await t.enterText(
          find.widgetWithText(TextField, 'Observação (opcional)'),
          'Conferido QA',
        );
        await tap(t, 'Confirmar status');
        expect(api.writes, 2);
        expect(api.items.first['status'], 'completed');
        // Completion moves the item out of open list.
        await tap(t, 'Encerradas');
        await tap(t, 'Responder cliente');
        expect(find.text('Conferido QA'), findsOneWidget);
        if (size.width < 700) await tap(t, 'Voltar às tarefas');
        await tap(t, 'Abertas');
        await tap(t, 'Revisar evidência');
        expect(find.text('Evidência obrigatória'), findsOneWidget);
        expect(find.text('Concluir tarefa'), findsNothing);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  test(
    'HTTP mutation body has scope, explicit confirmation and no arbitrary URL',
    () async {
      final t = PlatformTask(
        task('a1', 'Responder cliente', route: 'https://evil.invalid'),
      );
      expect(t.route, isNull);
      final backend = HttpPlatformActionsBackend(
        origin: 'https://qa.invalid',
        client: MockClient((r) async {
          expect(r.method, 'POST');
          expect(r.url.path, '/api/platform-actions-native/a1/transition');
          expect(r.url.query, isEmpty);
          expect(r.headers['x-brand-id'], 'brand-a');
          final payload = jsonDecode(r.body) as Map;
          expect(payload['confirm'], true);
          expect(payload['revision'], t.revision);
          expect(payload['status'], 'in_progress');
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'brand-a',
              'operation_id': payload['operation_id'],
              'state': 'committed',
              'task': task('a1', 'Responder cliente', status: 'in_progress'),
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final receipt = await backend.transition(
        session,
        'brand-a',
        t,
        'in_progress',
        '',
        'b' * 32,
      );
      expect(receipt.task?.status, 'in_progress');
    },
  );
}
