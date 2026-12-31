import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'package:leadcapture_flutter/src/org_agent_tools/api.dart';
import 'package:leadcapture_flutter/src/org_agent_tools/page.dart';

const session = Session('fixture-token', {
  'id': 'fixture',
  'name': 'Aurora QA',
});

class FakeWorkspace implements WorkspaceBackend {
  @override
  Future<BrandSet> brands(Session s) async => const BrandSet([
    BrandChoice('brand-a', 'Aurora Studio'),
    BrandChoice('brand-b', 'Brisa'),
  ], 'brand-a');
  @override
  Future<WorkspaceAccess> access(Session s, String brand) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {'agent_workspace': true},
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeMenu implements DesktopMenuStore {
  @override
  Future<String?> read() async => 'icons';
  @override
  Future<void> write(String mode) async {}
}

JsonMap profile() => {
  'agent_name': 'Aurora Assistente',
  'tone': 'professional',
  'include_emojis': true,
  'max_length': 500,
  'objective': 'Ajudar clientes a escolher com tranquilidade.',
  'business_context': 'Produtos de cuidado, com informações confirmadas.',
  'communication_rules': 'Sem prometer condições não verificadas.',
  'training_notes': 'Usar somente dados disponíveis.',
  'first_contact_script': 'Olá! Como posso ajudar?',
  'value_proposition': 'Atendimento consultivo',
  'preferred_terms': 'cuidado',
  'forbidden_terms': 'milagre',
  'objections': 'preço => explicar',
};
JsonMap channel() => {
  'enabled': false,
  'max_chars': 100,
  'split_long_replies': true,
  'max_bubbles': 3,
  'sales_mode': 'assist',
  'include_catalog': true,
  'include_kb': true,
  'include_skills': true,
  'persona_override': 'Atendimento Aurora',
  'tone_override': 'Direto e cordial',
  'training_channel': 'Responder apenas sobre catálogo confirmado',
  'first_contact_override': 'Olá!',
  'channel_rules': 'Não enviar sem consentimento',
  'faq_json': 'Entrega => consultar região',
};

class FakeAgentTools implements OrgAgentToolsBackend {
  final List<JsonMap> saved = [];
  int calls = 0;
  @override
  Future<JsonMap> snapshot(Session s, String b) async => {
    'brand_id': b,
    'mode': 'private_draft',
    'execution_enabled': false,
    'profile': profile(),
    'profile_source': 'brand',
    'global_ai': false,
    'channels': {'instagram': channel(), 'whatsapp': channel()},
    'channel_sources': {'instagram': 'brand', 'whatsapp': 'not_configured'},
    'skills_available': true,
    'skills_truncated': false,
    'skills': [
      {
        'id': 'faq-1',
        'is_active': true,
        'doc': {
          'name': 'FAQ Aurora',
          'description': 'Perguntas do catálogo',
          'skill_type': 'info',
          'instructions': 'Consultar antes de responder.',
          'trigger_intents': 'faq',
          'trigger_keywords': 'preço',
          'trigger_examples': 'qual preço',
          'examples': 'preço => consultar',
        },
      },
    ],
    'templates': [
      {
        'id': 'closer-vendas',
        'name': 'Closer de vendas',
        'description': 'Fechamento sem pressão',
        'skill_type': 'flow',
        'base_instructions': 'Confirme produto e condições.',
        'base_keywords': ['comprar', 'fechar'],
        'base_examples': ['quero comprar'],
        'base_qa': [
          {'q': 'posso parcelar', 'a': 'consulte condições'},
        ],
      },
    ],
    'profile_fields': {'defined': 7, 'total': 7},
    'knowledge_status': 'account_scope_unavailable',
    'knowledge': [],
    'drafts': [...saved],
  };
  @override
  Future<JsonMap> save(
    Session s,
    String brand,
    String section,
    int revision,
    JsonMap doc,
  ) async {
    calls++;
    final d = {
      'section': section,
      'revision': revision + 1,
      'receipt': 'a' * 32,
      'document': Map<String, dynamic>.from(doc),
    };
    saved.removeWhere((x) => x['section'] == section);
    saved.add(d);
    return d;
  }
}

final screenshotKey = GlobalKey();
Widget app(String path, FakeAgentTools api) => RepaintBoundary(
  key: screenshotKey,
  child: MaterialApp(
    theme: leadTheme(),
    debugShowCheckedModeBanner: false,
    home: DesktopMenuHost(
      store: FakeMenu(),
      child: OrgAgentToolsPage(
        session: session,
        workspace: FakeWorkspace(),
        toolPath: path,
        onLogout: () async {},
        api: api,
      ),
    ),
  ),
);
Future<void> capture(String name) async {
  final dir = Platform.environment['LC_ORG_CAPTURE_DIR'];
  if (dir == null) return;
  final boundary =
      screenshotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.5);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  await Directory(dir).create(recursive: true);
  await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  image.dispose();
}

Future<void> cap(WidgetTester t, String name) async {
  if (Platform.environment['LC_ORG_CAPTURE_DIR'] != null) {
    await t.runAsync(() => capture(name));
  }
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final path = Platform.environment['LC_MATERIAL_ICONS'];
    if (path != null) {
      final bytes = await File(path).readAsBytes();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'three routes render responsive QA and preserve organization ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = FakeAgentTools();
        for (final p in ['/agente', '/habilidades', '/atendente']) {
          await t.pumpWidget(app(p, api));
          await t.pumpAndSettle();
          expect(find.text('Aurora Studio'), findsOneWidget);
          expect(
            find.text('Homologação • sem cobrança, envio ou ativação'),
            findsWidgets,
          );
          await cap(t, 'org-agent-${p.substring(1)}-${size.width.toInt()}');
          final more = p == '/agente'
              ? ['Configuração', 'Squad', 'Conhecimento']
              : p == '/atendente'
              ? ['Instagram', 'WhatsApp']
              : ['Galeria'];
          for (final name in more) {
            await t.ensureVisible(find.text(name).first);
            await t.pumpAndSettle();
            await t.tap(find.text(name).first);
            await t.pumpAndSettle();
            await cap(
              t,
              'org-agent-${p.substring(1)}-${name.toLowerCase()}-${size.width.toInt()}',
            );
            expect(t.takeException(), isNull);
          }

          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
        }
        expect(api.calls, 0);
      },
    );
  }
  testWidgets(
    'template prefills actual static instructions and saves private draft only',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeAgentTools();
      await t.pumpWidget(app('/habilidades', api));
      await t.pumpAndSettle();
      await t.tap(find.text('Galeria'));
      await t.pumpAndSettle();
      await t.tap(find.text('Closer de vendas'));
      await t.pumpAndSettle();
      expect(find.text('Confirme produto e condições.'), findsOneWidget);
      final f = find.byType(TextFormField).first;
      await t.enterText(f, 'Closer Aurora');
      await t.pumpAndSettle();
      final save = find.byKey(const Key('org-agent-save'));
      await t.ensureVisible(save);
      await t.pumpAndSettle();
      await t.tap(save);
      await t.pumpAndSettle();
      await t.tap(find.text('Salvar rascunho').last);
      await t.pumpAndSettle();
      expect(api.calls, 1);
      expect(api.saved.single['section'], 'skill:template-closer-vendas');
      expect(object(api.saved.single['document'])['name'], 'Closer Aurora');
      expect(
        find.text('Rascunho privado salvo. Nenhuma alteração publicada.'),
        findsOneWidget,
      );
    },
  );
  test('local bubble preview respects Unicode, limits and truncation', () {
    final r = previewAgentText('😀' * 110, 50, true, 2);
    expect(r.bubbles.length, 2);
    expect(r.bubbles.first.runes.length, 50);
    expect(r.truncated, true);
    expect(previewAgentText('abc', 50, false, 3).bubbles, ['abc']);
  });
  test(
    'HTTP refuses a response for another brand and path cannot submit execution',
    () async {
      final api = HttpOrgAgentToolsBackend(
        origin: 'https://fixture.invalid',
        client: MockClient((r) async {
          expect(r.url.path, '/api/ai/native-agent-tools');
          expect(r.method, 'GET');
          expect(r.headers['x-brand-id'], 'brand-a');
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'brand-b',
              'mode': 'private_draft',
              'execution_enabled': false,
            }),
            200,
          );
        }),
      );
      await expectLater(
        api.snapshot(session, 'brand-a'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
}
