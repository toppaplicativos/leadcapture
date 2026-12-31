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
import 'package:leadcapture_flutter/src/affiliate_portal/api.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/destination.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/entry.dart';
import 'affiliate_portal_commerce_test.dart' show FakeCommerce;
import 'package:leadcapture_flutter/main.dart';
import 'package:leadcapture_flutter/src/partners_portal/api.dart';
import 'entry_test.dart' show FakeBackend, MemoryStore;
import 'workspace_fixture.dart' show FakeWorkspace;
import 'desktop_navigation_test.dart' show MemoryDesktopMenuStore;
import 'affiliate_portal_opportunities_test.dart' as opportunity;

class FixtureStore implements AffiliatePortalStore {
  Map<String, Map<String, dynamic>> values = {};
  @override
  Future<Map<String, dynamic>?> read(String slug) async => values[slug];
  @override
  Future<void> write(AffiliatePortalSession s) async => values[s.slug] = {
    'token': s.token,
    'brand_id': s.brandId,
    'slug': s.slug,
  };
  @override
  Future<void> clear(String slug) async => values.remove(slug);
}

class FixtureApi implements AffiliatePortalApi {
  final commerce = FakeCommerce(), opp = opportunity.Fake();
  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) =>
      path == '/native-opportunities'
      ? opp.get(path, query: query)
      : commerce.get(path, query: query);
  @override
  Future<Map<String, dynamic>> saveDraft(
    String kind,
    Map<String, dynamic> payload, {
    required String operationId,
    String? revision,
  }) => commerce.saveDraft(
    kind,
    payload,
    operationId: operationId,
    revision: revision,
  );
}

class FixtureAuth implements AffiliatePortalAuth {
  bool revoked = false, offline = false;
  int logins = 0, verifies = 0;
  final api = FixtureApi();
  AffiliatePortalSession session(String slug) => AffiliatePortalSession(
    token: 'fixture-$slug',
    brandId: 'brand-$slug',
    slug: slug,
    brandName: 'Aurora • Programa QA',
    displayName: 'Marina QA',
  );
  @override
  Future<Map<String, dynamic>> brand(String slug) async => {
    'brand': {'slug': slug, 'name': 'Aurora • Programa QA'},
    'registration_available': true,
  };
  @override
  Future<AffiliatePortalSession> login(
    String slug,
    String email,
    String password,
  ) async {
    logins++;
    if (email != 'qa@example.invalid' || password != 'fixture')
      throw const ApiFailure('Acesso inválido', status: 401);
    return session(slug);
  }

  @override
  Future<AffiliatePortalSession> verify(
    String slug,
    String token,
    String brandId,
  ) async {
    verifies++;
    if (offline) throw const ApiFailure('Sem conexão');
    if (revoked || token != 'fixture-$slug' || brandId != 'brand-$slug')
      throw const ApiFailure('Sessão inválida', status: 403);
    return session(slug);
  }

  @override
  AffiliatePortalApi scoped(AffiliatePortalSession session) => api;
  @override
  Future<Map<String, dynamic>> referral(String code) async => {
    'store_slug': 'aurora',
    'ref': code,
    'cupom': 'QA10',
    'tracking_recorded': false,
  };
}

final boundary = GlobalKey();
Widget app(FixtureAuth auth, FixtureStore store, String start) =>
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        theme: leadTheme(),
        debugShowCheckedModeBanner: false,
        onGenerateRoute: (settings) =>
            affiliatePortalRoute(settings, auth: auth, store: store),
        onGenerateInitialRoutes: (_) => [
          affiliatePortalRoute(
            RouteSettings(name: start),
            auth: auth,
            store: store,
          )!,
        ],
        initialRoute: start,
      ),
    );
Future<void> snap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_AFFILIATE_ROOT_CAPTURES'];
  if (dir == null) return;
  await t.runAsync(() async {
    final rb =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final im = await rb.toImage(pixelRatio: 1.5);
    final bytes = await im.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    im.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final icon = Platform.environment['LC_MATERIAL_ICONS'];
    if (icon != null)
      await (FontLoader('MaterialIcons')..addFont(
            Future.value(ByteData.sublistView(File(icon).readAsBytesSync())),
          ))
          .load();
  });
  test(
    'legacy paths aliases, queries, program onboarding and referral strict parse',
    () {
      final base = '/central-afiliado/aurora/painel';
      for (final route in affiliatePortalTabs)
        expect(AffiliatePortalDestination.parse('$base/$route')?.route, route);
      expect(
        AffiliatePortalDestination.parse('$base/financeiro')?.route,
        'comissoes',
      );
      expect(
        AffiliatePortalDestination.parse('$base/suporte')?.route,
        'atendimento',
      );
      expect(
        AffiliatePortalDestination.parse('$base/materials')?.route,
        'materiais',
      );
      expect(
        AffiliatePortalDestination.parse('$base/push')?.detail,
        'preferencias',
      );
      expect(
        AffiliatePortalDestination.parse(
          '$base/oportunidades?tab=tasks&task=task1',
        )?.focus,
        'task1',
      );
      expect(
        AffiliatePortalDestination.parse(
          '$base/mercado?onboarding=enroll1',
        )?.path,
        '$base/onboarding/enroll1',
      );
      expect(
        AffiliatePortalDestination.parse('$base/mercado?program=abc')?.focus,
        'abc',
      );
      expect(
        AffiliatePortalDestination.parse('$base/premios')?.focus,
        'awards',
      );
      expect(
        AffiliatePortalDestination.parse('/afiliado/QA-code')?.referral,
        'QA-code',
      );
      expect(
        AffiliatePortalDestination.parse(
          'https://other.invalid/central-afiliado/x',
        ),
        isNull,
      );
      expect(
        AffiliatePortalDestination.parse('$base/onboarding/a%2Fb'),
        isNull,
      );
      expect(AffiliatePortalDestination.parse('$base/unknown'), isNull);
      expect(
        AffiliatePortalDestination.parse(
          '/central-afiliado/aurora?token=SECRET',
        )?.path,
        '/central-afiliado/aurora',
      );
    },
  );
  testWidgets('short referral forwards only server-owned code and coupon', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        home: AffiliateReferralEntry(code: 'QA-code', auth: FixtureAuth()),
        onGenerateRoute: (settings) => MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => Scaffold(body: Text(settings.name ?? '')),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('/vitrine/aurora?ref=QA-code&cupom=QA10'), findsOneWidget);
  });
  test('HTTP brand scope exact, no org session, unsupported path rejected', () async {
    final requests = <http.Request>[];
    final auth = HttpAffiliatePortalAuth(
      origin: 'http://localhost:8877',
      client: MockClient((r) async {
        requests.add(r);
        if (r.url.path.endsWith('/affiliate-native/login'))
          return http.Response(
            '{"credential_type":"afiliado","token":"aff-token","brand":{"id":"b","slug":"aurora","name":"QA"},"affiliate":{"display_name":"QA"}}',
            200,
          );
        if (r.url.path.endsWith('/partners-native/login'))
          return http.Response(
            '{"success":true,"credential_type":"parceiro_native","token":"global-token","profile":{"id":"global-qa"}}',
            200,
          );
        if (r.url.path.endsWith('/partners-native/session'))
          return http.Response(
            '{"success":true,"credential_type":"parceiro_native","profile":{"id":"global-qa"}}',
            200,
          );
        if (r.url.path.endsWith('/native-session'))
          return http.Response(
            '{"credential_type":"afiliado","brand":{"id":"b","slug":"aurora","name":"QA"},"affiliate":{"display_name":"QA"}}',
            200,
          );
        return http.Response('{"drafts":[]}', 200);
      }),
    );
    final s = await auth.verify('aurora', 'aff-token', 'b');
    expect(requests.single.headers['authorization'], 'Bearer aff-token');
    expect(requests.single.headers['x-brand-id'], 'b');
    await auth.scoped(s).get('/native-drafts', query: {'kind': 'promotion'});
    expect(requests.last.url.path, '/api/affiliate-app/native-drafts');
    expect(() => auth.scoped(s).get('/me'), throwsA(isA<ApiFailure>()));
    expect(
      () => auth.scoped(s).get('/native-promotion/../../org'),
      throwsA(isA<ApiFailure>()),
    );
    await expectLater(
      auth.verify('other', 'aff-token', 'b'),
      throwsA(isA<ApiFailure>()),
    );
    requests.clear();
    final login = await auth.login('aurora', 'qa@example.invalid', 'fixture');
    expect(login.token, 'aff-token');
    expect(requests.map((r) => r.url.path), [
      '/api/affiliate-native/login',
      '/api/affiliate-app/native-session',
    ]);
    expect(requests.last.headers['authorization'], 'Bearer aff-token');
  });
  test(
    'affiliate and global portal reject redirects carrying login credentials',
    () async {
      final client = MockClient((r) async {
        expect(r.followRedirects, false);
        return http.Response(
          '',
          307,
          headers: {'location': 'https://outside.invalid'},
        );
      });
      final affiliate = HttpAffiliatePortalAuth(
        origin: 'http://localhost:8877',
        client: client,
      );
      final partners = HttpPartnersPortalApi(
        origin: 'http://localhost:8877',
        client: client,
      );
      await expectLater(
        affiliate.login('aurora', 'qa@example.invalid', 'fixture'),
        throwsA(isA<ApiFailure>()),
      );
      await expectLater(
        partners.login('qa@example.invalid', 'fixture'),
        throwsA(isA<ApiFailure>()),
      );
      final calls = <String>[];
      final global = HttpPartnersPortalApi(
        origin: 'http://localhost:8877',
        client: MockClient((r) async {
          calls.add(r.url.path);
          if (r.url.path.endsWith('/login'))
            return http.Response(
              '{"success":true,"credential_type":"parceiro_native","token":"global-token","profile":{"id":"global-qa"}}',
              200,
            );
          expect(r.headers['authorization'], 'Bearer global-token');
          return http.Response(
            '{"success":true,"credential_type":"parceiro_native","profile":{"id":"global-qa"}}',
            200,
          );
        }),
      );
      expect(
        (await global.login('qa@example.invalid', 'fixture'))['token'],
        'global-token',
      );
      expect(calls, [
        '/api/partners-native/login',
        '/api/partners-native/session',
      ]);
    },
  );
  testWidgets(
    'real root app cold deep-link uses independent affiliate credential, not org auth',
    (t) async {
      t.platformDispatcher.defaultRouteNameTestValue =
          '/central-afiliado/aurora/painel';
      addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
      final org = FakeBackend(),
          s = MemoryStore()..value = 'existing-org-session',
          a = FixtureAuth();
      await t.pumpWidget(
        LeadCaptureApp(
          backend: org,
          store: s,
          workspace: FakeWorkspace(),
          desktopMenuStore: MemoryDesktopMenuStore(),
          affiliatePortalAuth: a,
          affiliatePortalStore: FixtureStore(),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Bem-vindo de volta'), findsOneWidget);
      expect(org.loginCalls, 0);
      expect(s.value, 'existing-org-session');
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'deep link login returns requested destination and separates brands',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final a = FixtureAuth(), store = FixtureStore();
      await store.write(a.session('sibling'));
      await t.pumpWidget(
        app(
          a,
          store,
          '/central-afiliado/aurora/painel/oportunidades?tab=tarefas',
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Bem-vindo de volta'), findsOneWidget);
      await t.enterText(find.byType(TextField).at(0), 'qa@example.invalid');
      await t.enterText(find.byType(TextField).at(1), 'fixture');
      await t.tap(find.text('Entrar no programa'));
      await t.pumpAndSettle();
      expect(a.logins, 1);
      expect(store.values.containsKey('aurora'), isTrue);
      expect(store.values.containsKey('sibling'), isTrue);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('Tarefas'), findsWidgets);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'expired exact scope removed; transient failure preserves session',
    (t) async {
      final a = FixtureAuth(), s = FixtureStore();
      await s.write(a.session('aurora'));
      a.offline = true;
      await t.pumpWidget(app(a, s, '/central-afiliado/aurora/painel'));
      await t.pumpAndSettle();
      expect(find.text('Sem conexão'), findsOneWidget);
      expect(s.values.containsKey('aurora'), isTrue);
      a.offline = false;
      a.revoked = true;
      await t.tap(find.text('Tentar novamente'));
      await t.pumpAndSettle();
      expect(s.values.containsKey('aurora'), isFalse);
      expect(find.text('Bem-vindo de volta'), findsOneWidget);
    },
  );
  for (final dims in <String, Size>{
    'mobile': const Size(390, 844),
    'tablet': const Size(820, 1180),
    'desktop': const Size(1440, 960),
  }.entries) {
    testWidgets('capture entry and complete shell ${dims.key}', (t) async {
      t.view.physicalSize = dims.value;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final a = FixtureAuth(), s = FixtureStore();
      await t.pumpWidget(app(a, s, '/central-afiliado'));
      await t.pumpAndSettle();
      await snap(t, 'chooser-${dims.key}');
      expect(t.takeException(), isNull);
      await t.enterText(find.byType(TextField).first, 'aurora');
      await t.tap(find.text('Continuar'));
      await t.pumpAndSettle();
      await snap(t, 'login-${dims.key}');
      await t.tap(find.text('Quero ser afiliado'));
      await t.pumpAndSettle();
      await snap(t, 'registration-${dims.key}');
      expect(t.takeException(), isNull);
      await t.tap(find.text('Já tenho conta'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).at(0), 'qa@example.invalid');
      await t.enterText(find.byType(TextField).at(1), 'fixture');
      await t.tap(find.text('Entrar no programa'));
      await t.pumpAndSettle();
      await snap(t, 'shell-${dims.key}');
      expect(find.text('Aurora • Programa QA'), findsWidgets);
      if (dims.key == 'mobile') {
        await t.tap(find.text('Mais'));
        await t.pumpAndSettle();
        await snap(t, 'more-mobile');
        await t.tap(find.text('Oportunidades').last);
        await t.pumpAndSettle();
      } else {
        expect(find.byType(NavigationBar), findsNothing);
        if (dims.key == 'desktop') {
          await t.tap(find.byTooltip('Recolher navegação'));
          await t.pumpAndSettle();
          await snap(t, 'compact-desktop');
        }
      }
      expect(t.takeException(), isNull);
    });
  }
}
