import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/public_entry/api.dart';
import 'package:leadcapture_flutter/src/public_entry/onboarding.dart';
import 'package:leadcapture_flutter/src/public_entry/signup.dart';
import 'package:leadcapture_flutter/src/workspace/organization_routes.dart';
import 'package:leadcapture_flutter/src/workspace/navigation.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'package:leadcapture_flutter/main.dart';
import 'entry_test.dart' show FakeBackend, MemoryStore;
import 'workspace_fixture.dart' show FakeWorkspace;
import 'desktop_navigation_test.dart' show MemoryDesktopMenuStore;
import 'package:leadcapture_flutter/src/org_agent_tools/page.dart';
import 'package:leadcapture_flutter/src/org_social_pages/page.dart';
import 'package:leadcapture_flutter/src/org_club_reviews/page.dart';
import 'package:leadcapture_flutter/src/org_operations_pages/page.dart';
import 'package:leadcapture_flutter/src/org_infra_pages/page.dart';
import 'package:leadcapture_flutter/src/org_generator_pages/page.dart';
import 'package:leadcapture_flutter/src/org_account_management/page.dart';
import 'package:leadcapture_flutter/src/org_affiliate_management/page.dart';
import 'package:leadcapture_flutter/src/org_store_experience/page.dart';

class TestMarker implements IntakeMarker {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String operation) async {
    value = operation;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}

class EntryFake implements PublicEntryBackend {
  int attempts = 0, starts = 0;
  bool lose = true, enableTest = true;
  String? op;
  EntryMap? last;
  @override
  Future<EntryAvailability> availability() async => EntryAvailability(
    signup: true,
    maintenance: false,
    intake: true,
    signupTest: enableTest,
  );
  @override
  Future<IntakeReceipt> submitIntake(EntryMap b) async {
    attempts++;
    expect(b['contact_consent'], true);
    if (op != null) expect(b['operation_id'], op);
    op = b['operation_id'];
    last = Map.of(b);
    if (lose) {
      lose = false;
      throw StateError('lost response');
    }
    return IntakeReceipt(op!, '11111111-1111-1111-1111-111111111111');
  }

  @override
  Future<IntakeLookup> lookupIntake(
    String operation, {
    bool retire = false,
  }) async {
    if (op == operation && attempts > 0)
      return IntakeLookup(
        'received',
        IntakeReceipt(operation, '11111111-1111-1111-1111-111111111111'),
      );
    return IntakeLookup(retire ? 'retired' : 'unknown', null);
  }

  @override
  Future<SignupCheckout> startSignup(EntryMap body) async {
    starts++;
    last = body;
    return SignupCheckout(
      Uri.parse('https://checkout.stripe.com/c/pay/mock'),
      body['operation_id'] as String,
    );
  }

  @override
  Future<SignupStatus> signupStatus(String id) async =>
      const SignupStatus(paid: true, ready: false);
}

class Plans extends FakeBackend {
  @override
  Future<List<PublicPlan>> plans() async => [
    const PublicPlan(
      slug: 'pro',
      name: 'Pro',
      tagline: 'Sua operação completa',
      priceCents: 9900,
      interval: 'monthly',
      billingType: 'subscription',
      features: [
        'Gestão comercial',
        'Captação organizada',
        'CRM e atendimento',
        'Vitrine PWA',
      ],
      featured: true,
      limits: {},
    ),
  ];
}

final key = GlobalKey();
Future<void> cap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_ORG_CAPTURE_DIR'];
  if (dir == null) return;
  await t.pumpAndSettle();
  await t.runAsync(() async {
    final render =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await render.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> tap(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      180,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> fill(WidgetTester t, String k, String value) async {
  final finder = find.byKey(ValueKey(k));
  await t.ensureVisible(finder);
  await t.enterText(finder, value);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final icon = Platform.environment['LC_MATERIAL_ICONS'];
    if (icon != null) {
      final bytes = await File(icon).readAsBytes();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  test(
    'all 42 canonical organization destinations and legacy aliases are native, no arbitrary URL',
    () {
      expect(migratedOrganizationPaths.length + organizationTools.length, 42);
      for (final t in toolGroups.values.expand((x) => x)) {
        expect(isNativeWorkspacePath(t.path), true, reason: t.path);
      }
      for (final alias in organizationAliases.entries) {
        expect(canonicalOrganizationPath(alias.key), alias.value);
        expect(isNativeWorkspacePath(alias.key), true);
      }
      for (final x in [
        'https://external.invalid/admin',
        '//external.invalid/admin',
        '/admin?token=abc',
        '/agente#secret',
        '/master',
        '/central-afiliado/foo/painel',
        '/app-administrativo/painel',
      ])
        expect(canonicalOrganizationPath(x), isNull);
    },
  );
  for (final s in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('onboarding and durable submission flow ${s.width}', (t) async {
      t.view.physicalSize = s;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = EntryFake();
      await t.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            theme: leadTheme(),
            debugShowCheckedModeBanner: false,
            home: BrandOnboardingPage(api: api, marker: TestMarker()),
          ),
        ),
      );
      await t.pumpAndSettle();
      await cap(t, '${s.width.toInt()}-onboarding-01');
      await fill(t, 'customer_name', 'Ana QA');
      await fill(t, 'customer_phone', '85912345678');
      await fill(t, 'customer_email', 'qa@example.invalid');
      await tap(t, find.byKey(const Key('onboarding-next')));
      await fill(t, 'brand_name', 'Aurora Studio');
      await cap(t, '${s.width.toInt()}-onboarding-02');
      await tap(t, find.byKey(const Key('onboarding-next')));
      await fill(t, 'product_name', 'Kit Ritual');
      await fill(t, 'product_price', '99,90');
      await cap(t, '${s.width.toInt()}-onboarding-03');
      await tap(t, find.byKey(const Key('onboarding-next')));
      await tap(t, find.widgetWithText(FilterChip, 'WhatsApp'));
      await tap(t, find.widgetWithText(FilterChip, 'PIX'));
      await cap(t, '${s.width.toInt()}-onboarding-04');
      await tap(t, find.byKey(const Key('onboarding-next')));
      await tap(t, find.byType(CheckboxListTile));
      await cap(t, '${s.width.toInt()}-onboarding-05');
      await tap(t, find.byKey(const Key('onboarding-next')));
      expect(api.attempts, 1);
      expect(find.text('Recuperar recibo'), findsOneWidget);
      await tap(t, find.byKey(const Key('onboarding-next')));
      expect(api.attempts, 2);
      expect(api.last!['customer_name'], 'Ana QA');
      expect(api.last!['brand_name'], 'Aurora Studio');
      expect(api.last!['product_name'], 'Kit Ritual');
      expect(find.text('Solicitação recebida'), findsOneWidget);
      await cap(t, '${s.width.toInt()}-onboarding-06');
      expect(t.takeException(), isNull);
    });
    testWidgets(
      'signup review, test checkout handoff, no live charge ${s.width}',
      (t) async {
        t.view.physicalSize = s;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = EntryFake();
        Uri? opened;
        await t.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              theme: leadTheme(),
              debugShowCheckedModeBanner: false,
              home: SignupPage(
                plansApi: Plans(),
                api: api,
                initialPlan: 'pro',
                launch: (u) async {
                  opened = u;
                  return true;
                },
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await cap(t, '${s.width.toInt()}-signup');
        await fill(t, 'signup-name', 'Ana QA');
        await fill(t, 'signup-email', 'qa@example.invalid');
        await fill(t, 'signup-brand', 'Aurora QA');
        await tap(t, find.byType(CheckboxListTile));
        await tap(t, find.text('Abrir checkout de teste'));
        expect(api.starts, 1);
        expect(opened!.host, 'checkout.stripe.com');
        expect(api.last!.containsKey('password'), false);
        await tap(t, find.text('Abrir checkout confirmado'));
        expect(api.starts, 1);
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'public intake resumes acknowledged receipt from durable opaque marker without resending',
    (t) async {
      final api = EntryFake()
        ..attempts = 1
        ..op = List.filled(32, 'a').join();
      final marker = TestMarker()..value = List.filled(32, 'a').join();
      await t.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: BrandOnboardingPage(api: api, marker: marker),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Solicitação recebida'), findsOneWidget);
      expect(api.attempts, 1);
      expect(marker.value, isNull);
    },
  );
  test(
    'HTTP signup status rejects bearer token and unsafe gateway, no auto-login',
    () async {
      final a = HttpPublicEntryBackend(
        origin: 'https://qa.example.invalid',
        client: MockClient(
          (req) async => http.Response(
            jsonEncode({
              'mode': 'test',
              'paid': true,
              'ready': true,
              'token': 'secret',
              'user': {},
            }),
            200,
          ),
        ),
      );
      await expectLater(
        a.signupStatus('cs_test_12345678901234'),
        throwsA(isA<ApiFailure>()),
      );
      final b = HttpPublicEntryBackend(
        origin: 'https://qa.example.invalid',
        client: MockClient(
          (req) async => http.Response(
            jsonEncode({
              'mode': 'test',
              'operation_id': 'a',
              'checkout_url':
                  'https://checkout.stripe.com.evil.invalid/c/pay/fake',
            }),
            200,
          ),
        ),
      );
      await expectLater(
        b.startSignup({'operation_id': 'a'}),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  testWidgets(
    'native route table opens onboarding and signup query through app',
    (t) async {
      final api = EntryFake();
      await t.pumpWidget(
        LeadCaptureApp(
          backend: Plans(),
          store: MemoryStore(),
          workspace: FakeWorkspace(),
          publicEntry: api,
          intakeMarker: TestMarker(),
        ),
      );
      await t.pumpAndSettle();
      final navigator = t.state<NavigatorState>(find.byType(Navigator).first);
      navigator.pushNamed('/cadastro?plano=pro');
      await t.pumpAndSettle();
      expect(find.byType(SignupPage), findsOneWidget);
      navigator.pushReplacementNamed('/brand-onboarding');
      await t.pumpAndSettle();
      expect(find.byType(BrandOnboardingPage), findsOneWidget);
    },
  );
  testWidgets(
    'every new organization destination resolves an actual native page, including aliases',
    (t) async {
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final backend = FakeBackend();
      await t.pumpWidget(
        LeadCaptureApp(
          backend: backend,
          store: MemoryStore()..value = 'fixture-token',
          workspace: FakeWorkspace(),
          desktopMenuStore: MemoryDesktopMenuStore('icons'),
        ),
      );
      await t.pumpAndSettle();
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      Type expected(OrganizationArea area) => switch (area) {
        OrganizationArea.agent => OrgAgentToolsPage,
        OrganizationArea.social => OrgSocialPagesPage,
        OrganizationArea.club => OrgClubReviewsPage,
        OrganizationArea.operations => OrgOperationsPagesPage,
        OrganizationArea.infrastructure => OrgInfraPagesPage,
        OrganizationArea.generators => OrgGeneratorPagesPage,
        OrganizationArea.accountManagement => OrgAccountManagementPage,
        OrganizationArea.affiliateManagement => OrgAffiliateManagementPage,
        OrganizationArea.storeExperience => OrgStoreExperiencePage,
      };
      final paths = [
        ...organizationTools.keys,
        ...organizationAliases.entries
            .where((e) => organizationTools.containsKey(e.value))
            .map((e) => e.key),
      ];
      for (final path in paths) {
        nav.pushReplacementNamed(path, arguments: backend.session);
        await t.pumpAndSettle();
        final area = organizationTools[canonicalOrganizationPath(path)]!;
        expect(find.byType(expected(area)), findsOneWidget, reason: path);
        expect(t.takeException(), isNull, reason: path);
      }
    },
  );
}
