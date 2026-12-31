import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/api.dart';
import 'package:leadcapture_flutter/src/affiliate_portal_commerce/page.dart';

class FakeCommerce implements AffiliatePortalApi {
  int saves = 0;
  bool loseResponse = false;
  Map<String, dynamic>? saved;
  Map<String, dynamic>? submitted;
  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) async {
    if (path.contains('/receipt/')) return {'draft': saved};
    if (path == '/native-drafts') {
      return {
        'drafts': [if (saved != null) saved],
      };
    }
    if (path.endsWith('/catalog')) {
      return {
        'success': true,
        'products': [
          {
            'id': 'prod1',
            'name': 'Kit Aurora',
            'price': 120,
            'promo_price': 100,
            'unit': 'unidade',
          },
        ],
        'more': false,
      };
    }
    if (path.endsWith('/orders')) {
      return {
        'success': true,
        'summary': {
          'total': 2,
          'open': 1,
          'awaiting': 1,
          'completed': 1,
          'order_value': 700,
        },
        'orders': [
          {
            'id': 'order-alpha',
            'total': 600,
            'status': 'entregue',
            'payment_method': 'pix',
            'created_at': '2026-12-30',
            'items_count': 1,
            'items': [
              {'nome': 'Kit Aurora', 'quantidade': 2, 'valor_total': 600},
            ],
          },
        ],
        'more': false,
      };
    }
    return {
      'success': true,
      'available': 130,
      'pending': 50,
      'reserved': 20,
      'paid': 100,
      'approved': 250,
      'accumulated': 380,
      'attributed_value': 1700,
      'conversions': 8,
      'clicks': 120,
      'orders_in_progress': 2,
      'has_pix': true,
      'min_withdrawal': 50,
      'payment_days': 15,
      'commission': {'mode': 'percentage', 'value': 10},
      'payouts': [
        {
          'id': 'p1',
          'amount': 100,
          'status': 'paid',
          'created_at': '2026-12-29',
        },
      ],
      'sales': [
        {
          'id': 'sale1',
          'order_total': 500,
          'commission_amount': 50,
          'created_at': '2026-12-28',
          'order_status': 'delivered',
          'commission_status': 'approved',
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> saveDraft(
    String kind,
    Map<String, dynamic> payload, {
    required String operationId,
    String? revision,
  }) async {
    expect(kind, 'commerce_order');
    saves++;
    submitted = payload;
    saved = {
      'id': 'draft1',
      'operation_id': operationId,
      'revision': 'rev1',
      'payload': payload,
      'updated_at': '2026-12-31',
    };
    if (loseResponse) {
      loseResponse = false;
      throw StateError('lost ACK');
    }
    return {'draft': saved};
  }
}

final screen = GlobalKey();
Widget app(FakeCommerce api, String route) => MaterialApp(
  theme: ThemeData(
    colorSchemeSeed: const Color(0xff146c53),
    useMaterial3: true,
    fontFamily: "Inter",
  ),
  home: RepaintBoundary(
    key: screen,
    child: Scaffold(
      backgroundColor: const Color(0xfff4f7f5),
      body: AffiliateCommercePage(api: api, route: route, navigate: (_) {}),
      bottomNavigationBar: const ColoredBox(
        color: Color(0xffe3ece6),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 7, horizontal: 16),
          child: Text(
            'QA · Dados fictícios · Sem transações reais',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    ),
  ),
);
Future<void> snap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_AFFILIATE_COMMERCE_CAPTURE_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    final rb =
        screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await rb.toImage(pixelRatio: 1.5);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    img.dispose();
  });
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final inter = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
    await inter.load();
    final font = Platform.environment['LC_MATERIAL_ICONS'];
    if (font != null) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(
          Future.value(ByteData.sublistView(File(font).readAsBytesSync())),
        );
      await loader.load();
    }
  });
  for (final width in [390.0, 820.0, 1440.0]) {
    testWidgets('five commerce pages fit width $width', (t) async {
      t.view.physicalSize = Size(
        width,
        width == 390
            ? 844
            : width == 820
            ? 1180
            : 1000,
      );
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeCommerce();
      for (final route in [
        'resumo',
        'vendas',
        'comissoes',
        'saques',
        'pagamentos',
      ]) {
        await t.pumpWidget(app(api, route));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: route);
        await snap(t, 'commerce-${width.toInt()}-$route');
      }
    });
  }
  testWidgets(
    'prepare order with exact payload and recover a lost acknowledgement',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeCommerce()..loseResponse = true;
      await t.pumpWidget(app(api, 'vendas'));
      await t.pumpAndSettle();
      await tap(t, find.text('Novo pedido • rascunho'));
      await tap(t, find.byTooltip('Adicionar unidade'));
      await tap(t, find.byTooltip('Adicionar unidade'));
      await tap(t, find.text('Continuar'));
      await tap(t, find.text('Cartão'));
      await tap(t, find.text('Continuar'));
      await tap(t, find.text('Salvar rascunho'));
      await tap(t, find.text('Confirmar rascunho'));
      expect(api.saves, 1);
      expect(api.submitted, {
        'items': [
          {'product_id': 'prod1', 'quantity': 2},
        ],
        'payment_method': 'card',
      });
      await tap(t, find.text('Consultar recibo'));
      expect(
        find.text('Rascunho salvo. Nenhum pedido foi criado.'),
        findsOneWidget,
      );
      expect(api.saves, 1);
      await tap(t, find.text('Concluir'));
      expect(find.text('Rascunho draft1'), findsOneWidget);
    },
  );
  test('typed Pix never inferred, checks CPF, alphanumeric CNPJ and UUID', () {
    expect(
      validateAffiliatePix(AffiliatePixType.cpf, '529.982.247-25'),
      isNull,
    );
    expect(
      validateAffiliatePix(AffiliatePixType.cpf, '529.982.247-26'),
      isNotNull,
    );
    expect(
      validateAffiliatePix(AffiliatePixType.cnpj, '04.252.011/0001-10'),
      isNull,
    );
    expect(
      validateAffiliatePix(AffiliatePixType.cnpj, '12.ABC.345/01DE-35'),
      isNull,
    );
    expect(
      validateAffiliatePix(
        AffiliatePixType.random,
        '123e4567-e89b-12d3-a456-426655440000',
      ),
      isNull,
    );
    expect(
      validateAffiliatePix(
        AffiliatePixType.phone,
        '123e4567-e89b-12d3-a456-426655440000',
      ),
      isNotNull,
    );
    expect(
      validateAffiliatePix(AffiliatePixType.phone, '+5561912345678'),
      isNull,
    );
  });
  testWidgets('withdrawal preview does not submit financial request', (
    t,
  ) async {
    final api = FakeCommerce();
    await t.pumpWidget(app(api, 'saques'));
    await t.pumpAndSettle();
    final f = find.byType(TextField);
    await t.ensureVisible(f);
    await t.enterText(f, '150');
    await tap(t, find.text('Conferir valor'));
    expect(find.text('Saldo indicativo insuficiente.'), findsOneWidget);
    await t.enterText(f, '80');
    await tap(t, find.text('Conferir valor'));
    expect(
      find.textContaining('Não solicitada nem transferida.'),
      findsOneWidget,
    );
    expect(api.saves, 0);
  });
}
