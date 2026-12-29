import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/store_settings/coupons.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';

const _session = Session('qa-token', {'id': 'owner', 'name': 'QA'});
JsonMap fixture({String code = 'BEMVINDO10', bool managed = false}) => {
  'id': code,
  'code': code,
  'description': 'Primeira compra',
  'discount_type': 'percentage',
  'discount_value': 10,
  'min_subtotal': 50,
  'max_discount_cap': 20,
  'applies_to': 'all',
  'applies_to_ids': [],
  'starts_at': null,
  'expires_at': null,
  'usage_limit_total': 100,
  'usage_limit_per_customer': null,
  'used_count': 24,
  'redemptions': 24,
  'active': true,
  'status': 'active',
  'restriction': managed ? 'managed' : null,
  'can_edit': !managed,
  'checkout': managed ? 'legacy' : 'native_simple',
  'revision': 'a' * 64,
};

class FakeCoupons implements NativeCouponBackend {
  bool enabled = true;
  String? brand;
  JsonMap? last;
  int loads = 0, disables = 0;
  final rows = [fixture(), fixture(code: 'AFILIADO', managed: true)];
  @override
  Future<JsonMap> list(Session s, String b) async {
    brand = b;
    loads++;
    return {
      'success': true,
      'brand_id': b,
      'mutation_enabled': enabled,
      'coupons': rows,
      'products': [
        {'id': 'kit', 'name': 'Kit QA'},
      ],
      'truncated': false,
      'products_truncated': false,
    };
  }

  @override
  Future<JsonMap> create(Session s, String b, JsonMap body) async {
    brand = b;
    last = body;
    return {'coupon': fixture(code: object(body['coupon'])['code'])};
  }

  @override
  Future<JsonMap> update(Session s, String b, String id, JsonMap body) async {
    brand = b;
    last = body;
    return {'coupon': fixture(code: id)};
  }

  @override
  Future<JsonMap> disable(Session s, String b, String id, JsonMap body) async {
    brand = b;
    last = body;
    disables++;
    return {'coupon': fixture(code: id)};
  }
}

Future<void> mount(
  WidgetTester t,
  FakeCoupons backend,
  double w,
  double h, {
  String brand = 'a',
}) async {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  addTearDown(() => t.view.resetPhysicalSize());
  addTearDown(() => t.view.resetDevicePixelRatio());
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: NativeCouponPanel(
            session: _session,
            brandId: brand,
            backend: backend,
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('coupon list and editor responsive ${size.width}', (t) async {
      final api = FakeCoupons();
      await mount(t, api, size.width, size.height);
      expect(find.text('BEMVINDO10'), findsOneWidget);
      expect(find.byTooltip('Editar cupom'), findsOneWidget);
      expect(find.text('Gerenciado por integração'), findsOneWidget);
      await t.tap(find.text('Novo cupom'));
      await t.pumpAndSettle();
      expect(find.text('Código promocional'), findsOneWidget);
      expect(find.text('Salvar cupom'), findsOneWidget);
      expect(t.takeException(), isNull);
      final code = find.widgetWithText(TextFormField, 'Código promocional');
      await t.enterText(code, 'NATAL20');
      final discount = find.widgetWithText(TextFormField, 'Desconto');
      await t.ensureVisible(discount);
      await t.enterText(discount, '20');
      await t.pumpAndSettle();
      await t.tap(find.text('Salvar cupom'));
      await t.pumpAndSettle();
      expect(api.last?['operation_id'], matches(RegExp(r'^[a-f0-9-]{36}$')));
      expect(object(api.last!['coupon'])['discount_value'], 20);
      expect(api.brand, 'a');
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('read only and scoped disable confirmation', (t) async {
    final api = FakeCoupons()..enabled = false;
    await mount(t, api, 820, 1180);
    expect(find.byTooltip('Editar cupom'), findsNothing);
    expect(find.byTooltip('Desativar cupom'), findsNothing);
    expect(find.textContaining('Consulta disponível'), findsOneWidget);
    api.enabled = true;
    await t.tap(find.byTooltip('Atualizar cupons'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byTooltip('Desativar cupom'));
    await t.tap(find.byTooltip('Desativar cupom'));
    await t.pumpAndSettle();
    expect(find.text('Desativar BEMVINDO10?'), findsOneWidget);
    await t.tap(find.text('Desativar'));
    await t.pumpAndSettle();
    expect(api.disables, 1);
    expect(api.last?['confirm'], true);
    expect(api.last?['revision'], 'a' * 64);
  });
}
