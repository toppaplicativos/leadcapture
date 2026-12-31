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
import 'package:leadcapture_flutter/src/org_club_reviews/api.dart';
import 'package:leadcapture_flutter/src/org_club_reviews/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'workspace_fixture.dart';

const session = Session('qa-local-fictional', {'id': 'qa'});
final rev = List.filled(64, 'a').join();

class ClubWorkspace extends FakeWorkspace {
  @override
  Future<WorkspaceAccess> access(Session s, String id) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {'catalog': true},
        plan: 'QA',
      );
}

class MenuMemory implements DesktopMenuStore {
  @override
  Future<String?> read() async => 'icons';
  @override
  Future<void> write(String mode) async {}
}

JsonMap sampleConfig() => {
  'enabled': true,
  'name': 'Clube Aurora',
  'tagline': 'Seu cuidado merece mais',
  'description': 'Um círculo de vantagens para quem compra com frequência.',
  'banner': {
    'title': 'Seu ritual, ainda mais especial',
    'subtitle': 'Economize a cada compra e descubra condições exclusivas.',
    'cta_label': 'Quero fazer parte',
    'highlight': 'MEMBROS VIP',
  },
  'benefits': [
    {
      'id': 'b1',
      'title': 'Preço especial em toda compra',
      'description': 'Vantagem permanente para membros',
    },
    {
      'id': 'b2',
      'title': 'Frete com desconto',
      'description': 'Condições exclusivas',
    },
  ],
  'discount': {
    'enabled': true,
    'type': 'percentage',
    'value': 10,
    'max_cap': null,
    'min_subtotal': 50,
  },
  'shipping': {
    'free_shipping': false,
    'free_shipping_above': 150,
    'discount_type': 'percentage',
    'discount_value': 50,
    'note': 'Frete especial para membros',
  },
  'frequency': {
    'billing': 'none',
    'membership_fee': null,
    'renewal_reminder_days': 7,
    'label': 'Sem mensalidade',
  },
  'guarantees': [
    {
      'id': 'g1',
      'title': 'Satisfação garantida',
      'description': 'Troca facilitada',
    },
  ],
  'special_conditions': [
    {
      'id': 'c1',
      'title': 'Acesso antecipado',
      'description': 'Ofertas antes do público',
    },
  ],
  'affiliate': {
    'track_referral': true,
    'attribute_lifetime': true,
    'commission_boost_pct': null,
    'note': 'Vínculo de indicação',
  },
  'form_fields': {
    'require_email': true,
    'require_cpf': false,
    'require_address': false,
  },
};
JsonMap member(String id, String name, String status, String phone) => {
  'id': id,
  'name': name,
  'phone': phone,
  'email': 'm•••@example.invalid',
  'affiliate_name': 'Parceiro QA',
  'affiliate_recorded': true,
  'status': status,
  'joined_at': '2026-12-30T12:00:00Z',
  'source': 'catalog',
  'revision': rev,
};
JsonMap review(
  String id,
  String name,
  String status,
  int rating,
  String comment,
) => {
  'id': id,
  'product_id': 'p1',
  'product_name': 'Kit Ritual Aurora',
  'customer_name': name,
  'rating': rating,
  'comment': comment,
  'verified_purchase': true,
  'status': status,
  'created_at': '2026-12-30T12:00:00Z',
  'revision': rev,
};

class ClubFake implements ClubReviewsBackend {
  JsonMap config = sampleConfig();
  bool enabled = true;
  int writes = 0, changes = 0, loads = 0;
  final ms = [
    member('m1', 'Marina QA', 'active', '•••• 1122'),
    member('m2', 'Lucas QA', 'paused', '•••• 3344'),
    member('m3', 'Clara QA', 'active', '•••• 5566'),
  ];
  final rs = [
    review(
      'r1',
      'Júlia QA',
      'pending',
      5,
      'Adorei a apresentação e a qualidade do kit. A embalagem chegou impecável.',
    ),
    review(
      'r2',
      'Nina QA',
      'pending',
      4,
      'Ótima experiência. Gostei especialmente do atendimento.',
    ),
    review('r3', 'André QA', 'approved', 5, 'Produto excelente.'),
  ];
  @override
  Future<ClubSnapshot> club(Session s, String b) async => ClubSnapshot({
    'config': config,
    'stats': {
      'total': 128,
      'active': 104,
      'with_affiliate': 31,
      'joined_7d': 12,
    },
    'revision': rev,
    'exists': true,
    'editable': true,
    'mutation_enabled': enabled,
  });
  @override
  Future<ClubSnapshot> saveClub(
    Session s,
    String b,
    String revision,
    JsonMap c,
  ) async {
    expect(b, 'brand-a');
    expect(revision, rev);
    writes++;
    config = c;
    return club(s, b);
  }

  @override
  Future<ClubPageData> members(
    Session s,
    String b,
    String status,
    int offset,
    String search,
  ) async {
    loads++;
    return ClubPageData({
      'members': ms
          .where((r) => status == 'all' || r['status'] == status)
          .toList(),
      'total': ms.length,
      'more': false,
      'mutation_enabled': enabled,
    }, reviews: false);
  }

  @override
  Future<ClubPageData> reviews(
    Session s,
    String b,
    String status,
    int offset,
    String search,
  ) async {
    loads++;
    return ClubPageData({
      'reviews': rs
          .where((r) => status == 'all' || r['status'] == status)
          .toList(),
      'stats': {
        'total': 12,
        'pending': 2,
        'approved': 9,
        'rejected': 1,
        'average': 4.8,
      },
      'more': false,
      'mutation_enabled': enabled,
    }, reviews: true);
  }

  @override
  Future<void> changeMember(
    Session s,
    String b,
    JsonMap row,
    String status,
  ) async {
    changes++;
    ms.firstWhere((v) => v['id'] == row['id'])['status'] = status;
  }

  @override
  Future<void> moderate(Session s, String b, JsonMap row, String status) async {
    changes++;
    rs.firstWhere((v) => v['id'] == row['id'])['status'] = status;
  }
}

final captureKey = GlobalKey();
Widget app(ClubFake api, String path) => DesktopMenuHost(
  store: MenuMemory(),
  child: RepaintBoundary(
    key: captureKey,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: leadTheme(),
      home: OrgClubReviewsPage(
        session: session,
        workspace: ClubWorkspace(),
        toolPath: path,
        onLogout: () {},
        api: api,
      ),
    ),
  ),
);
Future<void> capture(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_CLUB_CAPTURE_DIR'];
  if (dir == null) return;
  await t.pumpAndSettle();
  await t.runAsync(() async {
    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> tapVisible(WidgetTester t, Finder f) async {
  await Scrollable.ensureVisible(t.element(f), alignment: .5);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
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
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('club member and review responsive ${size.width}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = ClubFake();
      await t.pumpWidget(app(api, '/clube'));
      await t.pumpAndSettle();
      expect(find.text('Seu ritual, ainda mais especial'), findsWidgets);
      expect(find.text('128'), findsOneWidget);
      expect(t.takeException(), isNull);
      await capture(t, 'club-${size.width.toInt()}-config');
      await tapVisible(t, find.byKey(const ValueKey('club-tab-1')));
      expect(find.text('Marina QA'), findsOneWidget);
      expect(t.takeException(), isNull);
      await capture(t, 'club-${size.width.toInt()}-members');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await t.pumpWidget(app(api, '/avaliacoes'));
      await t.pumpAndSettle();
      expect(find.text('Júlia QA'), findsOneWidget);
      expect(find.text('Nota média das aprovadas: 4,80 / 5'), findsOneWidget);
      expect(t.takeException(), isNull);
      await capture(t, 'reviews-${size.width.toInt()}');
    });
  }
  testWidgets(
    'configuration edit requires explicit confirmation and is retained on cancel',
    (t) async {
      t.view.physicalSize = const Size(900, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = ClubFake();
      await t.pumpWidget(app(api, '/clube'));
      await t.pumpAndSettle();
      final field = find.widgetWithText(TextFormField, 'Nome do clube');
      await Scrollable.ensureVisible(t.element(field));
      await t.enterText(field, 'Clube QA novo');
      await t.pumpAndSettle();
      await tapVisible(t, find.byKey(const Key('club-save')));
      expect(find.text('Aplicar configuração do clube?'), findsOneWidget);
      expect(api.writes, 0);
      await t.tap(find.text('Voltar').last);
      await t.pumpAndSettle();
      expect(api.writes, 0);
      await tapVisible(t, find.byKey(const Key('club-save')));
      await t.tap(
        find.widgetWithText(FilledButton, 'Aplicar configuração').last,
      );
      await t.pumpAndSettle();
      expect(api.writes, 1);
      expect(api.config['name'], 'Clube QA novo');
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'moderation updates filter only after confirmation and gate blocks write',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = ClubFake();
      await t.pumpWidget(app(api, '/avaliacoes'));
      await t.pumpAndSettle();
      await tapVisible(t, find.text('Aprovar').first);
      expect(api.changes, 0);
      expect(find.text('Confirmar moderação?'), findsOneWidget);
      await t.tap(find.text('Confirmar status'));
      await t.pumpAndSettle();
      expect(api.changes, 1);
      expect(find.text('Júlia QA'), findsNothing);
      expect(find.text('Nina QA'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      api.enabled = false;
      await t.pumpWidget(app(api, '/avaliacoes'));
      await t.pumpAndSettle();
      expect(find.text('Aprovar'), findsNothing);
    },
  );
  test(
    'HTTP rejects cross-brand payload and mutation requests carry explicit receipt revision',
    () async {
      final wrong = HttpClubReviewsBackend(
        origin: 'https://qa.example.invalid',
        client: MockClient(
          (r) async => http.Response(
            jsonEncode({'brand_id': 'other', 'success': true}),
            200,
          ),
        ),
      );
      await expectLater(
        wrong.club(session, 'brand-a'),
        throwsA(isA<ApiFailure>()),
      );
      final backend = HttpClubReviewsBackend(
        origin: 'https://qa.example.invalid',
        client: MockClient((r) async {
          expect(r.headers['x-brand-id'], 'brand-a');
          expect(r.followRedirects, false);
          expect(r.method, 'PATCH');
          final body = jsonDecode(r.body) as Map;
          expect(body['revision'], rev);
          expect(body['confirm'], true);
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'brand-a',
              'review': {
                'id': body['id'],
                'revision': rev,
                'status': body['status'],
              },
            }),
            200,
          );
        }),
      );
      await backend.moderate(
        session,
        'brand-a',
        review('r1', 'Qa', 'pending', 5, 'qa'),
        'approved',
      );
    },
  );
}
