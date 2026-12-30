import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/instagram/api.dart';
import 'package:leadcapture_flutter/src/instagram/composer_api.dart';
import 'package:leadcapture_flutter/src/instagram/performance.dart';
import 'package:leadcapture_flutter/src/gallery/api.dart';
import 'package:leadcapture_flutter/src/instagram/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';

const session = Session('fixture', {'name': 'Equipe Aurora'});

class StudioWorkspaceFake implements WorkspaceBackend {
  String activeBrand = 'aurora';
  @override
  Future<BrandSet> brands(Session s) async => BrandSet(const [
    BrandChoice('aurora', 'Aurora Studio'),
    BrandChoice('brisa', 'Brisa Studio'),
  ], activeBrand);
  @override
  Future<void> activateBrand(Session s, String brand) async {
    activeBrand = brand;
  }

  @override
  Future<WorkspaceAccess> access(Session s, String brand) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {
          'instagram': true,
          'catalog': true,
          'whatsapp': true,
          'prospect_radar': true,
          'affiliates': true,
          'campaigns': true,
          'automations': true,
          'flow_builder': true,
        },
      );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class StudioFake implements InstagramStudioBackend {
  Completer<StudioSnapshot>? delayed;
  @override
  Future<StudioSnapshot> load(Session s, String brand) async {
    if (brand == 'aurora' && delayed != null) return delayed!.future;
    return fixture(brand);
  }
}

StudioSnapshot fixture(String brand) => brand == 'brisa'
    ? const StudioSnapshot(
        brandId: 'brisa',
        connection: 'disconnected',
        handle: '',
        name: 'Brisa Studio',
        posts: [],
      )
    : StudioSnapshot(
        brandId: 'aurora',
        connection: 'registered',
        handle: 'aurorastudio',
        name: 'Aurora Studio',
        followers: 12480,
        media: 86,
        reach: 38240,
        impressions: 60230,
        metricAt: DateTime(2027, 1, 3),
        posts: [
          StudioPost(
            id: 'p1',
            caption: 'Conheça a nova coleção Aurora',
            type: 'CAROUSEL',
            status: 'scheduled',
            date: DateTime(2027, 1, 4, 18),
          ),
          StudioPost(
            id: 'p2',
            caption: 'Bastidores: rotina criativa no Studio',
            type: 'REELS',
            status: 'scheduled',
            date: DateTime(2027, 1, 6, 12),
          ),
          StudioPost(
            id: 'p3',
            caption: 'Dicas para cuidar dos seus produtos',
            type: 'IMAGE',
            status: 'draft',
          ),
          StudioPost(
            id: 'p4',
            caption: 'Um ano de novas histórias',
            type: 'STORY',
            status: 'published',
            date: DateTime(2027, 1, 2, 10),
            likes: 124,
            comments: 8,
          ),
        ],
      );

class MenuMemory implements DesktopMenuStore {
  @override
  Future<String?> read() async => 'icons';
  @override
  Future<void> write(String mode) async {}
}

final captureKey = GlobalKey();
Widget app(
  StudioWorkspaceFake workspace,
  StudioFake api, {
  InstagramComposerBackend? composer,
  GalleryBackend? gallery,
  InstagramPerformanceBackend? performance,
}) => DesktopMenuHost(
  store: MenuMemory(),
  child: RepaintBoundary(
    key: captureKey,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: leadTheme(),
      home: InstagramStudioPage(
        session: session,
        workspace: workspace,
        api: api,
        onLogout: () async {},
        qa: true,
        composerBackend: composer,
        galleryBackend: gallery,
        performanceBackend: performance,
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
  await t.ensureVisible(f);
  await t.tap(f);
  await settle(t);
}

Future<void> capture(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_IG_CAPTURE_DIR'];
  if (dir == null) return;
  // Let real image decoding complete before capturing the visual board.
  await t.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 180));
  });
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

final sampleIds = [
  'private:${List.filled(40, 'a').join()}',
  'private:${List.filled(40, 'b').join()}',
];

class ComposerFake
    implements InstagramComposerBackend, InstagramTemplateBackend {
  final Map<String, InstagramDraft> receipts = {}, saved = {};
  bool lose = true;
  @override
  Future<List<InstagramDraft>> drafts(Session s, String b) async =>
      saved.values.toList();
  @override
  Future<InstagramDraft> saveDraft(
    Session s,
    String b,
    ComposerMap payload,
  ) async {
    final op = payload['operation_id'] as String;
    if (receipts.containsKey(op)) return receipts[op]!;
    final data = Map<String, dynamic>.from(payload['draft'] as Map),
        draft = InstagramDraft.from({
          ...data,
          'id': payload['id'] ?? '12345678-1234-1234-1234-123456789abc',
          'revision': (payload['revision'] as int) + 1,
          'zone': 'America/Fortaleza',
          'proposed_utc': data['proposed_wall'] == null
              ? null
              : DateTime.parse(
                  '${data['proposed_wall']}Z',
                ).add(const Duration(hours: 3)).toIso8601String(),
        });
    saved[draft.id] = draft;
    receipts[op] = draft;
    if (lose) {
      lose = false;
      throw Exception('fixture response lost');
    }
    return draft;
  }

  final List<CaptionTemplate> custom = [];
  @override
  Future<List<CaptionTemplate>> templates(Session s, String b) async =>
      List.of(custom);
  @override
  Future<CaptionTemplate> saveTemplate(
    Session s,
    String b,
    ComposerMap data,
  ) async {
    final t = CaptionTemplate(
      '12345678-1234-1234-1234-123456789abc',
      data['label'] as String,
      data['body'] as String,
      custom: true,
    );
    custom.add(t);
    return t;
  }

  @override
  Future<void> deleteTemplate(Session s, String b, CaptionTemplate t) async {
    custom.removeWhere((v) => v.id == t.id);
  }
}

class ComposerGalleryFake implements GalleryBackend {
  @override
  Future<GalleryList> list(
    Session s,
    String b,
    Map<String, dynamic> filter,
  ) async => GalleryList({
    'items': [
      for (var i = 0; i < sampleIds.length; i++)
        {
          'id': sampleIds[i],
          'name': i == 0 ? 'Mesa criativa' : 'Rede Aurora',
          'folder': 'posts',
          'kind': 'image',
          'source': 'private',
          'tags': <String>[],
          'preview': true,
          'editable': true,
          'archived': false,
          'revision': 1,
          'size': 150000,
          'width': 1200,
          'height': 800,
          'created_at': null,
        },
    ],
    'folders': [
      {
        'slug': 'all',
        'name': 'Todos',
        'count': 2,
        'private_destination': false,
      },
    ],
    'tags': <String>[],
    'source_states': {
      'media': 'unavailable',
      'creative': 'unavailable',
      'catalog': 'unavailable',
      'private': 'available',
    },
    'more': false,
    'matched': 2,
    'limited': false,
    'mutation_enabled': true,
    'private_only_upload': true,
  });
  @override
  Future<Uint8List> preview(
    Session s,
    String b,
    GalleryItem i, {
    bool full = false,
  }) async => (await rootBundle.load(
    i.id == sampleIds[0]
        ? 'assets/commerce-desk.jpg'
        : 'assets/affiliate-network.jpg',
  )).buffer.asUint8List();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class PerformanceFake implements InstagramPerformanceBackend {
  @override
  Future<InstagramPerformanceData> load(Session s, String b, int days) async =>
      InstagramPerformanceData.from(
        {
          'success': true,
          'brand_id': b,
          'days': days,
          'source': 'recorded',
          'metrics_available': true,
          'posts_available': true,
          'published_count': days == 7 ? 2 : 5,
          'metrics': [
            for (var i = 0; i < (days == 7 ? 5 : 12); i++)
              {
                'day': '2027-01-${(i + 1).toString().padLeft(2, '0')}',
                'followers': 12400 + i * 12,
                'media': 80 + i,
                'impressions': 2200 + i * 90,
                'reach': 1800 + i * 55,
                'profile_views': 300 + i * 5,
                'accounts_engaged': i == 11 ? null : 210 + i * 3,
              },
          ],
          'ranking': [
            {
              'id': 'pa',
              'caption': 'Coleção Aurora',
              'type': 'CAROUSEL',
              'likes': 248,
              'comments': 31,
              'saved': 20,
              'reach': 4500,
              'impressions': 5800,
            },
            {
              'id': 'pb',
              'caption': 'Bastidores do Studio',
              'type': 'IMAGE',
              'likes': 132,
              'comments': 12,
              'saved': 9,
              'reach': 2100,
              'impressions': 3000,
            },
          ],
        },
        b,
        days,
      );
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
    testWidgets('Studio layouts and local draft workflow ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = StudioFake();
      await t.pumpWidget(app(StudioWorkspaceFake(), api));
      await settle(t);
      expect(find.text('Aurora Studio'), findsWidgets);
      expect(find.text('@aurorastudio'), findsOneWidget);
      // All four destinations stay visible, outside the scrolling content.
      final navigation = find.byKey(const Key('ig-navigation'));
      final navRect = t.getRect(navigation);
      final bodyRect = t.getRect(find.byKey(const ValueKey('ig-body-0')));
      if (size.width < 600) {
        expect(navRect.top, greaterThanOrEqualTo(bodyRect.bottom));
        expect(navRect.bottom, closeTo(size.height, 1));
      } else {
        expect(navRect.bottom, lessThanOrEqualTo(bodyRect.top));
      }
      for (var i = 0; i < 4; i++) {
        expect(find.byKey(ValueKey('ig-tab-$i')).hitTestable(), findsOneWidget);
      }
      await capture(t, '${size.width.toInt()}-01-visao-geral');
      await tap(t, find.byKey(const ValueKey('ig-tab-1')));
      await t.ensureVisible(find.byKey(const Key('ig-caption')));
      await t.enterText(
        find.byKey(const Key('ig-caption')),
        'Um novo olhar para a sua rotina. Descubra a coleção Aurora e escolha seus favoritos.',
      );
      await settle(t);
      await capture(t, '${size.width.toInt()}-02-criacao');
      if (size.width == 390) {
        await t.scrollUntilVisible(
          find.text('Prévia do post'),
          240,
          scrollable: find.byType(Scrollable).last,
        );
        await settle(t);
        await capture(t, '390-02b-previa');
      }
      await tap(t, find.text('Guardar rascunho'));
      expect(find.text('Publicações'), findsWidgets);
      expect(
        find.text(
          'Um novo olhar para a sua rotina. Descubra a coleção Aurora e escolha seus favoritos.',
        ),
        findsOneWidget,
      );
      await capture(t, '${size.width.toInt()}-03-publicacoes');
      await tap(t, find.byKey(const ValueKey('ig-tab-3')));
      expect(find.text('Calendário editorial'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-04-calendario');
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Private carousel draft recovery and reopen ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final composer = ComposerFake(), gallery = ComposerGalleryFake();
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          composer: composer,
          gallery: gallery,
        ),
      );
      await settle(t);
      await tap(t, find.byKey(const ValueKey('ig-tab-1')));
      await tap(t, find.text('Carrossel'));
      await tap(t, find.text('Escolher da galeria'));
      await tap(t, find.byKey(ValueKey('ig-gallery-${sampleIds[0]}')));
      await tap(t, find.byKey(ValueKey('ig-gallery-${sampleIds[1]}')));
      await capture(t, '${size.width.toInt()}-05-galeria');
      await tap(t, find.text('Usar seleção'));
      await tap(t, find.byTooltip('Mover depois').first);
      expect(find.text('1. Rede Aurora'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('ig-caption')));
      await t.enterText(
        find.byKey(const Key('ig-caption')),
        'Coleção Aurora em dois momentos.',
      );
      await settle(t);
      await capture(t, '${size.width.toInt()}-06-carrossel');
      await t.ensureVisible(find.text('Criar publicação'));
      await settle(t);
      await capture(t, '${size.width.toInt()}-06a-ordenacao');
      if (size.width == 390) {
        await t.scrollUntilVisible(
          find.text('Prévia do post'),
          250,
          scrollable: find.byType(Scrollable).last,
        );
        await settle(t);
        await capture(t, '390-06b-previa-carrossel');
      }
      await tap(t, find.text('Guardar rascunho'));
      expect(composer.saved.length, 1);
      await tap(t, find.text('Recuperar recibo'));
      expect(composer.receipts.length, 1);
      expect(find.text('Coleção Aurora em dois momentos.'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-07-fila-duravel');
      await t.pumpWidget(const SizedBox());
      await settle(t);
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          composer: composer,
          gallery: gallery,
        ),
      );
      await settle(t);
      await tap(t, find.byKey(const ValueKey('ig-tab-2')));
      await tap(t, find.text('Coleção Aurora em dois momentos.'));
      expect(find.text('1. Rede Aurora'), findsOneWidget);
      expect(composer.saved.values.single.media, [sampleIds[1], sampleIds[0]]);
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Caption models use append save reuse ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final composer = ComposerFake();
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          composer: composer,
          gallery: ComposerGalleryFake(),
        ),
      );
      await settle(t);
      await tap(t, find.byKey(const ValueKey('ig-tab-1')));
      await tap(t, find.text('Modelos de legenda'));
      await capture(t, '${size.width.toInt()}-08-modelos');
      await tap(t, find.text('Usar').first);
      final field = find.byKey(const Key('ig-caption'));
      expect(
        t.widget<TextField>(field).controller!.text,
        startsWith('Oferta especial'),
      );
      await tap(t, find.text('Modelos de legenda'));
      await t.enterText(
        find.widgetWithText(TextField, 'Nome do modelo'),
        'Oferta Aurora',
      );
      await tap(t, find.text('Salvar legenda atual'));
      expect(composer.custom.single.label, 'Oferta Aurora');
      await capture(t, '${size.width.toInt()}-09-modelo-salvo');
      await tap(t, find.text('Anexar').first);
      expect(
        t.widget<TextField>(field).controller!.text,
        contains('Oferta especial'),
      );
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Monthly calendar and same Fortaleza proposal ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final composer = ComposerFake()..lose = false;
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          composer: composer,
          gallery: ComposerGalleryFake(),
        ),
      );
      await settle(t);
      await tap(t, find.byKey(const ValueKey('ig-tab-3')));
      await tap(t, find.text('Mês'));
      expect(find.text('Janeiro 2027'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-10-calendario-mensal');
      await tap(t, find.byKey(const ValueKey('ig-month-2027-1-6')));
      expect(
        find.text('Bastidores: rotina criativa no Studio'),
        findsOneWidget,
      );
      await capture(t, '${size.width.toInt()}-11-calendario-dia');
      await tap(t, find.text('Planejar conteúdo'));
      await t.ensureVisible(find.byKey(const Key('ig-caption')));
      await t.enterText(
        find.byKey(const Key('ig-caption')),
        'Proposta editorial Janeiro',
      );
      await settle(t);
      await tap(t, find.text('Planejar'));
      expect(composer.saved.values.single.proposedWall, '2027-01-06T18:00');
      expect(
        composer.saved.values.single.proposedUtc,
        '2027-01-06T21:00:00.000Z',
      );
      await tap(t, find.byKey(const ValueKey('ig-tab-3')));
      expect(find.text('Calendário editorial'), findsOneWidget);
      expect(find.text('Proposta editorial Janeiro'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-12-proposta-no-dia');
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Recorded performance periods and ranking ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          performance: PerformanceFake(),
        ),
      );
      await settle(t);
      await tap(t, find.text('Ver performance detalhada'));
      expect(find.text('Performance'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-13-performance');
      await tap(t, find.text('7 dias'));
      expect(find.text('2'), findsOneWidget);
      await t.ensureVisible(find.text('Ranking de publicações'));
      await settle(t);
      await capture(t, '${size.width.toInt()}-14-performance-ranking');
      await tap(t, find.text('Coleção Aurora'));
      expect(find.text('Curtidas: 248'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-15-performance-detalhe');
      await tap(t, find.text('Fechar'));
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'late brand A cannot leak its handle/posts into disconnected brand B',
    (t) async {
      final fake = StudioFake()..delayed = Completer<StudioSnapshot>();
      final ws = StudioWorkspaceFake();
      await t.pumpWidget(app(ws, fake));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await tap(t, find.byKey(const Key('ig-brand-selector')));
      await tap(t, find.text('Brisa Studio').last);
      fake.delayed!.complete(fixture('aurora'));
      await settle(t);
      expect(find.text('@aurorastudio'), findsNothing);
      expect(find.text('Conheça a nova coleção Aurora'), findsNothing);
      expect(find.text('Brisa Studio'), findsWidgets);
      expect(find.text('Não conectado'), findsOneWidget);
    },
  );
}
