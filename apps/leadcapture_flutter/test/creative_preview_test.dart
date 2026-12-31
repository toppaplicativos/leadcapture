import 'dart:async';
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
import 'package:leadcapture_flutter/src/creatives/api.dart';
import 'package:leadcapture_flutter/src/creatives/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';

const session = Session('fixture', {'name': 'Aurora'});

class W implements WorkspaceBackend {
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
        modules: {'ai_creatives': true, 'instagram': true, 'catalog': true},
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

CreativeMap p(String id, String name, int price, int? promo) => {
  'id': id,
  'name': name,
  'description': 'Coleção de casa e bem-estar',
  'price_cents': price,
  'promo_cents': promo,
  'revision': List.filled(64, id == 'p1' ? 'a' : 'b').join(),
};
final items = [
  p('p1', 'Kit Ritual Aurora', 12990, 9990),
  p('p2', 'Vela Botânica', 8990, null),
  p('p3', 'Difusor de Ambiente', 15990, null),
];
CreativeMap previewMap(String id, String section) => {
  'product': items.firstWhere((x) => x['id'] == id),
  'brief': {
    'section': section,
    'headline': items.firstWhere((x) => x['id'] == id)['name'],
    'subheadline': 'Coleção de casa e bem-estar',
    'cta': 'Conhecer agora',
    'formats': ['1:1', '4:5', '9:16'],
    'variations': 1,
    'with_without_text': false,
    'style': 'editorial',
    'show_price': section == 'promo',
  },
  'charged_credits': 0,
};

class Fake implements CreativeBackend {
  CreativeMap? saved;
  CreativeMap? last;
  Completer<CreativePreview>? delayed;
  bool lose = false;
  int calls = 0;
  @override
  Future<CreativeReferenceCatalog> references(
    Session s,
    String brand,
    CreativeProduct product,
  ) async => CreativeReferenceCatalog.from({
    'items': [],
    'more': false,
    'private_available': true,
  });
  @override
  Future<CreativeReferenceImage> reference(
    Session s,
    String brand,
    CreativeProduct product,
    String id,
  ) async => throw const ApiFailure('Indisponível');
  @override
  Future<CreativeSnapshot> list(Session s, String brand) async =>
      CreativeSnapshot.from({
        'brand': {
          'name': 'Aurora Studio',
          'primary': '#153d30',
          'secondary': '#e4c58d',
        },
        'products': brand == 'aurora' ? items : [],
        'drafts': saved == null ? [] : [saved],
        'algorithm': {
          'provider': 'atlas',
          'model': 'google/gemini-3.1-flash-image',
          'configured': true,
        },
        'more_products': false,
        'charged_credits': 0,
      });
  @override
  Future<CreativePreview> preview(
    Session s,
    String brand,
    String id,
    String section,
  ) async {
    if (id == 'p1' && delayed != null) return delayed!.future;
    return CreativePreview.from(previewMap(id, section));
  }

  @override
  Future<CreativeDraft> save(
    Session s,
    String brand,
    CreativeMap payload,
  ) async {
    calls++;
    if (last?['operation_id'] == payload['operation_id']) {
      return CreativeDraft.from(saved!);
    }
    last = payload;
    saved = {
      'id': List.filled(40, 'd').join(),
      'revision': (payload['revision'] as int) + 1,
      'product': items.firstWhere((x) => x['id'] == payload['product_id']),
      'brief': payload['brief'],
      'state': 'private_draft',
      'charged_credits': 0,
    };
    if (lose) {
      lose = false;
      throw StateError('lost acknowledgement');
    }
    return CreativeDraft.from(saved!);
  }
}

class MediaFake extends Fake {
  bool changedMedia = false;
  final privateId = 'private:${List.filled(40, 'a').join()}';
  final missingId = 'private:${List.filled(40, 'b').join()}';
  @override
  Future<CreativeReferenceCatalog> references(
    Session s,
    String brand,
    CreativeProduct product,
  ) async => CreativeReferenceCatalog.from({
    'items': [
      {
        'id': 'catalog:${product.id}',
        'name': 'Capa Kit Ritual',
        'source': 'catalog',
      },
      {'id': privateId, 'name': 'Vela Botânica · Galeria', 'source': 'private'},
      {'id': missingId, 'name': 'Arquivo antigo', 'source': 'private'},
    ],
    'more': false,
    'private_available': true,
  });
  @override
  Future<CreativeReferenceImage> reference(
    Session s,
    String brand,
    CreativeProduct product,
    String id,
  ) async {
    if (id == missingId) throw const ApiFailure('Arquivo não disponível');
    final catalog = id.startsWith('catalog:');
    final bytes = File(
      'test/fixtures/creative_ref_${catalog ? 'a' : 'b'}.webp',
    ).readAsBytesSync();
    final sha = List.filled(
      64,
      catalog ? (changedMedia ? 'c' : 'a') : 'b',
    ).join();
    return CreativeReferenceImage.from({
      'id': id,
      'sha256': sha,
      'base64': base64Encode(bytes),
    });
  }
}

final captureKey = GlobalKey();
Widget app(Fake api) => DesktopMenuHost(
  store: MenuMemory(),
  child: RepaintBoundary(
    key: captureKey,
    child: MaterialApp(
      theme: leadTheme(),
      debugShowCheckedModeBanner: false,
      home: CreativePage(
        session: session,
        workspace: W(),
        api: api,
        onLogout: () async {},
        qa: true,
      ),
    ),
  ),
);
Future<void> cap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_CREATIVE_CAPTURE_DIR'];
  if (dir == null) return;
  await t.pumpAndSettle();
  await t.runAsync(() async {
    final image =
        await (captureKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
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
    testWidgets('catalog editor exact responsive route ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = Fake();
      await t.pumpWidget(app(api));
      await t.pumpAndSettle();
      expect(find.text('Qual é o objetivo?'), findsOneWidget);
      if (size.width == 1440) {
        expect(find.byKey(const ValueKey('desktop-sidebar')), findsOneWidget);
      }
      await cap(t, '${size.width.toInt()}-01-objetivos');
      await tap(t, find.byKey(const ValueKey('section-promo')));
      expect(find.text('Kit Ritual Aurora'), findsOneWidget);
      await cap(t, '${size.width.toInt()}-02-catalogo');
      await tap(t, find.byKey(const ValueKey('product-p1')));
      expect(find.text('Prévia da composição'), findsOneWidget);
      await cap(t, '${size.width.toInt()}-03-editor');
      final headline = find.widgetWithText(TextFormField, 'Título');
      await t.ensureVisible(headline);
      await t.pumpAndSettle();
      await t.enterText(headline, 'Um novo ritual para sua casa');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      if (size.width < 760) {
        await cap(t, '${size.width.toInt()}-04-configuracao');
      }
      await tap(t, find.byKey(const Key('save-creative')));
      expect(api.calls, 1);
      expect(api.last?['product_id'], 'p1');
      expect(
        (api.saved?['brief'] as Map)['headline'],
        'Um novo ritual para sua casa',
      );
      expect(find.textContaining('Rascunho privado salvo'), findsOneWidget);
      await cap(t, '${size.width.toInt()}-05-salvo');
      await tap(t, find.byTooltip('Voltar'));
      await tap(t, find.byTooltip('Voltar'));
      if (size.width < 600) {
        await t.scrollUntilVisible(
          find.text('Meus rascunhos'),
          300,
          scrollable: find.byType(Scrollable).last,
        );
        await t.pumpAndSettle();
      }
      expect(find.text('Meus rascunhos'), findsOneWidget);
      await t.ensureVisible(find.text('Um novo ritual para sua casa'));
      await t.pumpAndSettle();
      await cap(t, '${size.width.toInt()}-06-biblioteca');
      await tap(t, find.text('Um novo ritual para sua casa'));
      expect(find.text('Salvar nova versão'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'late A cannot overwrite B and ambiguous save repeats operation',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = Fake()
        ..delayed = Completer<CreativePreview>()
        ..lose = true;
      await t.pumpWidget(app(api));
      await t.pumpAndSettle();
      await tap(t, find.byKey(const ValueKey('section-featured')));
      await t.tap(find.byKey(const ValueKey('product-p1')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('product-p2')));
      await t.pumpAndSettle();
      api.delayed!.complete(CreativePreview.from(previewMap('p1', 'featured')));
      await t.pumpAndSettle();
      expect(find.text('Vela Botânica'), findsWidgets);
      expect(find.text('Kit Ritual Aurora'), findsNothing);
      await tap(t, find.byKey(const Key('save-creative')));
      final op = api.last!['operation_id'];
      expect(find.text('Recuperar salvamento'), findsOneWidget);
      await tap(t, find.byKey(const Key('save-creative')));
      expect(api.calls, 2);
      expect(api.last!['operation_id'], op);
      expect(api.saved!['revision'], 1);
    },
  );
  testWidgets('horizontal artwork and exact planned count', (t) async {
    final pr = CreativePreview.from(previewMap('p1', 'promo'));
    final b = CreativeBrief.from({
      ...pr.brief.toJson(),
      'headline':
          'Uma coleção especial para transformar momentos e renovar a sua casa com estilo',
      'subheadline':
          'Um texto mais longo para verificar a composição horizontal sem ultrapassar a área disponível',
      'formats': ['1:1', '4:5', '9:16', '16:9'],
      'variations': 2,
      'with_without_text': true,
    });
    expect(b.outputs, 16);
    await t.pumpWidget(
      MaterialApp(
        theme: leadTheme(),
        home: Center(
          child: SizedBox(
            width: 300,
            height: 168.75,
            child: CreativeArt(
              name: 'Aurora Studio',
              product: pr.product,
              brief: b,
              primary: forest,
              secondary: gold,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'reference library photos and persisted main image ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = MediaFake();
        await t.pumpWidget(app(api));
        await t.pumpAndSettle();
        await tap(t, find.byKey(const ValueKey('section-promo')));
        await tap(t, find.byKey(const ValueKey('product-p1')));
        final add = find.byKey(const Key('creative-reference-picker'));
        if (add.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            add,
            280,
            scrollable: find.byType(Scrollable).last,
          );
        }
        await tap(t, add);
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await t.pumpAndSettle();
        expect(find.text('Referências visuais'), findsWidgets);
        await cap(t, '${size.width.toInt()}-01-galeria');
        await tap(t, find.byKey(const ValueKey('choose-ref-catalog:p1')));
        await t.pumpAndSettle();
        await tap(t, add);
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await t.pumpAndSettle();
        await tap(t, find.byKey(ValueKey('choose-ref-${api.privateId}')));
        await t.pumpAndSettle();
        expect(find.text('2/3'), findsOneWidget);
        await cap(t, '${size.width.toInt()}-02-referencias');
        if (size.width == 390) {
          await t.scrollUntilVisible(
            find.text('Prévia da composição'),
            -280,
            scrollable: find.byType(Scrollable).first,
          );
          await t.pumpAndSettle();
        }
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await t.pumpAndSettle();
        await cap(t, '${size.width.toInt()}-03-previa-foto');
        final artwork = t.widget<CreativeArt>(find.byType(CreativeArt));
        expect(artwork.photo, isNotNull);
        await tap(t, find.byKey(const Key('save-creative')));
        expect((api.saved!['brief'] as Map)['references'].length, 2);
        expect(
          (api.saved!['brief'] as Map)['references'][0]['id'],
          'catalog:p1',
        );
        expect(api.calls, 1);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await cap(t, '${size.width.toInt()}-04-salvo');
      },
    );
  }
  testWidgets('reference art variants with and without text', (t) async {
    final p = CreativePreview.from(previewMap('p1', 'promo'));
    final bytes = File('test/fixtures/creative_ref_a.webp').readAsBytesSync();
    for (final size in [
      const Size(300, 300),
      const Size(300, 169),
      const Size(250, 440),
    ]) {
      for (final hide in [false, true]) {
        await t.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: Center(
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: CreativeArt(
                  name: 'Aurora Studio',
                  product: p.product,
                  brief: p.brief,
                  primary: forest,
                  secondary: gold,
                  photo: bytes,
                  hideText: hide,
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(
          find.text('Kit Ritual Aurora'),
          hide ? findsNothing : findsOneWidget,
        );
        expect(t.takeException(), isNull);
      }
    }
  });
  testWidgets('restored image changed: blocks save until explicitly removed', (
    t,
  ) async {
    t.view.physicalSize = const Size(820, 1180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = MediaFake()..changedMedia = true;
    api.saved = {
      'id': List.filled(40, 'd').join(),
      'revision': 1,
      'product': items[0],
      'brief': {
        ...map(previewMap('p1', 'featured')['brief']),
        'references': [
          {'id': 'catalog:p1', 'sha256': List.filled(64, 'a').join()},
        ],
      },
      'state': 'private_draft',
      'charged_credits': 0,
    };
    await t.pumpWidget(app(api));
    await t.pumpAndSettle();
    await tap(t, find.byKey(const Key('creative-library')));
    await tap(t, find.text('Kit Ritual Aurora'));
    await t.pumpAndSettle();
    expect(find.text('Mudou ou indisponível'), findsOneWidget);
    final button = t.widget<FilledButton>(
      find.byKey(const Key('save-creative')),
    );
    expect(button.onPressed, isNull);
    await tap(t, find.byTooltip('Remover referência'));
    await tap(t, find.byKey(const Key('save-creative')));
    expect(api.calls, 1);
    expect((api.saved!['brief'] as Map)['references'], isNull);
  });
  test(
    'HTTP backend rejects foreign brand and late different product',
    () async {
      final backend = HttpCreativeBackend(
        origin: 'https://qa.example.invalid',
        client: MockClient(
          (req) async => http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'aurora',
              ...previewMap('p2', 'featured'),
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
      );
      await expectLater(
        backend.preview(session, 'aurora', 'p1', 'featured'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
}
