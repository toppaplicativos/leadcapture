import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/affiliates/api.dart';
import 'package:leadcapture_flutter/src/affiliates/controller.dart';
import 'package:leadcapture_flutter/src/affiliates/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});
JsonMap item(String kind) => switch (kind) {
  'network' => {
    'id': 'a1',
    'title': 'Marina QA',
    'status': 'active',
    'region': 'CE',
    'city': 'Fortaleza',
    'code': 'marina',
    'coupon_code': 'MARINA10',
    'clicks': 120,
    'sales': 3,
    'commission_cents': 2714,
    'commission_mode': 'percentage',
    'commission_value': '10.0000',
    'rank': 1,
  },
  'programs' => {
    'id': 'p1',
    'title': 'Parceiros Aurora',
    'status': 'active',
    'description': 'Programa QA',
    'commission_mode': 'percentage',
    'commission_value': '10.0000',
    'cookie_days': 30,
    'min_withdrawal_cents': 5000,
    'payment_days': 15,
    'accept_applications': true,
    'auto_approve': false,
    'marketplace_visible': true,
  },
  'applications' => {
    'id': 'app1',
    'title': 'Lucas QA',
    'status': 'pending',
    'program_title': 'Parceiros Aurora',
    'identity_confirmed': true,
    'created_at': '2026-12-29T12:00Z',
  },
  'sales' => {
    'id': 'sale1',
    'title': 'Marina QA',
    'affiliate_id': 'a1',
    'commission_status': 'approved',
    'order_id': 'ord1',
    'order_total_cents': 12345,
    'commission_cents': 1234,
    'recorded_order_status': 'paid',
    'canonical_status': 'estornado',
    'order_evidence': 'cancel_or_refund_recorded',
    'review_required': true,
  },
  _ => {
    'id': 'pay1',
    'title': 'Marina QA',
    'status': 'requested',
    'amount_cents': 5050,
    'paid_at': null,
    'created_at': '2026-12-29T12:00Z',
    'review_required': false,
  },
};

class AffiliateApi implements AffiliateBackend {
  int writes = 0;
  bool lose = false;
  JsonMap? last;
  final notes = <String, JsonMap>{};
  final receipts = <String, AffiliateReviewReceipt>{};
  @override
  Future<AffiliateSummary> summary(Session s, String b) async =>
      AffiliateSummary({
        'sources': {for (final k in affiliateKinds.keys) k: 'available'},
        'network': {'total': 1, 'active': 1},
        'programs': {'total': 1, 'active': 1},
        'applications': {'total': 1, 'pending': 1, 'excluded': 0},
        'sales': {
          'total': 1,
          'placed_cents': 12345,
          'pending_cents': 0,
          'approved_cents': 1234,
          'cancelled_cents': 0,
          'unknown_count': 0,
          'excluded': 1,
          'settled_net_cents': null,
        },
        'payouts': {
          'total': 1,
          'requested_cents': 5050,
          'processing_cents': 0,
          'marked_paid_cents': 0,
          'excluded': 0,
        },
        'currency_basis': 'legacy_brl_not_recorded_per_entry',
        'financial_actions_enabled': false,
        'review_enabled': true,
      });
  @override
  Future<AffiliatePageData> list(
    Session s,
    String b,
    String k,
    int offset,
  ) async => AffiliatePageData({
    'kind': k,
    'items': b == 'brand-a' ? [item(k)] : [],
    'source_state': 'available',
    'more': false,
  });
  @override
  Future<AffiliateDetail> detail(
    Session s,
    String b,
    String k,
    String id,
  ) async => AffiliateDetail({
    'kind': k,
    'item': item(k),
    'financial_actions_enabled': false,
    'review_enabled': true,
    'entity_revision': 'a' * 64,
    'review': notes[id],
    if (k == 'applications') 'application_note': 'Quero conhecer o programa.',
    if (k == 'network')
      'enrollments': {
        'available': true,
        'more': false,
        'items': [
          {'id': 'e1', 'title': 'Parceiros Aurora', 'status': 'active'},
        ],
      },
    if (k == 'programs')
      for (final n in ['offers', 'steps', 'trainings'])
        n: {
          'available': true,
          'more': false,
          'items': [
            {
              'id': 'x',
              'title': 'Registro QA',
              'type': 'orientation',
              'enabled': true,
            },
          ],
        },
  });
  @override
  Future<AffiliateReviewReceipt> save(Session s, String b, JsonMap body) async {
    writes++;
    last = body;
    expect(b, 'brand-a');
    expect(body['confirm'], true);
    expect(body['entity_revision'], 'a' * 64);
    final op = body['operation_id'] as String;
    if (receipts[op] != null) return receipts[op]!;
    final rev = (body['revision'] as int) + 1;
    notes[body['id']] = {
      'revision': rev,
      'disposition': body['disposition'],
      'note': body['note'],
      'stale': false,
      'updated_at': '2026-12-29T12:00Z',
    };
    final r = AffiliateReviewReceipt({
      'operation_id': op,
      'kind': body['kind'],
      'id': body['id'],
      'revision': rev,
    });
    receipts[op] = r;
    if (lose) {
      lose = false;
      throw const ApiFailure('Resposta perdida');
    }
    return r;
  }

  @override
  Future<AffiliateReviewReceipt?> receipt(
    Session s,
    String b,
    String op,
  ) async => receipts[op];
}

Future<void> tap(WidgetTester t, String text, {Finder? scrollable}) async {
  final base = find.text(text);
  if (base.evaluate().isEmpty && scrollable != null) {
    await t.scrollUntilVisible(base, 240, scrollable: scrollable);
  }
  final f = base.first;
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  test(
    'money exact and note receipt recovery; no scope crossing or canonical approval',
    () async {
      expect(affiliateMoney(12345), 'R\$ 123,45');
      expect(affiliateMoney(-123456), '-R\$ 1.234,56');
      expect(commissionLabel('percentage', '10.0000'), '10%');
      final api = AffiliateApi()..lose = true,
          c = AffiliateController(session, FakeWorkspace(), api);
      await c.initialize();
      await c.selectKind('sales');
      await c.open(c.items.first);
      c.edit(
        disposition: 'needs_evidence',
        note: 'Conferir estorno antes de decidir.',
      );
      await c.save();
      expect(c.pending, isNotNull);
      expect(api.writes, 1);
      await c.initialize(const BrandChoice('brand-b', 'Outra'));
      expect(c.brand!.id, 'brand-a');
      await c.reconcile();
      expect(c.pending, isNull);
      expect(api.writes, 1);
      expect(c.detail!.review!.revision, 1);
      expect(c.detail!.item.status, 'approved');
      c.close();
      await c.initialize(const BrandChoice('brand-b', 'Outra'));
      expect(c.items, isEmpty);
      expect(c.detail, isNull);
      c.dispose();
    },
  );
  test(
    'API rejects unsafe financial capability and mismatched scope',
    () async {
      final api = HttpAffiliateBackend(
        origin: 'https://example.invalid',
        client: MockClient(
          (r) async => http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'other',
              'financial_actions_enabled': true,
            }),
            200,
          ),
        ),
      );
      await expectLater(
        api.summary(session, 'brand-a'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('network, program and financial review at ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = AffiliateApi();
      await t.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: AffiliatesPage(
            session: session,
            workspace: FakeWorkspace(),
            api: api,
            onLogout: () async {},
          ),
        ),
      );
      await t.pumpAndSettle();
      await tap(t, 'Marina QA');
      expect(find.text('Perfil registrado'), findsOneWidget);
      await tap(t, 'Programas');
      await tap(t, 'Parceiros Aurora');
      expect(find.text('Regras do programa'), findsOneWidget);
      await tap(t, 'Vendas');
      await tap(
        t,
        'Marina QA',
        scrollable: find
            .descendant(
              of: find.byKey(const Key('affiliate-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Comissão e pedido'), findsOneWidget);
      expect(find.text('Cancelamento/estorno registrado'), findsOneWidget);
      final note = find.widgetWithText(TextFormField, 'Anotação interna');
      if (note.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          note,
          260,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('affiliate-detail')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
      }
      await t.ensureVisible(note);
      await t.enterText(note, 'Conferir estorno antes de decidir.');
      await t.pumpAndSettle();
      await tap(t, 'Salvar anotação');
      expect(find.text('Salvar anotação interna?'), findsOneWidget);
      expect(api.writes, 0);
      await tap(t, 'Confirmar anotação');
      expect(api.writes, 1);
      expect(api.notes['sale1']!['revision'], 1);
      expect(t.takeException(), isNull);
    });
  }
}
