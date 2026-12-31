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
import 'package:leadcapture_flutter/src/org_store_experience/api.dart';
import 'package:leadcapture_flutter/src/org_store_experience/page.dart';

const session = Session('fixture', {'name': 'Equipe Aurora'});
final key = GlobalKey();
final sourceRevision = List.filled(64, 'a').join();
JsonMap source() => {
  'announcement': {
    'enabled': true,
    'text': 'Coleção de verão',
    'link_url': '',
    'dismissible': true,
  },
  'trust': {
    'enabled': true,
    'items': ['Compra segura', 'Envio rápido'],
  },
  'conversion': {
    'show_best_sellers': true,
    'show_product_badges': true,
    'sticky_atc': true,
    'show_pdp_trust': true,
    'cart_drawer': true,
    'cart_upsell': true,
    'urgency_low_stock': false,
    'best_sellers_title': 'Seleção especial',
    'best_sellers_limit': 8,
    'promo_ends_at': null,
    'promo_label': 'Oferta de janeiro',
  },
  'whatsapp': {
    'enabled': true,
    'show_fab': true,
    'show_in_hero': false,
    'position': 'bottom-right',
    'scope': 'all',
    'message': 'Olá! Gostaria de saber mais.',
    'button': {
      'shape': 'pill',
      'size': 'md',
      'color_preset': 'brand',
      'bg_color': '#25D366',
      'text_color': '#FFFFFF',
      'border_color': '#25D366',
      'effect': 'shadow',
      'content': 'icon_text',
      'label': 'Fale com a loja',
    },
  },
  'share': {
    'title': 'Catálogo Aurora',
    'description': 'Presentes e peças autorais para todos os momentos.',
    'image_url': '',
  },
  'pwa': {
    'enabled': true,
    'title': 'Instalar Aurora',
    'subtitle': 'Peça e acompanhe na tela inicial.',
    'benefit_1': 'Atalho no celular',
    'benefit_2': 'Catálogo na tela inicial',
    'benefit_3': 'Acompanhe seu pedido',
    'benefit_4': 'Identidade da loja',
    'cta_label': 'Instalar app',
    'dismiss_label': 'Agora não',
  },
  'design': {
    'category_carousel': true,
    'category_shape': 'rounded',
    'template_id': 'modern_minimal',
  },
  'seo': {'auto_index': true},
  'client_changes': [],
};

class FakeWorkspace implements WorkspaceBackend {
  String activeBrand = 'aurora';
  @override
  Future<BrandSet> brands(Session s) async => BrandSet(const [
    BrandChoice('aurora', 'Aurora Studio'),
    BrandChoice('brisa', 'Brisa Studio'),
  ], activeBrand);
  @override
  Future<void> activateBrand(Session s, String b) async {
    activeBrand = b;
  }

  @override
  Future<WorkspaceAccess> access(Session s, String b) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {
          'catalog': true,
          'instagram': true,
          'facebook': true,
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

class FakeExperience implements StoreExperienceBackend {
  int saves = 0, applies = 0;
  bool enabled = true, applyEnabled = false, lose = false;
  ExperienceDraft? draft;
  final receipts = <String, ExperienceDraft>{};
  JsonMap current = source();
  String rev = sourceRevision;
  @override
  Future<ExperienceStoreList> list(Session s, String b) async =>
      ExperienceStoreList([
        {
          'id': 'store-a',
          'name': 'Aurora Loja',
          'slug': 'aurora',
          'status': 'active',
        },
      ], enabled);
  @override
  Future<ExperienceDetail> detail(Session s, String b, String id) async =>
      ExperienceDetail(
        storeId: id,
        sourceRevision: rev,
        identity: {
          'brand_name': 'Aurora Studio',
          'store_name': 'Aurora Loja',
          'slogan': 'Detalhes que inspiram',
          'slug': 'aurora',
          'status': 'active',
          'primary_color': '#145940',
          'secondary_color': '#9AB79A',
          'phone_configured': true,
          'catalog_image_recorded': false,
        },
        source: cloneDocument(current),
        clientTypes: [
          {
            'id': 'customer-a',
            'name': 'Consumidor final',
            'description': 'Compra pessoal',
            '#color': '#25D366',
            'color': '#25D366',
          },
          {
            'id': 'customer-b',
            'name': 'Revendedor',
            'description': 'Compra para revenda',
            'color': '#5D7DA1',
          },
        ],
        clientsAvailable: true,
        generalExcluded: 1,
        templates: [
          {
            'id': 'modern_minimal',
            'name': 'Minimal moderno',
            'description': 'Limpo',
          },
          {
            'id': 'dark_premium',
            'name': 'Premium escuro',
            'description': 'Escuro',
          },
        ],
        privateEnabled: enabled,
        applyEnabled: applyEnabled,
        draft: draft,
      );
  @override
  Future<ExperienceDraft> save(
    Session s,
    String b,
    String store,
    JsonMap body,
  ) async {
    saves++;
    final op = body['operation_id'] as String;
    if (receipts[op] != null) return receipts[op]!;
    draft = ExperienceDraft(
      (body['revision'] as int) + 1,
      body['source_revision'] as String,
      cloneDocument(exMap(body['document'])),
    );
    receipts[op] = draft!;
    if (lose) {
      lose = false;
      throw const ApiFailure('Resposta não confirmada.');
    }
    return draft!;
  }

  @override
  Future<ExperienceApply> apply(
    Session s,
    String b,
    String store,
    JsonMap body,
  ) async {
    applies++;
    current = cloneDocument(draft!.document);
    rev = List.filled(64, 'b').join();
    draft = ExperienceDraft(
      draft!.revision + 1,
      rev,
      cloneDocument(draft!.document),
    );
    return ExperienceApply(draft!, ['announcement_bar.text'], []);
  }
}

Widget app(FakeExperience api) => DesktopMenuHost(
  store: MenuMemory(),
  child: RepaintBoundary(
    key: key,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: leadTheme(),
      home: OrgStoreExperiencePage(
        session: session,
        workspace: FakeWorkspace(),
        toolPath: '/loja/experiencia',
        onLogout: () {},
        qa: true,
        api: api,
      ),
    ),
  ),
);
Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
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
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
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
  test('HTTP rejects wrong brand and does not follow redirects', () async {
    final client = MockClient((r) async {
      expect(r.followRedirects, false);
      expect(r.url.path, '/api/org-store-experience-native/stores');
      return http.Response(
        jsonEncode({
          'success': true,
          'brand_id': 'wrong',
          'stores': [],
          'private_enabled': true,
        }),
        200,
      );
    });
    await expectLater(
      HttpStoreExperienceBackend(
        client: client,
        origin: 'https://qa.example.invalid',
      ).list(session, 'aurora'),
      throwsA(isA<ApiFailure>()),
    );
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Store Studio all sections and private save ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeExperience();
      await t.pumpWidget(app(api));
      await settle(t);
      expect(find.text('Conversão da vitrine'), findsWidgets);
      await capture(t, 'store-experience-${size.width.toInt()}-conversion');
      final field = find.byKey(const ValueKey('ex-announcement-text-1'));
      await Scrollable.ensureVisible(t.element(field));
      await t.enterText(field, 'Festival Aurora');
      await settle(t);
      if (size.width < 650) {
        await tap(t, find.text('Prévia'));
        expect(find.text('Festival Aurora'), findsOneWidget);
        await capture(t, 'store-experience-${size.width.toInt()}-preview');
        await tap(t, find.text('Configurar'));
      }
      await tap(t, find.byKey(const ValueKey('experience-tab-1')));
      expect(find.text('Experiência de contato'), findsOneWidget);
      await capture(t, 'store-experience-${size.width.toInt()}-contact');
      if (size.width < 650) {
        await tap(t, find.text('Prévia'));
        await capture(
          t,
          'store-experience-${size.width.toInt()}-contact-preview',
        );
        await tap(t, find.text('Configurar'));
      }
      await tap(t, find.byKey(const ValueKey('experience-tab-2')));
      expect(find.text('Compartilhamento e layout'), findsOneWidget);
      await capture(t, 'store-experience-${size.width.toInt()}-links');
      if (size.width < 650) {
        await tap(t, find.text('Prévia'));
        expect(find.text('Catálogo Aurora'), findsOneWidget);
        await capture(
          t,
          'store-experience-${size.width.toInt()}-share-preview',
        );
        await tap(t, find.text('Configurar'));
      }
      await tap(t, find.byKey(const ValueKey('experience-tab-3')));
      expect(find.text('Convite PWA'), findsOneWidget);
      await capture(t, 'store-experience-${size.width.toInt()}-pwa');
      if (size.width < 650) {
        await tap(t, find.text('Prévia'));
        await capture(t, 'store-experience-${size.width.toInt()}-pwa-preview');
        await tap(t, find.text('Configurar'));
      }
      await tap(t, find.byKey(const ValueKey('experience-tab-4')));
      expect(find.text('Classificação de clientes'), findsOneWidget);
      await capture(t, 'store-experience-${size.width.toInt()}-clients');
      await tap(t, find.text('Propor tipo de cliente'));
      await t.enterText(find.byType(TextFormField).first, 'Premium');
      await tap(t, find.text('Confirmar proposta'));
      if (size.width < 650) {
        await t.scrollUntilVisible(
          find.text('Premium'),
          160,
          scrollable: find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
      }
      expect(find.text('Premium'), findsWidgets);
      await tap(t, find.byKey(const Key('experience-save')));
      expect(api.draft!.document['announcement']['text'], 'Festival Aurora');
      expect(api.draft!.document['client_changes'][0]['name'], 'Premium');
      expect(api.current['announcement']['text'], 'Coleção de verão');
      expect(api.saves, 1);
      expect(api.applies, 0);
      expect(t.takeException(), isNull);
      await capture(t, 'store-experience-${size.width.toInt()}-saved');
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });
  }
  testWidgets('private receipt retry and separate apply confirmation', (
    t,
  ) async {
    t.view.physicalSize = const Size(820, 1180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = FakeExperience()
      ..lose = true
      ..applyEnabled = true;
    await t.pumpWidget(app(api));
    await settle(t);
    final field = find.byKey(const ValueKey('ex-announcement-text-1'));
    await Scrollable.ensureVisible(t.element(field));
    await t.enterText(field, 'Festival');
    await settle(t);
    await tap(t, find.byKey(const Key('experience-save')));
    expect(api.draft!.revision, 1);
    await tap(t, find.byKey(const Key('experience-save')));
    expect(api.receipts.length, 1);
    await tap(t, find.byKey(const Key('experience-apply')));
    expect(api.applies, 0);
    await tap(t, find.text('Confirmar aplicação'));
    expect(api.applies, 1);
    expect(api.current['announcement']['text'], 'Festival');
    expect(find.textContaining('campo(s) aplicados'), findsWidgets);
  });
}
