import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/privacy/api.dart';
import 'package:leadcapture_flutter/src/privacy/controller.dart';
import 'package:leadcapture_flutter/src/privacy/page.dart';

const session = Session('fixture-token', {
  'id': 'owner',
  'role': 'org',
  'account_kind': 'org',
});

class Marker implements PrivacyMarker {
  String? op;
  bool fail = false;
  @override
  Future<String?> read(String user) async => op;
  @override
  Future<void> write(String user, String operation) async {
    if (fail) throw Exception('storage');
    op = operation;
  }

  @override
  Future<void> clear(String user) async {
    op = null;
  }
}

class Api implements PrivacyBackend {
  bool lost = false, enabled = true;
  int creates = 0, withdraws = 0;
  JsonMap? row;
  PrivacySnapshot state() => PrivacySnapshot({
    'scope': 'account_org',
    'intake_enabled': enabled,
    'history_available': true,
    'requests': row == null ? [] : [row],
    'more': false,
    'automatic_deletion': false,
    'request_not_deletion': true,
  });
  @override
  Future<PrivacySnapshot> read(Session s) async => state();
  @override
  Future<PrivacyResult> create(Session s, String op, String password) async {
    creates++;
    expect(password, 'fixture-password');
    row = {
      'id': 'a' * 48,
      'operation_id': op,
      'status': 'pending',
      'revision': 1,
      'created_at': '2026-12-29T10:00:00Z',
      'updated_at': '2026-12-29T10:00:00Z',
      'request_type': 'delete_account',
      'deletion_completed': false,
    };
    if (lost) {
      lost = false;
      throw const ApiFailure('Rede indisponível.');
    }
    return PrivacyResult({'outcome': 'recorded', 'request': row});
  }

  @override
  Future<PrivacyResult> receipt(
    Session s,
    String op, {
    required bool retire,
  }) async => PrivacyResult({
    'outcome': row != null && row!['operation_id'] == op
        ? 'recorded'
        : retire
        ? 'retired'
        : 'unconfirmed',
    'request': row != null && row!['operation_id'] == op ? row : null,
  });
  @override
  Future<PrivacyResult> withdraw(
    Session s,
    PrivacyRequest r,
    String password,
  ) async {
    expect(password, 'fixture-password');
    withdraws++;
    row = {...row!, 'status': 'withdrawn', 'revision': 2};
    return PrivacyResult({'outcome': 'recorded', 'request': row});
  }
}

Future<void> tap(WidgetTester t, String text) async {
  final f = find.text(text).last;
  if (find.text(text).evaluate().isEmpty) {
    await t.scrollUntilVisible(
      find.text(text),
      240,
      scrollable: find.byType(Scrollable).last,
    );
  }
  await t.ensureVisible(f);
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  test(
    'lost reply retains only operation ID, reload recovers exactly once',
    () async {
      final api = Api()..lost = true,
          marker = Marker(),
          c = PrivacyController(session, api, marker);
      await c.initialize();
      expect(c.canCreate, true);
      await c.create('fixture-password');
      expect(marker.op, isNotNull);
      expect(privacyOp(marker.op), true);
      expect(api.creates, 1);
      c.dispose();
      final restored = PrivacyController(session, api, marker);
      await restored.initialize();
      expect(restored.canCreate, false);
      await restored.check();
      expect(marker.op, isNull);
      expect(restored.snapshot?.active?.status, 'pending');
      expect(api.creates, 1);
      await restored.withdraw('fixture-password');
      expect(api.withdraws, 1);
      expect(restored.snapshot?.active, isNull);
      expect(restored.snapshot?.requests.first.status, 'withdrawn');
      restored.dispose();
    },
  );
  test(
    'disabled pilot and failed marker prevent writes; reject deletion-completed claims',
    () async {
      final api = Api()..enabled = false,
          marker = Marker(),
          c = PrivacyController(session, api, marker);
      await c.initialize();
      await c.create('fixture-password');
      expect(api.creates, 0);
      api.enabled = true;
      await c.load();
      marker.fail = true;
      await c.create('fixture-password');
      expect(api.creates, 0);
      c.dispose();
      expect(
        () => PrivacySnapshot({
          'scope': 'account_org',
          'intake_enabled': true,
          'history_available': true,
          'requests': [],
          'more': false,
          'automatic_deletion': true,
          'request_not_deletion': true,
        }),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('public privacy and self-service protocol at ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = Api()..lost = true, marker = Marker();
      await t.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          initialRoute: '/privacidade',
          routes: {
            '/privacidade': (ctx) => const PublicPrivacyPage(),
            '/privacidade/solicitacoes': (ctx) => PrivacyAccountPage(
              session: session,
              api: api,
              marker: marker,
              onLogout: () async {},
            ),
          },
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Central de privacidade LeadCapture'), findsOneWidget);
      await tap(t, 'Entrar e gerenciar dados');
      await tap(t, 'Solicitar exclusão da conta');
      await t.enterText(
        find.widgetWithText(TextField, 'Senha atual'),
        'fixture-password',
      );
      await t.enterText(
        find.widgetWithText(TextField, 'Digite a frase de confirmação'),
        'SOLICITAR EXCLUSAO',
      );
      await t.pumpAndSettle();
      expect(api.creates, 0);
      await tap(t, 'Registrar solicitação');
      expect(api.creates, 1);
      await tap(t, 'Verificar protocolo');
      expect(api.creates, 1);
      expect(marker.op, isNull);
      await tap(t, 'Retirar solicitação');
      await t.enterText(
        find.widgetWithText(TextField, 'Senha atual'),
        'fixture-password',
      );
      await t.pumpAndSettle();
      await tap(t, 'Confirmar retirada');
      expect(api.withdraws, 1);
      expect(api.row!['status'], 'withdrawn');
      expect(api.row!['deletion_completed'], false);
      expect(t.takeException(), isNull);
    });
  }
}
