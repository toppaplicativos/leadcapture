import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/api.dart';
import 'package:leadcapture_flutter/src/partners_portal/api.dart';
import 'package:leadcapture_flutter/src/partners_portal/entry.dart';

class Store implements PartnersPortalStore {
  String? token;
  Store([this.token]);
  @override
  Future<String?> read() async => token;
  @override
  Future<void> write(String t) async {
    token = t;
  }

  @override
  Future<void> clear() async {
    token = null;
  }
}

class AffiliateStore implements AffiliatePortalStore {
  AffiliatePortalSession? s;
  @override
  Future<Map<String, dynamic>?> read(String slug) async => null;
  @override
  Future<void> write(AffiliatePortalSession session) async {
    s = session;
  }

  @override
  Future<void> clear(String slug) async {
    s = null;
  }
}

class Api implements PartnersPortalApi {
  int enters = 0;
  static final member = {
    'id': 'm',
    'brand_id': 'brand',
    'brand_slug': 'aurora',
    'brand_name': 'Aurora Estúdio',
    'program_id': 'program',
    'program_name': 'Criadores Aurora',
    'status': 'active',
    'can_enter': true,
    'enrollment_id': 'enrollment',
  };
  static final program = {
    'id': 'program',
    'brand_id': 'brand',
    'brand_slug': 'aurora',
    'brand_name': 'Aurora Estúdio',
    'name': 'Criadores Aurora',
    'description': 'Programa de parceiros para novos negócios.',
    'commission_mode': 'percentage',
    'commission_value': '10',
    'cookie_days': 30,
    'min_withdrawal': '50',
    'payment_days': 15,
  };
  static final profile = {
    'display_name': 'Marina',
    'phone_set': true,
    'document_set': false,
    'pix_set': true,
  };
  @override
  Future<PartnerData> login(String email, String password) async => {
    'credential_type': 'parceiro_native',
    'token': 'global-token',
    'profile': profile,
  };
  @override
  Future<PartnerData> get(
    String token,
    String path, {
    Map<String, String>? query,
  }) async {
    expect(token, 'global-token');
    return switch (path) {
      '/session' => {'credential_type': 'parceiro_native', 'profile': profile},
      '/dashboard' => {
        'sales': {
          'sales': 3,
          'recorded_order_total': '340.00',
          'recorded_commission': '34.00',
        },
        'memberships': [member],
      },
      '/memberships' => {
        'items': [member],
      },
      '/marketplace' => {
        'items': [program],
      },
      '/program/program' => {'program': program, 'membership': member},
      '/onboarding/enrollment' => {
        'enrollment': {'program_name': 'Criadores Aurora', 'status': 'active'},
        'steps': [
          {
            'id': 's',
            'title': 'Orientação',
            'status': 'completed',
            'required': true,
          },
        ],
        'training': [
          {
            'id': 't',
            'title': 'Treinamento',
            'status': 'pending',
            'required': true,
          },
        ],
      },
      '/alerts' => {
        'items': [
          {
            'id': 'a',
            'brand_name': 'Aurora Estúdio',
            'type': 'programa_atualizado',
            'read': false,
          },
        ],
      },
      _ => throw StateError(path),
    };
  }

  @override
  Future<AffiliatePortalSession> enter(String token, String slug) async {
    expect(token, 'global-token');
    expect(slug, 'aurora');
    enters++;
    return const AffiliatePortalSession(
      token: 'brand-token',
      brandId: 'brand',
      slug: 'aurora',
      brandName: 'Aurora Estúdio',
      displayName: 'Marina',
    );
  }
}

final boundary = GlobalKey();
Widget app(Api api, Store store, AffiliateStore aff, String route) =>
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        theme: leadTheme(),
        debugShowCheckedModeBanner: false,
        onGenerateRoute: (s) => s.name!.startsWith('/central-afiliado')
            ? MaterialPageRoute(
                builder: (_) =>
                    const Scaffold(body: Text('Ambiente específico')),
              )
            : partnersPortalRoute(
                s,
                api: api,
                store: store,
                affiliateStore: aff,
              ),
        home: PartnersPortalEntry(
          destination: PartnersDestination.parse(route)!,
          api: api,
          store: store,
          affiliateStore: aff,
        ),
      ),
    );
Future<void> cap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_PARTNERS_CAPTURES'];
  if (dir == null) return;
  await t.runAsync(() async {
    final image =
        await (boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 1.4);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> nav(WidgetTester t, IconData icon) async {
  final parent = find.byType(NavigationRail).evaluate().isNotEmpty
      ? find.byType(NavigationRail)
      : find.byType(NavigationBar);
  await tap(t, find.descendant(of: parent, matching: find.byIcon(icon)).first);
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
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
  test(
    'exact known routes and canonical deep path, excludes arbitrary route',
    () {
      expect(
        PartnersDestination.parse(
          '/parceiros/painel/programa/aurora/painel/oportunidades?task=item',
        )!.suffix,
        '/central-afiliado/aurora/painel/oportunidades?tab=tarefas&task=item',
      );
      expect(
        PartnersDestination.parse('/parceiros/painel/mercado/program')!.kind,
        'program',
      );
      expect(
        PartnersDestination.parse(
          '/parceiros/painel/programa/aurora/painel/admin',
        ),
        isNull,
      );
      expect(
        PartnersDestination.parse('https://outside.test/parceiros'),
        isNull,
      );
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('global landing login and five tools ${size.width}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = Api(), store = Store(), aff = AffiliateStore();
      await t.pumpWidget(app(api, store, aff, '/parceiros'));
      await t.pumpAndSettle();
      await cap(t, 'partners-landing-${size.width.toInt()}');
      await tap(t, find.text('Acessar minha conta'));
      await cap(t, 'partners-login-${size.width.toInt()}');
      await t.enterText(find.byType(TextField).first, 'fixture@example.test');
      await t.enterText(find.byType(TextField).last, 'fixture-password');
      await tap(t, find.text('Entrar'));
      expect(store.token, 'global-token');
      expect(find.text('Olá, Marina'), findsOneWidget);
      await cap(t, 'partners-dashboard-${size.width.toInt()}');
      await nav(t, Icons.storefront_outlined);
      expect(find.text('Mercado de programas'), findsOneWidget);
      await cap(t, 'partners-market-${size.width.toInt()}');
      await tap(t, find.text('Conhecer programa'));
      expect(find.text('Sobre o programa'), findsOneWidget);
      await cap(t, 'partners-program-detail-${size.width.toInt()}');
      await nav(t, Icons.handshake_outlined);
      expect(find.text('Meus programas'), findsOneWidget);
      await cap(t, 'partners-memberships-${size.width.toInt()}');
      await tap(t, find.text('Ver etapas').first);
      expect(find.text('Orientação'), findsOneWidget);
      await cap(t, 'partners-onboarding-${size.width.toInt()}');
      await nav(t, Icons.notifications_outlined);
      expect(find.text('Alertas da rede'), findsOneWidget);
      await cap(t, 'partners-alerts-${size.width.toInt()}');
      await nav(t, Icons.person_outline);
      expect(find.text('Minha conta global'), findsOneWidget);
      await cap(t, 'partners-profile-${size.width.toInt()}');
      expect(t.takeException(), isNull);
      expect(api.enters, 0);
    });
  }
  testWidgets('explicit handoff does not reuse global token', (t) async {
    final api = Api(), store = Store('global-token'), aff = AffiliateStore();
    t.view.physicalSize = const Size(820, 1180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      app(api, store, aff, '/parceiros/painel/programa/aurora/painel'),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('Abrir programa'));
    expect(api.enters, 0);
    await tap(t, find.text('Abrir programa').last);
    expect(api.enters, 1);
    expect(aff.s!.token, 'brand-token');
    expect(store.token, 'global-token');
    expect(find.text('Ambiente específico'), findsOneWidget);
  });
}
