import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/api.dart';
import 'package:leadcapture_flutter/src/affiliate_portal_attendance/page.dart';

class FakeAttendance implements AffiliatePortalApi {
  bool fail = false, failSave = false, partial = false;
  final calls = <String>[];
  final sent = <Map<String, dynamic>>[];
  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) async {
    calls.add(path);
    if (fail) throw StateError('offline');
    return {
      'success': true,
      'checked_at': '2026-12-31T09:00:00Z',
      'sections': {'campaigns': !partial, 'tasks': true, 'products': true},
      'assistant': {
        'affiliate_enabled': true,
        'organization_enabled': false,
        'effective_configured': false,
      },
      'tasks': [
        {
          'id': 'task-a',
          'task_type': 'followup_2',
          'contact_channel': 'whatsapp',
          'due_at': '2026-12-30T13:00:00Z',
          'status': 'pending',
        },
        {
          'id': 'task-b',
          'task_type': 'first_contact',
          'contact_channel': 'email',
          'due_at': '2027-01-02T10:00:00Z',
          'status': 'pending',
        },
        {
          'id': 'task-d',
          'task_type': 'post_sale',
          'contact_channel': 'phone',
          'due_at': '2026-12-29T10:00:00Z',
          'completed_at': '2026-12-30T12:00:00Z',
          'status': 'done',
        },
      ],
      'products': [
        {
          'id': 'p1',
          'name': 'Kit essencial QA',
          'category': 'Cuidados',
          'price': 109.90,
          'promo_price': 89.90,
          'unit': 'un',
        },
        {
          'id': 'p2',
          'name': 'Coleção premium QA',
          'category': 'Kits',
          'price': 129.90,
          'unit': 'un',
        },
      ],
      'connections': {
        'total': 3,
        'registered_connected': 2,
        'runtime_verified': false,
      },
      'conversations': {'total': 12, 'autonomous': 4, 'waiting': 3},
      'campaigns': partial ? null : {'active': 2},
      'distribution': {
        'status': 'available',
        'membership_status': 'active',
        'terms_accepted': true,
        'training_complete': false,
        'whatsapp_status': 'registered',
        'updated_at': '2026-12-31T09:00:00Z',
      },
      'activity': {
        'total': 18,
        'sent_today': 6,
        'pending': 3,
        'engaged': 4,
        'converted': 2,
        'items': [
          {
            'id': 'a1',
            'assignment_status': 'active',
            'initial_message_status': 'sent',
            'initial_message_at': '2026-12-31T08:00:00Z',
          },
          {
            'id': 'a2',
            'assignment_status': 'assigned',
            'initial_message_status': 'pending',
            'assigned_at': '2026-12-31T07:30:00Z',
          },
          {
            'id': 'a3',
            'assignment_status': 'active',
            'initial_message_status': 'failed',
            'assigned_at': '2026-12-31T07:00:00Z',
          },
        ],
      },
      'execution_enabled': false,
    };
  }

  @override
  Future<Map<String, dynamic>> saveDraft(
    String kind,
    Map<String, dynamic> payload, {
    required String operationId,
    String? revision,
  }) async {
    sent.add({
      'kind': kind,
      'payload': Map.of(payload),
      'operation': operationId,
    });
    if (failSave) throw StateError('lost response');
    return {'success': true};
  }
}

final _capture = GlobalKey();
Widget app(
  FakeAttendance api,
  String route, {
  String? focus,
  void Function(String)? navigate,
}) => MaterialApp(
  theme: ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF5D3AC3)),
    useMaterial3: true,
    fontFamily: 'Inter',
    scaffoldBackgroundColor: const Color(0xFFF7F8FC),
  ),
  home: Scaffold(
    body: RepaintBoundary(
      key: _capture,
      child: ColoredBox(
        color: const Color(0xFFF7F8FC),
        child: AffiliateAttendancePage(
          api: api,
          route: route,
          navigate: navigate ?? (_) {},
          focus: focus,
        ),
      ),
    ),
  ),
);
Future<void> snap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_AFFILIATE_ATTENDANCE_CAPTURE_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    final image =
        await (_capture.currentContext!.findRenderObject()
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> size(WidgetTester t, double w, double h) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(w, h);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    final path = Platform.environment['LC_MATERIAL_ICONS'];
    if (path != null && File(path).existsSync()) {
      final font = FontLoader('MaterialIcons')
        ..addFont(
          Future.value(ByteData.sublistView(await File(path).readAsBytes())),
        );
      await font.load();
    }
    final inter = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
    await inter.load();
  });
  for (final spec in [
    (390.0, 844.0, 'mobile'),
    (820.0, 1180.0, 'tablet'),
    (1440.0, 900.0, 'desktop'),
  ]) {
    for (final route in ['atendimento', 'ao-vivo']) {
      testWidgets('${spec.$3} $route renders and navigates', (t) async {
        await size(t, spec.$1, spec.$2);
        final api = FakeAttendance();
        final paths = <String>[];
        await t.pumpWidget(app(api, route, navigate: paths.add));
        await t.pumpAndSettle();
        expect(
          find.text(
            route == 'atendimento' ? 'Copiloto comercial' : 'Central ao vivo',
          ),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
        expect(api.calls, ['/attendance-native/snapshot']);
        await snap(t, '${spec.$3}-$route');
        if (route == 'atendimento') {
          await tap(t, find.text('Preparar resposta'));
          expect(find.text('Sugestão por modelo local'), findsOneWidget);
          await snap(t, '${spec.$3}-atendimento-preview');
          await t.ensureVisible(find.text('Central de tarefas'));
          await t.pumpAndSettle();
          await snap(t, '${spec.$3}-atendimento-tarefas');
          await tap(t, find.text('Próximas'));
          expect(find.text('Primeiro contato'), findsOneWidget);
          await tap(t, find.text('Concluídas'));
          expect(find.text('Pós-venda'), findsOneWidget);
        } else {
          await t.ensureVisible(find.text('Atividade de distribuição'));
          await t.pumpAndSettle();
          await snap(t, '${spec.$3}-ao-vivo-atividade');
          await tap(t, find.text('Falhas'));
          expect(find.textContaining('Falha registrada'), findsOneWidget);
          expect(find.textContaining('Envio registrado'), findsNothing);
        }
        await tap(t, find.text('Mensagens'));
        expect(paths, ['mensagens']);
        expect(t.takeException(), isNull);
      });
    }
  }
  testWidgets(
    'private context excluded and response loss retries same operation',
    (t) async {
      await size(t, 1440, 1000);
      final api = FakeAttendance()..failSave = true;
      await t.pumpWidget(app(api, 'atendimento'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'PRIVATE_TEXT 999999999');
      await tap(t, find.text('Kit essencial QA'));
      await tap(t, find.text('Retorno 2'));
      await tap(t, find.text('Preparar resposta'));
      await tap(t, find.text('Salvar parâmetros'));
      expect(api.sent.length, 1);
      expect(api.sent.first['payload'], {
        'intent': 'followup',
        'tone': 'warm',
        'product_id': 'p1',
        'task_id': 'task-a',
      });
      expect(api.sent.toString(), isNot(contains('PRIVATE_TEXT')));
      api.failSave = false;
      await tap(t, find.text('Salvar parâmetros'));
      expect(api.sent.length, 2);
      expect(api.sent.first['operation'], api.sent.last['operation']);
      expect(
        find.text('Rascunho privado registrado. Nada enviado ou ativado.'),
        findsOneWidget,
      );
    },
  );
  testWidgets('automation preference saves only boolean, not execution', (
    t,
  ) async {
    final api = FakeAttendance();
    await t.pumpWidget(app(api, 'ao-vivo'));
    await t.pumpAndSettle();
    await tap(t, find.byType(Switch));
    await tap(t, find.text('Salvar preferência'));
    expect(api.sent.single['payload'], {'enabled': false});
    expect(api.sent.single['kind'], 'attendance_automation');
    expect(
      find.text('Rascunho privado registrado. Nada enviado ou ativado.'),
      findsOneWidget,
    );
  });
  testWidgets('offline hides prior status and retry recovers unknown modules', (
    t,
  ) async {
    final api = FakeAttendance()..fail = true;
    await t.pumpWidget(app(api, 'ao-vivo'));
    await t.pumpAndSettle();
    expect(find.text('Não foi possível atualizar'), findsOneWidget);
    expect(find.text('Salvar preferência'), findsNothing);
    api.fail = false;
    api.partial = true;
    await tap(t, find.text('Tentar novamente'));
    expect(
      find.textContaining('Alguns módulos estão indisponíveis'),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });
}
