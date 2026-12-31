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
import 'package:leadcapture_flutter/src/org_infra_pages/api.dart';
import 'package:leadcapture_flutter/src/org_infra_pages/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'workspace_fixture.dart';

const _session = Session('fixture-token', {'id': 'qa'});
const _boundary = ValueKey('infra-boundary');

class InfraWorkspace extends FakeWorkspace {
  @override
  Future<WorkspaceAccess> access(Session s, String id) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {'catalog': true},
      );
}

class InfraMenu implements DesktopMenuStore {
  @override
  Future<String?> read() async => 'icons';
  @override
  Future<void> write(String mode) async {}
}

class InfraFixture implements OrgInfraBackend {
  int saves = 0;
  bool lose = false;
  String? previous;
  final Set<String> operations = {};
  final List<JsonMap> drafts = [];
  @override
  Future<JsonMap> domains(Session s, String b) async => {
    'brand_id': b,
    'brand_name': 'Estúdio Aurora • QA',
    'stores': [
      {
        'id': 'store-$b',
        'name': 'Aurora • loja QA',
        'slug': 'aurora-qa',
        'status': 'active',
      },
    ],
    'domains': [
      {
        'store_id': 'store-$b',
        'domain': 'aurora-qa.example.com',
        'primary': true,
        'recorded_status': 'verified',
      },
    ],
    'drafts': drafts.where((x) => x['kind'] == 'domain').toList(),
    'drafts_enabled': true,
    'dns_live_checked': false,
    'registrar': {
      'provider': 'cloudflare',
      'credential_declared': false,
      'live_checked': false,
      'purchase_allowed': false,
    },
    'target_state': 'not_confirmed',
    'diagnostic_enabled': true,
  };
  @override
  Future<JsonMap> providers(Session s, String b) async => {
    'brand_id': b,
    'brand_name': 'Estúdio Aurora • QA',
    'policy': 'global',
    'providers': [
      {
        'provider': 'atlas',
        'source': 'global',
        'active': true,
        'credential_declared': true,
      },
      for (final p in ['openai', 'gemini', 'grok', 'veo', 'kling'])
        {
          'provider': p,
          'source': 'exact_brand',
          'active': false,
          'credential_declared': false,
        },
    ],
    'algorithms': [
      {
        'category': 'text',
        'provider': 'atlas',
        'model': 'google/gemini-2.5-flash-lite',
        'enabled': true,
        'coming_soon': false,
      },
      {
        'category': 'image',
        'provider': 'atlas',
        'model': 'google/gemini-3.1-flash-image',
        'enabled': true,
        'coming_soon': false,
      },
    ],
    'models': {
      'text': {
        'atlas': [
          {
            'id': 'google/gemini-2.5-flash-lite',
            'label': 'Atlas · Gemini 2.5 Flash Lite',
            'tier': 'cheap',
          },
          {
            'id': 'openai/gpt-4o-mini',
            'label': 'Atlas · GPT-4o Mini',
            'tier': 'cheap',
          },
        ],
        'openai': [
          {'id': 'gpt-4o-mini', 'label': 'GPT-4o Mini', 'tier': 'cheap'},
        ],
      },
      'image': {
        'atlas': [
          {
            'id': 'google/gemini-3.1-flash-image',
            'label': 'Atlas · Gemini 3.1 Flash Image',
            'tier': 'medium',
            'references': true,
          },
        ],
      },
      'video': {
        'atlas': [
          {
            'id': 'kling-v2.1',
            'label': 'Atlas · Kling 2.1',
            'tier': 'expensive',
          },
        ],
      },
      'audio': {
        'atlas': [
          {
            'id': 'fixture-voice',
            'label': 'Modelo QA de voz',
            'tier': 'medium',
          },
        ],
      },
    },
    'drafts': drafts.where((x) => x['kind'] == 'provider').toList(),
    'drafts_enabled': true,
    'execution_allowed': false,
  };
  @override
  Future<JsonMap> diagnoseDomain(
    Session s,
    String b,
    String id,
    String domain,
  ) async => {
    'store_id': id,
    'domain': domain,
    'guide': {
      'verification': {
        'type': 'TXT',
        'host': '_leadcapture-verify.$domain',
        'value': 'qa-proof-local',
      },
    },
    'checks': {'txt': 'matched', 'connection': 'not_configured'},
    'https': 'not_checked',
    'mutation_performed': false,
  };
  @override
  Future<JsonMap> saveDraft(Session s, String b, JsonMap d, String op) async {
    saves++;
    if (operations.add(op)) {
      drafts.add({
        'id': 'a' * 40,
        'kind': d['kind'],
        'payload': d,
        'status': 'draft',
      });
    }
    previous = op;
    if (lose) {
      lose = false;
      throw const ApiFailure('Sem confirmação.');
    }
    return {'id': 'a' * 40, 'status': 'draft'};
  }

  @override
  Future<JsonMap> cancelDraft(Session s, String b, String id) async {
    final d = drafts.firstWhere((r) => r['id'] == id);
    d['status'] = 'cancelled';
    return {'id': id, 'status': 'cancelled'};
  }
}

Widget app(String path, InfraFixture api, InfraWorkspace w) => DesktopMenuHost(
  store: InfraMenu(),
  child: MaterialApp(
    theme: leadTheme(),
    home: RepaintBoundary(
      key: _boundary,
      child: OrgInfraPagesPage(
        session: _session,
        workspace: w,
        toolPath: path,
        api: api,
        onLogout: () async {},
      ),
    ),
  ),
);
Future<void> capture(WidgetTester t, String file) async {
  final dir = Platform.environment['LC_INFRA_CAPTURE_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
      find.byKey(_boundary),
    );
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await Directory(dir).create(recursive: true);
    await File('$dir/$file.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<void> setup(WidgetTester t, Size size, Widget widget) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(() {
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
  await t.pumpWidget(widget);
  await t.pumpAndSettle();
}

Future<void> reveal(WidgetTester t, Finder f) async {
  await t.scrollUntilVisible(f, 250, scrollable: find.byType(Scrollable).first);
  await t.ensureVisible(f);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final p = Platform.environment['LC_MATERIAL_ICONS'];
    if (p != null) {
      final b = await File(p).readAsBytes();
      final font = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(b)));
      await font.load();
    }
  });
  for (final entry in [
    ('mobile', const Size(390, 844)),
    ('tablet', const Size(820, 1180)),
    ('desktop', const Size(1440, 900)),
  ]) {
    testWidgets(
      'domain route renders exact cadastral status and draft flow ${entry.$1}',
      (t) async {
        final api = InfraFixture(), w = InfraWorkspace();
        await setup(t, entry.$2, app('/dominio', api, w));
        expect(find.text('Seu endereço na internet'), findsOneWidget);
        expect(find.text('aurora-qa.example.com'), findsOneWidget);
        expect(find.text('Verificado • registro anterior'), findsOneWidget);
        expect(t.takeException(), isNull);
        await capture(t, 'dominios-${entry.$1}');
        final field = find.byKey(const Key('infra-domain-input'));
        await reveal(t, field);
        await t.enterText(field, 'nova.aurora.com');
        await t.pumpAndSettle();
        expect(
          find.text('Formato válido • DNS não consultado'),
          findsOneWidget,
        );
        final save = find.byKey(const Key('infra-domain-save'));
        await reveal(t, save);
        await capture(t, 'dominios-preparar-${entry.$1}');
        await t.tap(save);
        await t.pumpAndSettle();
        expect(find.text('Salvar proposta privada?'), findsOneWidget);
        await t.tap(find.text('Salvar proposta'));
        await t.pumpAndSettle();
        expect(api.saves, 1);
        expect(api.drafts.single['kind'], 'domain');
        expect(t.takeException(), isNull);
      },
    );
    testWidgets(
      'providers show global policy, modality catalog and proposal ${entry.$1}',
      (t) async {
        final api = InfraFixture(), w = InfraWorkspace();
        await setup(t, entry.$2, app('/provedores-ia', api, w));
        expect(find.text('Inteligência da organização'), findsOneWidget);
        expect(find.text('Gerenciada pelo Admin Global'), findsOneWidget);
        expect(find.text('Sem teste de conexão'), findsOneWidget);
        expect(t.takeException(), isNull);
        await capture(t, 'provedores-${entry.$1}');
        final chip = find.widgetWithText(ChoiceChip, 'Imagem');
        await reveal(t, chip);
        await t.tap(chip);
        await t.pumpAndSettle();
        final model = find.byKey(
          const ValueKey('infra-model-google/gemini-3.1-flash-image'),
        );
        await reveal(t, model);
        await t.tap(model);
        await t.pumpAndSettle();
        expect(
          find.text('Catálogo indica referência de imagem'),
          findsOneWidget,
        );
        await capture(t, 'provedores-modelo-${entry.$1}');
        final save = find.byKey(const Key('infra-provider-save'));
        await reveal(t, save);
        await t.tap(save);
        await t.pumpAndSettle();
        await t.tap(find.text('Salvar proposta'));
        await t.pumpAndSettle();
        expect(api.saves, 1);
        expect(api.drafts.single['kind'], 'provider');
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets('read-only DNS diagnostic never activates domain', (t) async {
    final api = InfraFixture();
    await setup(
      t,
      const Size(820, 1180),
      app('/dominio', api, InfraWorkspace()),
    );
    final action = find.text('Consultar DNS (somente leitura)');
    await reveal(t, action);
    await t.tap(action);
    await t.pumpAndSettle();
    expect(find.text('TXT: Encontrado'), findsOneWidget);
    expect(find.text('Destino: Destino não configurado'), findsOneWidget);
    expect(
      find.text(
        'Consulta somente leitura. HTTPS não verificado e nenhum estado foi alterado.',
      ),
      findsOneWidget,
    );
    expect(api.saves, 0);
    await capture(t, 'dominios-diagnostico-tablet');
  });
  testWidgets(
    'ambiguous proposal retains same operation and does not duplicate',
    (t) async {
      final api = InfraFixture()..lose = true;
      await setup(
        t,
        const Size(820, 1180),
        app('/dominio', api, InfraWorkspace()),
      );
      final field = find.byKey(const Key('infra-domain-input'));
      await reveal(t, field);
      await t.enterText(field, 'nova.aurora.com');
      await t.pumpAndSettle();
      await reveal(t, find.byKey(const Key('infra-domain-save')));
      await t.tap(find.byKey(const Key('infra-domain-save')));
      await t.pumpAndSettle();
      await t.tap(find.text('Salvar proposta'));
      await t.pumpAndSettle();
      final op = api.previous;
      final retry = find.text('Recuperar proposta');
      await reveal(t, retry);
      await t.tap(retry);
      await t.pumpAndSettle();
      expect(api.previous, op);
      expect(api.drafts.length, 1);
      expect(api.saves, 2);
    },
  );
  test('http adapter exact brand and no direct paid operations', () async {
    final client = MockClient((req) async {
      expect(req.url.path, '/api/org-infra-native/domains');
      expect(req.headers['x-brand-id'], 'brand-a');
      expect(req.headers['authorization'], 'Bearer fixture-token');
      return http.Response(
        jsonEncode({'success': true, 'brand_id': 'other'}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = HttpOrgInfraBackend(
      client: client,
      origin: 'https://example.invalid',
    );
    await expectLater(
      api.domains(_session, 'brand-a'),
      throwsA(isA<ApiFailure>()),
    );
    expect(validInfraDomain('https://a.com'), isNull);
    expect(validInfraDomain('a.local'), isNull);
    expect(validInfraDomain('MinhaLoja.COM.BR'), 'minhaloja.com.br');
  });
}
