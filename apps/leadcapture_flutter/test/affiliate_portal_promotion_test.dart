import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/api.dart';
import 'package:leadcapture_flutter/src/affiliate_portal_promotion/page.dart';

class Fake implements AffiliatePortalApi {
  final calls = <String>[];
  final writes = <Map<String, dynamic>>[];
  Map<String, dynamic>? receipt;
  bool failSave = false, failAnalytics = false;
  static const url = 'https://loja.example/catalogo/aurora/?ref=QA&cupom=TESTE';
  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) async {
    calls.add('$path:${query ?? {}}');
    switch (path) {
      case '/native-promotion/context':
        return {
          'brand_name': 'Aurora Atelier',
          'code': 'QA',
          'coupon_code': 'TESTE',
          'programs': [
            {'id': 'program-one', 'name': 'Parceiros Aurora'},
          ],
          'links': {
            'catalog_url': url,
            'short_url': 'https://loja.example/afiliado/QA',
          },
        };
      case '/native-promotion/materials':
        return {
          'materials': [
            {
              'id': 'material1',
              'type': 'image',
              'title': 'Coleção de verão',
              'category': 'Campanha',
              'channel': 'instagram',
              'copy_text': 'Conheça a nova coleção.',
            },
            {
              'id': 'video1',
              'type': 'video',
              'title': 'Demonstração de produto',
              'category': 'Produto',
              'channel': 'geral',
            },
          ],
        };
      case '/native-promotion/products':
        return {
          'products': [
            {
              'id': 'listing1',
              'draft_product_id': 'prod1',
              'name': 'Kit Aurora Essencial',
              'description': 'Curadoria para seu dia a dia.',
              'category': 'Cuidados',
              'price_cents': 8900,
              'currency': 'BRL',
              'has_guide': true,
              'product_url':
                  'https://loja.example/catalogo/aurora/produto/kit?ref=QA',
            },
            {
              'id': 'listing2',
              'draft_product_id': 'prod2',
              'name': 'Necessaire Botânica',
              'category': 'Acessórios',
              'price_cents': 5400,
              'currency': 'BRL',
              'has_guide': false,
              'product_url':
                  'https://loja.example/catalogo/aurora/produto/necessaire?ref=QA',
            },
          ],
        };
      case '/native-promotion/products/listing1/guide':
        return {
          'guide': {
            'headline': 'Venda pelo benefício',
            'summary': 'Demonstre a curadoria.',
            'strong_points': ['Materiais selecionados'],
            'how_to_sell': ['Apresente o catálogo'],
            'tips': ['Confirme o estoque'],
            'pitch_ideas': ['Veja a seleção oficial'],
            'keywords': ['curadoria'],
            'objections': [
              {'objection': 'Como comprar?', 'response': 'Confira a vitrine.'},
            ],
          },
        };
      case '/native-promotion/analytics':
        if (failAnalytics) throw StateError('offline');
        return {
          'clicks_period': 42,
          'attributed_sales': 3,
          'conversion_rate': 3 / 42,
          'series': [
            {'day': '2026-12-29', 'clicks': 14},
            {'day': '2026-12-30', 'clicks': 28},
          ],
          'by_type': [
            {'link_type': 'catalog', 'clicks': 30},
            {'link_type': 'product', 'clicks': 12},
          ],
        };
      case '/native-promotion/qr':
        return {
          'url': url,
          'matrix': const [
            '111111100010010000111101001111111',
            '100000100111111110001010101000001',
            '101110101100110010011101001011101',
            '101110101110101010010011101011101',
            '101110101111110100001101101011101',
            '100000101110111111100110001000001',
            '111111101010101010101010101111111',
            '000000001111101100001110100000000',
            '101111100110111101000010101111100',
            '001100000110000010110111101101101',
            '100101100010100111101000000010110',
            '111010000110101010001110101011101',
            '000101100100000100001010110011000',
            '111000001101001110001010001001011',
            '100011100100001000101100011011010',
            '100110000001001010001100111011100',
            '001101111100010001010010110111001',
            '111001000101011010011101001101111',
            '010110111100000110000110110110110',
            '010000001010110010101111110111110',
            '100011101101111010011011010011010',
            '100100000010110100110110001100101',
            '101101100000010110001100011010010',
            '100001011110001100101110000011100',
            '100011101001000101010011111110001',
            '000000001111001010111100100010111',
            '111111100010010100000101101010110',
            '100000101111010110000101100011110',
            '101110101001111000100010111111000',
            '101110101100010110111001010010111',
            '101110101001011000101111001101100',
            '100000100110100010011111010010100',
            '111111101010010001011010101100010',
          ],
        }; // QR generated with bundled encoder for synthetic URL.
      case '/native-drafts':
        return {
          'drafts': receipt == null ? [] : [receipt],
        };
      default:
        if (path.startsWith('/native-drafts/receipt/') && receipt != null) {
          return {'draft': receipt};
        }
        throw StateError('unexpected path');
    }
  }

  @override
  Future<Map<String, dynamic>> saveDraft(
    String kind,
    Map<String, dynamic> payload, {
    required String operationId,
    String? revision,
  }) async {
    writes.add({...payload, 'operation_id': operationId});
    receipt = {
      'kind': kind,
      'payload': payload,
      'id': 'draft1',
      'revision': 'revision-123456789',
      'operation_id': operationId,
    };
    if (failSave) throw StateError('ACK lost');
    return {'draft': receipt};
  }
}

final key = GlobalKey();
Future<void> mount(WidgetTester t, Fake f, String route, double width) async {
  t.view.physicalSize = Size(width, 960);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff246f71)),
          fontFamily: 'Inter',
        ),
        home: Scaffold(
          body: AffiliatePromotionPage(
            api: f,
            route: route,
            navigate: (_) {},
            key: ValueKey(route),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> cap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_AFFILIATE_PROMOTION_CAPTURES'];
  if (dir == null) return;
  await t.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject() as RenderRepaintBoundary)
            .toImage(pixelRatio: 1.25);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> tapVisible(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.tap(f.first);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final f = Platform.environment['LC_MATERIAL_ICONS'];
    if (f != null) {
      final bytes = await File(f).readAsBytes();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  for (final width in [390.0, 820.0, 1440.0]) {
    for (final route in ['divulgacao', 'materiais', 'links', 'produtos']) {
      testWidgets('$route at ${width.toInt()}', (t) async {
        final f = Fake();
        await mount(t, f, route, width);
        expect(t.takeException(), isNull);
        expect(find.byType(AffiliatePromotionPage), findsOneWidget);
        await cap(t, '$route-${width.toInt()}');
        expect(f.writes, isEmpty);
        expect(f.calls.where((e) => e.contains('/materials/library')), isEmpty);
      });
    }
  }
  testWidgets(
    'material manual studio saves enums and references only; lost ACK recovery no resend',
    (t) async {
      final f = Fake()..failSave = true;
      await mount(t, f, 'materiais', 820);
      await tapVisible(t, find.text('Abrir Studio'));
      expect(find.text('Studio de divulgação'), findsOneWidget);
      await cap(t, 'studio-820');
      await tapVisible(t, find.text('Salvar configuração'));
      expect(f.writes.single['material_id'], 'material1');
      expect(f.writes.single.keys.toSet(), {
        'kit',
        'purpose',
        'material_id',
        'operation_id',
      });
      await tapVisible(t, find.text('Consultar recibo'));
      expect(f.writes.length, 1);
      expect(find.text('Recibo recuperado, sem novo envio.'), findsOneWidget);
    },
  );
  testWidgets('links period and explicit local QR; no false zero on outage', (
    t,
  ) async {
    final f = Fake();
    await mount(t, f, 'links', 820);
    final qrButtons = t
        .widgetList<OutlinedButton>(
          find.ancestor(
            of: find.text('Ver QR'),
            matching: find.byWidgetPredicate((w) => w is OutlinedButton),
          ),
        )
        .toList();
    expect(qrButtons.length, 2);
    expect(qrButtons.first.onPressed, isNotNull);
    expect(qrButtons.last.onPressed, isNull);
    await tapVisible(t, find.text('Ver QR').first);
    expect(find.text('QR rastreável'), findsOneWidget);
    await cap(t, 'qr-820');
    await tapVisible(t, find.text('Fechar'));
    await tapVisible(t, find.text('Análise'));
    expect(find.text('42'), findsOneWidget);
    f.failAnalytics = true;
    await tapVisible(t, find.text('7 dias'));
    expect(
      find.text('Análise indisponível. Não há confirmação dos números.'),
      findsOneWidget,
    );
    expect(find.text('42'), findsNothing);
    expect(f.writes, isEmpty);
  });
  testWidgets(
    'guide fetch uses visible listing, draft stores canonical commerce product id',
    (t) async {
      final f = Fake();
      await mount(t, f, 'produtos', 820);
      await tapVisible(t, find.text('Guia de venda'));
      expect(find.text('Venda pelo benefício'), findsOneWidget);
      await cap(t, 'guide-820');
      await tapVisible(t, find.text('Preparar divulgação'));
      await tapVisible(t, find.text('Salvar configuração'));
      expect(f.writes.single['product_id'], 'prod1');
      expect(
        f.calls.any(
          (v) => v.startsWith('/native-promotion/products/listing1/guide'),
        ),
        isTrue,
      );
    },
  );
  testWidgets('program links are preview only', (t) async {
    final f = Fake();
    await mount(t, f, 'links', 820);
    await tapVisible(t, find.text('Parceiros Aurora'));
    for (final b in t.widgetList<FilledButton>(
      find.widgetWithText(FilledButton, 'Copiar link'),
    )) {
      expect(b.onPressed, isNull);
    }
    for (final b in t.widgetList<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Ver QR'),
    )) {
      expect(b.onPressed, isNull);
    }
    expect(f.calls.any((v) => v.contains('program_id: program-one')), isTrue);
  });
}
