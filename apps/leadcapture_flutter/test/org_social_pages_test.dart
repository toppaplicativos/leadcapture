import 'dart:io';
import 'dart:ui' as ui;
import 'dart:convert';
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
import 'package:leadcapture_flutter/src/org_social_pages/api.dart';
import 'package:leadcapture_flutter/src/org_social_pages/page.dart';

const session = Session('fixture', {'name': 'Equipe Aurora'});
const fixtureId = 'a0000000-0000-0000-0000-000000000001';
final key = GlobalKey();

class FakeWorkspace implements WorkspaceBackend {
  String brand = 'aurora';
  @override
  Future<BrandSet> brands(Session s) async => BrandSet(const [
    BrandChoice('aurora', 'Aurora Studio'),
    BrandChoice('brisa', 'Brisa Studio'),
  ], brand);
  @override
  Future<void> activateBrand(Session s, String b) async {
    brand = b;
  }

  @override
  Future<WorkspaceAccess> access(Session s, String b) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {
          'facebook': true,
          'catalog': true,
          'instagram': true,
          'whatsapp': true,
          'agent_workspace': true,
        },
      );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class MenuMemory implements DesktopMenuStore {
  @override
  Future<String?> read() async => 'icons';
  @override
  Future<void> write(String mode) async {}
}

class SocialFake implements OrgSocialBackend {
  final saved = <String, SocialDraft>{};
  final receipts = <String, SocialDraft>{};
  int saveCalls = 0;
  bool lose = false;
  bool enabled = true;
  @override
  Future<SocialSnapshot> load(Session s, String b, String a) async {
    final data = <String, dynamic>{
      'success': true,
      'brand_id': b,
      'private_enabled': enabled,
      'external_actions_enabled': false,
      'drafts': [
        for (final d in saved.values.where(
          (d) => (d.kind == 'email_template') == (a == 'emails'),
        ))
          {
            'kind': d.kind,
            'id': d.id,
            'revision': d.revision,
            'title': socialText(d.payload['title'] ?? d.payload['subject']),
            'slug': socialText(d.payload['slug']),
            'proposed_wall': d.payload['proposed_wall'],
            'updated_at': '2026-12-31T09:30:00Z',
          },
      ],
      if (a == 'facebook') ...{
        'connection': {
          'status': 'registered',
          'name': 'Aurora Studio',
          'category': 'Design e arte',
          'followers': 12480,
          'fans': 10940,
          'recorded_at': '2026-12-30T15:00:00Z',
        },
        'metrics_scope': 'local_recorded',
        'posts_available': true,
        'posts': [
          {
            'id': '1',
            'type': 'text',
            'body':
                'Descubra nossa nova coleção Aurora. Detalhes feitos para inspirar.',
            'status': 'published',
            'published_at': '2026-12-30T12:00:00Z',
            'likes': 128,
            'comments': 22,
            'shares': 11,
            'reach': 2230,
            'media_present': false,
          },
          {
            'id': '2',
            'type': 'photo',
            'body': 'Bastidores de uma criação especial',
            'status': 'published',
            'published_at': '2026-12-28T14:30:00Z',
            'likes': 89,
            'comments': 14,
            'shares': 7,
            'reach': 1580,
            'media_present': true,
          },
          {
            'id': '3',
            'type': 'text',
            'body': 'Prepare-se para a nossa próxima coleção!',
            'status': 'scheduled',
            'scheduled_at': '2027-01-05T13:00:00Z',
            'likes': null,
            'comments': null,
            'shares': null,
            'reach': null,
            'media_present': false,
          },
        ],
      } else ...{
        'templates_available': true,
        'logs_available': true,
        'templates': [
          {
            'slug': 'status-pedido',
            'description': 'Atualize o cliente sobre o andamento do pedido.',
            'subject': 'Seu pedido {{order_id}} foi atualizado',
            'active': true,
            'overridden': true,
          },
          {
            'slug': 'boas-vindas-cliente',
            'description': 'Primeira mensagem depois de um cadastro.',
            'subject': 'Bem-vindo(a), {{customer_name}}',
            'active': true,
            'overridden': false,
          },
          {
            'slug': 'abandono-carrinho',
            'description': 'Lembre o cliente dos itens da sua coleção.',
            'subject': 'Sua seleção está esperando',
            'active': false,
            'overridden': false,
          },
        ],
        'logs': [
          {
            'slug': 'status-pedido',
            'status': 'sent',
            'total': 34,
            'last_at': '2026-12-31T10:00:00Z',
          },
          {
            'slug': 'boas-vindas-cliente',
            'status': 'sent',
            'total': 17,
            'last_at': '2026-12-30T10:00:00Z',
          },
          {
            'slug': 'status-pedido',
            'status': 'failed',
            'total': 2,
            'last_at': '2026-12-30T14:00:00Z',
          },
        ],
      },
    };
    return SocialSnapshot.from(data, a, b);
  }

  @override
  Future<EmailDetail> template(Session s, String b, String slug) async {
    final rev = List.filled(64, 'a').join();
    EmailSource src(String subject) => EmailSource(
      slug: slug,
      subject: subject,
      html:
          '<p>Olá, {{customer_name}}.</p><p>Seu pedido #{{order_id}} está pronto.</p>',
      body: 'Olá, {{customer_name}}!\nSeu pedido #{{order_id}} está pronto.',
      revision: rev,
      active: true,
      variables: const ['customer_name', 'order_id'],
    );
    return EmailDetail(
      src('Seu pedido {{order_id}} foi atualizado'),
      src('Pedido {{order_id}}'),
    );
  }

  @override
  Future<SocialDraft> draft(Session s, String b, String a, String id) async =>
      saved[id]!;
  @override
  Future<SocialDraft> save(Session s, String b, String a, JsonMap p) async {
    saveCalls++;
    final op = p['operation_id'] as String;
    if (receipts[op] != null) return receipts[op]!;
    final id = p['id'] as String? ?? fixtureId;
    final d = SocialDraft(
      id,
      p['kind'] as String,
      (p['revision'] as int) + 1,
      Map<String, dynamic>.from(p['payload'] as Map),
    );
    saved[id] = d;
    receipts[op] = d;
    if (lose) {
      lose = false;
      throw const ApiFailure('Resposta não confirmada.');
    }
    return d;
  }

  @override
  Future<void> archive(Session s, String b, String a, JsonMap p) async {
    saved.remove(p['id']);
  }
}

Widget app(String route, SocialFake api) => DesktopMenuHost(
  store: MenuMemory(),
  child: RepaintBoundary(
    key: key,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: leadTheme(),
      home: OrgSocialPagesPage(
        session: session,
        workspace: FakeWorkspace(),
        toolPath: route,
        onLogout: () {},
        api: api,
        qa: true,
      ),
    ),
  ),
);
Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  await t.pumpAndSettle();
}

Future<void> tap(WidgetTester t, Finder f) async {
  await Scrollable.ensureVisible(t.element(f.first), alignment: .4);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await settle(t);
}

Future<void> capture(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_ORG_CAPTURE_DIR'];
  if (dir == null) return;
  await t.pumpAndSettle();
  await t.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final icons = Platform.environment['LC_MATERIAL_ICONS'];
    if (icons != null) {
      final bytes = await File(icons).readAsBytes();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  test('text preview substitutes sample variables without executing HTML', () {
    final p = plainEmailPreview(
      '<script>alert(1)</script><style>evil</style><p>Olá {{customer_name}}</p><img src="https://example.invalid/a"><p>{{unknown}}</p>',
      {'customer_name': 'Cliente Exemplo'},
    );
    expect(p, contains('Cliente Exemplo'));
    expect(p, contains('[ unknown ]'));
    expect(p, isNot(contains('alert')));
    expect(p, isNot(contains('https://')));
  });
  test(
    'HTTP backend rejects wrong organization and never follows redirects',
    () async {
      final client = MockClient((r) async {
        expect(r.url.path, '/api/org-social-native/facebook');
        expect(r.headers['X-Brand-Id'], 'aurora');
        expect(r.followRedirects, false);
        return http.Response(
          jsonEncode({
            'success': true,
            'brand_id': 'brisa',
            'private_enabled': false,
            'external_actions_enabled': false,
            'drafts': [],
          }),
          200,
        );
      });
      await expectLater(
        HttpOrgSocialBackend(
          client: client,
          origin: 'https://qa.example.invalid',
        ).load(session, 'aurora', 'facebook'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Facebook responsive and durable post draft ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = SocialFake();
      await t.pumpWidget(app('/facebook', api));
      await settle(t);
      expect(find.text('Sua presença no Facebook'), findsOneWidget);
      expect(find.text('Aurora Studio'), findsWidgets);
      await capture(t, 'social-facebook-${size.width.toInt()}-overview');
      await tap(t, find.byKey(const ValueKey('social-tab-1')));
      await tap(t, find.text('Abrir compositor'));
      final editorFields = find.byType(TextFormField);
      await t.enterText(editorFields.at(0), 'Coleção verão');
      await t.enterText(
        editorFields.at(1),
        'Conheça nossa coleção e descubra novas ideias.',
      );
      await t.enterText(editorFields.at(2), 'https://example.invalid/colecao');
      await settle(t);
      await capture(t, 'social-facebook-${size.width.toInt()}-composer');
      await tap(t, find.byKey(const Key('social-save-draft')));
      expect(api.saved.values.single.payload['title'], 'Coleção verão');
      expect(find.text('Coleção de publicações'), findsOneWidget);
      await capture(t, 'social-facebook-${size.width.toInt()}-posts');
      await tap(t, find.byKey(const ValueKey('social-tab-3')));
      expect(find.text('Calendário editorial'), findsOneWidget);
      await capture(t, 'social-facebook-${size.width.toInt()}-calendar');
      if (size.width < 650) {
        for (final (tab, heading, slug) in [
          ('Performance', 'Performance registrada', 'performance'),
          ('Automações', 'Regras e automações', 'automations'),
          ('Mensagens', 'Respostas preparadas', 'messages'),
        ]) {
          await tap(t, find.text('Mais'));
          await tap(t, find.text(tab).last);
          expect(find.text(heading), findsOneWidget);
          await capture(t, 'social-facebook-${size.width.toInt()}-$slug');
        }
      } else {
        for (final (idx, heading, slug) in [
          (4, 'Performance registrada', 'performance'),
          (5, 'Regras e automações', 'automations'),
          (6, 'Respostas preparadas', 'messages'),
        ]) {
          await tap(t, find.byKey(ValueKey('social-tab-$idx')));
          expect(find.text(heading), findsOneWidget);
          await capture(t, 'social-facebook-${size.width.toInt()}-$slug');
        }
      }
      expect(t.takeException(), isNull);
    });
    testWidgets('Email templates and private proposal ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = SocialFake();
      await t.pumpWidget(app('/emails', api));
      await settle(t);
      expect(find.text('Modelos da sua marca'), findsOneWidget);
      await capture(t, 'social-emails-${size.width.toInt()}-models');
      final button = find.text('Editar proposta');
      await tap(t, button);
      expect(find.text('Editor de modelo'), findsOneWidget);
      await t.enterText(
        find.byType(TextFormField).first,
        'Atualização do seu pedido',
      );
      await settle(t);
      if (size.width < 650) {
        await tap(t, find.text('Prévia'));
        expect(find.text('Prévia local'), findsOneWidget);
      }
      await capture(t, 'social-emails-${size.width.toInt()}-editor');
      await tap(t, find.byKey(const Key('social-save-draft')));
      expect(
        api.saved.values.single.payload['subject'],
        'Atualização do seu pedido',
      );
      expect(find.text('Coleção de edição'), findsOneWidget);
      await capture(t, 'social-emails-${size.width.toInt()}-drafts');
      await tap(t, find.byKey(const ValueKey('social-tab-2')));
      expect(find.text('Histórico de entregas'), findsOneWidget);
      await capture(t, 'social-emails-${size.width.toInt()}-logs');
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('save retry reuses operation after lost receipt', (t) async {
    t.view.physicalSize = const Size(820, 1180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = SocialFake()..lose = true;
    await t.pumpWidget(app('/facebook', api));
    await settle(t);
    await tap(t, find.byKey(const ValueKey('social-tab-1')));
    await tap(t, find.text('Abrir compositor'));
    await t.enterText(find.byType(TextFormField).at(0), 'Teste');
    await t.enterText(find.byType(TextFormField).at(1), 'Mensagem');
    await tap(t, find.byKey(const Key('social-save-draft')));
    expect(api.saved.length, 1);
    await tap(t, find.byKey(const Key('social-save-draft')));
    expect(api.saved.length, 1);
    expect(api.receipts.length, 1);
    expect(api.saveCalls, 2);
  });
  testWidgets(
    'pilot disabled leaves email catalog readable and save unavailable',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = SocialFake()..enabled = false;
      await t.pumpWidget(app('/emails', api));
      await settle(t);
      expect(find.text('Modelos da sua marca'), findsOneWidget);
      await tap(t, find.text('Visualizar'));
      final btn = t.widget<FilledButton>(
        find.byKey(const Key('social-save-draft')),
      );
      expect(btn.onPressed, isNull);
      expect(api.saveCalls, 0);
      expect(find.text('Somente leitura nesta organização.'), findsOneWidget);
    },
  );
}
