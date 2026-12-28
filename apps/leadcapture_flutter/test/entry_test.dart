import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/main.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'workspace_fixture.dart';

class MemoryStore implements SessionStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async {
    value = v;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}

class FakeBackend implements LeadBackend {
  bool fail = false;
  int loginCalls = 0;
  final session = const Session('fixture-token', {
    'id': 'qa',
    'name': 'Organização QA',
  });
  @override
  Future<List<PublicPlan>> plans() async => [];
  @override
  Future<Session> login(String email, String password) async {
    loginCalls++;
    if (fail) throw const ApiFailure('E-mail ou senha inválidos.', status: 401);
    return session;
  }

  @override
  Future<Session> verify(String token) async => session;
}

void main() {
  test(
    'plan values are taken from server; missing amounts are consultative',
    () {
      final plan = PublicPlan.fromJson({
        'slug': 'qa',
        'name': 'Fixture',
        'price_cents': 12990,
        'interval': 'monthly',
        'features': '["CRM"]',
        'limits': '{"brands":2}',
      });
      expect(plan.price, 'R\$ 129,90');
      expect(plan.period, '/mês');
      expect(plan.features, ['CRM']);
      expect(plan.limit('brands'), '2');
      final other = PublicPlan.fromJson({
        'slug': 'custom',
        'name': 'Custom',
        'price_cents': 0,
      });
      expect(other.consultation, isTrue);
    },
  );
  test('real protocol does login then verifies bearer via me', () async {
    final calls = <String>[];
    final api = HttpLeadBackend(
      client: MockClient((r) async {
        calls.add('${r.method} ${r.url.path}');
        if (r.url.path.endsWith('/login')) {
          expect(jsonDecode(r.body), {
            'email': 'qa@example.invalid',
            'password': 'fixture-pass',
          });
          expect(r.followRedirects, isFalse);
          return http.Response(
            jsonEncode({'success': true, 'token': 'fixture-token'}),
            200,
          );
        }
        expect(r.headers['Authorization'], 'Bearer fixture-token');
        return http.Response(
          jsonEncode({
            'success': true,
            'user': {'id': 'qa', 'name': 'QA'},
          }),
          200,
        );
      }),
    );
    expect(
      (await api.login(' qa@example.invalid ', 'fixture-pass')).name,
      'QA',
    );
    expect(calls, ['POST /api/auth/login', 'GET /api/auth/me']);
  });
  test(
    'rejects redirect or unverifiable session; never trusts token alone',
    () async {
      final redirect = HttpLeadBackend(
        client: MockClient((r) async => http.Response('', 302)),
      );
      await expectLater(redirect.login('qa', 'p'), throwsA(isA<ApiFailure>()));
      final bad = HttpLeadBackend(
        client: MockClient(
          (r) async => r.method == 'POST'
              ? http.Response('{"success":true,"token":"x"}', 200)
              : http.Response('{}', 401),
        ),
      );
      await expectLater(bad.login('qa', 'p'), throwsA(isA<ApiFailure>()));
    },
  );
  test(
    'fails closed on insecure origin',
    () => expect(
      () => HttpLeadBackend(origin: 'http://example.invalid'),
      throwsArgumentError,
    ),
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('landing and login fit ${size.width.toInt()}px', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = FakeBackend(), store = MemoryStore();
      await tester.pumpWidget(
        LeadCaptureApp(backend: api, store: store, workspace: FakeWorkspace()),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('O mundo inteiro pode ser sua próxima fonte de clientes.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Entrar').first);
      await tester.pumpAndSettle();
      expect(find.text('Entrar no painel'), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      expect(find.text('Administrativo'), findsNothing);
      expect(find.text('Afiliado'), findsNothing);
      await tester.ensureVisible(find.text('Outros acessos'));
      await tester.tap(find.text('Outros acessos'));
      await tester.pumpAndSettle();
      expect(find.text('Escolha seu acesso'), findsOneWidget);
      for (final role in [
        'Administrativo',
        'Afiliado',
        'Estoque',
        'Entregador',
        'Cliente',
      ]) {
        expect(find.text(role), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Fechar acessos'));
      await tester.pumpAndSettle();
      expect(find.text('Administrativo'), findsNothing);
      expect(api.loginCalls, 0);
      await tester.enterText(
        find.byType(TextFormField).first,
        'qa@example.invalid',
      );
      await tester.enterText(find.byType(TextFormField).last, 'fixture');
      final submit = find.text('Entrar na organização');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(api.loginCalls, 1);
      expect(store.value, 'fixture-token');
      expect(find.text('Olá, Organização QA'), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (size.width >= 1160) {
        await tester.tap(find.text('Conta'));
      } else {
        await tester.tap(find.byTooltip('Conta').first);
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sair'));
      await tester.pumpAndSettle();
      expect(store.value, isNull);
      expect(find.text('Entrar no painel'), findsOneWidget);
    });
  }
  testWidgets('bad credentials show recoverable error without session', (
    tester,
  ) async {
    final api = FakeBackend()..fail = true;
    final store = MemoryStore();
    await tester.pumpWidget(
      LeadCaptureApp(backend: api, store: store, workspace: FakeWorkspace()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entrar').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'qa@example.invalid',
    );
    await tester.enterText(find.byType(TextFormField).last, 'fixture');
    await tester.ensureVisible(find.text('Entrar na organização'));
    await tester.tap(find.text('Entrar na organização'));
    await tester.pumpAndSettle();
    expect(find.text('E-mail ou senha inválidos.'), findsOneWidget);
    expect(store.value, isNull);
  });
  testWidgets('saved session is checked before entering', (tester) async {
    final api = FakeBackend();
    final store = MemoryStore()..value = 'fixture-token';
    await tester.pumpWidget(
      LeadCaptureApp(backend: api, store: store, workspace: FakeWorkspace()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entrar').first);
    await tester.pumpAndSettle();
    expect(find.text('Olá, Organização QA'), findsOneWidget);
    expect(api.loginCalls, 0);
  });
  testWidgets('mobile keyboard does not hide access to submit', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final backend = FakeBackend();
    await tester.pumpWidget(
      LeadCaptureApp(
        backend: backend,
        store: MemoryStore(),
        workspace: FakeWorkspace(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entrar').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'qa@example.invalid',
    );
    await tester.enterText(find.byType(TextFormField).last, 'fixture');
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Entrar na organização'));
    await tester.tap(find.text('Entrar na organização'));
    await tester.pumpAndSettle();
    expect(backend.loginCalls, 1);
    expect(find.text('Olá, Organização QA'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
