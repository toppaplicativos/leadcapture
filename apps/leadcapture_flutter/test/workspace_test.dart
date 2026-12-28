import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/controller.dart';
import 'package:leadcapture_flutter/src/workspace/components.dart';
import 'package:leadcapture_flutter/src/workspace/navigation.dart';
import 'package:leadcapture_flutter/src/workspace/page.dart';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {
  'id': 'qa',
  'name': 'Organização QA',
});

void main() {
  test(
    'brand-scoped active session, direct skill and followup context',
    () async {
      final api = FakeWorkspace(),
          controller = WorkspaceController(session, api);
      await controller.initialize();
      expect(controller.ready, isTrue);
      expect(controller.brand?.id, 'brand-a');
      expect(api.chatCalls, 0);
      expect(
        await controller.send(
          skill: 'lead.prospect',
          context: {'label': 'Prospectar'},
          label: 'Prospectar',
        ),
        isTrue,
      );
      expect(api.lastRequest?.directSkill, 'lead.prospect');
      expect(controller.conversation?.id, 'new-brand-a');
      expect(
        controller.messages.last.content,
        'Aqui está a resposta de teste.',
      );
      await controller.send(text: 'Fortaleza');
      expect(api.lastRequest?.context['nextSkill'], 'lead.prospect');
      final originalCalls = api.chatCalls;
      await controller.switchBrand((await api.brands(session)).items.last);
      expect(controller.brand?.id, 'brand-b');
      expect(controller.messages, isEmpty);
      expect(api.chatCalls, originalCalls);
      expect(controller.conversation, isNull);
      controller.dispose();
    },
  );
  test('ambiguous POST failure requires refresh; no auto retry', () async {
    final api = FakeWorkspace()..failChat = true;
    final controller = WorkspaceController(session, api);
    await controller.initialize();
    expect(await controller.send(text: 'Teste'), isFalse);
    expect(controller.uncertain, isTrue);
    expect(controller.ready, isFalse);
    expect(api.chatCalls, 1);
    await controller.send(text: 'Teste');
    expect(api.chatCalls, 1);
    api.failChat = false;
    await controller.reload();
    expect(controller.ready, isTrue);
    expect(api.chatCalls, 1);
    controller.dispose();
  });
  test('plan gate prevents chat and session creation', () async {
    final api = FakeWorkspace()..deny = true;
    final c = WorkspaceController(session, api);
    await c.initialize();
    expect(c.ready, isFalse);
    expect(await c.send(text: 'Teste'), isFalse);
    await c.newConversation();
    expect(api.chatCalls, 0);
    expect(api.calls.where((x) => x.startsWith('new:')), isEmpty);
    c.dispose();
  });
  test(
    'HTTP preserves contract and scoped headers; no follow redirect',
    () async {
      final api = HttpWorkspaceBackend(
        client: MockClient((request) async {
          expect(request.headers['Authorization'], 'Bearer fixture-token');
          expect(request.headers['x-brand-id'], 'brand-a');
          expect(request.followRedirects, isFalse);
          expect(request.url.path, '/api/admin-agent/chat');
          final body = jsonDecode(request.body);
          expect(body['currentPath'], '/assistente');
          expect(body['sessionId'], 's1');
          expect(body['directSkill'], 'lead.prospect');
          expect(body['skillContext']['label'], 'Prospectar');
          return http.Response(
            jsonEncode({
              'success': true,
              'sessionId': 's1',
              'turn': {
                'message': 'OK',
                'components': [
                  {
                    'id': 'f1',
                    'type': 'form',
                    'props': {'title': 'Busca'},
                  },
                ],
                'nextSkill': 'lead.prospect',
                'context': {'city': 'Fortaleza'},
              },
            }),
            200,
          );
        }),
      );
      final reply = await api.chat(
        session,
        'brand-a',
        const AgentRequest(
          sessionId: 's1',
          directSkill: 'lead.prospect',
          context: {'label': 'Prospectar'},
        ),
      );
      expect(reply.turn.components.first.type, 'form');
      expect(reply.turn.pending['city'], 'Fortaleza');
      expect(reply.turn.pending['nextSkill'], 'lead.prospect');
    },
  );
  test('navigation refuses external URLs or credential parameters', () {
    expect(legacyPath('https://evil.invalid/foo'), isNull);
    expect(legacyPath('/clientes?token=bad'), isNull);
    expect(legacyPath('//evil.invalid'), isNull);
    expect(legacyPath('/clientes'), '/clientes');
  });

  testWidgets('form and options send explicit component event only', (
    tester,
  ) async {
    final events = <JsonMap>[];
    final turn = AgentTurn(
      message: 'Escolha',
      components: const [
        AgentComponent('f1', 'form', {
          'title': 'Busca',
          'nextSkill': 'lead.prospect',
          'submitLabel': 'Buscar',
          'fields': [
            {'name': 'city', 'label': 'Cidade'},
          ],
        }),
        AgentComponent('o1', 'option_picker', {
          'title': 'Canal',
          'nextSkill': 'messages.inbox',
          'options': [
            {'id': 'whatsapp', 'label': 'WhatsApp'},
          ],
        }),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: leadTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: AgentComponents(
              turn: turn,
              enabled: true,
              onEvent: (e, ctx, label) => events.add({...e, 'context': ctx}),
              onPath: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(events, isEmpty);
    await tester.enterText(find.byType(TextFormField), 'Fortaleza');
    await tester.pump();
    await tester.tap(find.text('Buscar'));
    await tester.pumpAndSettle();
    expect(events.single['action'], 'submit_form');
    expect(events.single['payload'], {'city': 'Fortaleza'});
    expect(events.single['context'], {'nextSkill': 'lead.prospect'});
    await tester.tap(find.text('WhatsApp'));
    await tester.pumpAndSettle();
    expect(events.last['action'], 'select_option');
    expect(events.last['payload'], {
      'optionId': 'whatsapp',
      'label': 'WhatsApp',
    });
  });
  testWidgets(
    'confirmation is never automatically dispatched and historical card is inert',
    (tester) async {
      final events = <JsonMap>[];
      final turn = AgentTurn(
        message: 'Revisar',
        components: const [
          AgentComponent('c1', 'confirmation', {
            'title': 'Revisão',
            'description': 'Ação fictícia de QA',
            'action': 'fixture_action',
            'confirmLabel': 'Confirmar',
            'actionPayload': {'id': 'qa'},
          }),
        ],
      );
      Widget page(bool enabled) => MaterialApp(
        theme: leadTheme(),
        home: Scaffold(
          body: AgentComponents(
            turn: turn,
            enabled: enabled,
            onEvent: (e, ctx, label) => events.add(e),
            onPath: (_) {},
          ),
        ),
      );
      await tester.pumpWidget(page(false));
      await tester.pumpAndSettle();
      expect(events, isEmpty);
      expect(find.text('Confirmar'), findsNothing);
      await tester.pumpWidget(page(true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();
      expect(events, isEmpty);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(events, isEmpty);
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar').last);
      await tester.pumpAndSettle();
      expect(events.single['action'], 'fixture_action');
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('workspace greeting and real chat layout ${size.width}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = FakeWorkspace();
      await tester.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: WorkspacePage(
            session: session,
            backend: backend,
            onLogout: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('O que vamos fazer hoje?'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.widgetWithText(TextField, 'O que você precisa?'),
        'Resumo QA',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Enviar mensagem'));
      await tester.pumpAndSettle();
      expect(backend.chatCalls, 1);
      expect(find.text('Aqui está a resposta de teste.'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
