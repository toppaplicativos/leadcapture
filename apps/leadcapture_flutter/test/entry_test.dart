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

class FailedWriteStore extends MemoryStore {
  FailedWriteStore({this.partial = true});
  final bool partial;
  @override
  Future<void> write(String v) async {
    // A storage layer can write before failing its completion callback.
    if (partial) value = v;
    throw StateError('synthetic secure storage error');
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
  final recoveryToken = List.filled(64, 'b').join();
  const recoveryUser = {
    'id': 'qa',
    'name': 'Preview QA',
    'recovery_session': true,
  };
  http.Response issued() => http.Response(
    jsonEncode({'success': true, 'token': recoveryToken, 'user': recoveryUser}),
    200,
  );
  http.Response verified() =>
      http.Response(jsonEncode({'success': true, 'user': recoveryUser}), 200);

  test(
    'recovery interruption retries only verification of the same received token',
    () async {
      final calls = <String>[];
      var verifies = 0;
      final api = HttpLeadBackend(
        client: MockClient((r) async {
          calls.add('${r.method} ${r.url.path}');
          if (r.url.path.endsWith('/login')) return issued();
          expect(r.headers['Authorization'], 'Bearer $recoveryToken');
          expect(r.url.path, '/api/auth/me');
          return ++verifies == 1 ? http.Response('{}', 503) : verified();
        }),
      );
      final s = await api.login('qa@example.invalid', 'fixture');
      expect(s.token, recoveryToken);
      expect(s.user['recovery_session'], true);
      expect(calls, [
        'POST /api/auth/login',
        'GET /api/auth/me',
        'GET /api/auth/me',
      ]);
    },
  );

  for (final code in [401, 503]) {
    test(
      'unverified recovery $code is abandoned without another password exchange',
      () async {
        final calls = <String>[];
        final api = HttpLeadBackend(
          client: MockClient((r) async {
            calls.add(r.url.path);
            if (r.url.path.endsWith('/login')) return issued();
            expect(r.headers['Authorization'], 'Bearer $recoveryToken');
            if (r.url.path.endsWith('/logout')) {
              expect(r.body, isEmpty);
              return http.Response('{"success":true,"revoked":true}', 200);
            }
            return http.Response('{}', code);
          }),
        );
        await expectLater(
          api.login('qa@example.invalid', 'fixture'),
          throwsA(
            isA<ApiFailure>().having(
              (e) => e.message,
              'message',
              contains('encerrada no servidor'),
            ),
          ),
        );
        expect(calls, [
          '/api/auth/login',
          '/api/auth/me',
          if (code == 503) '/api/auth/me',
          '/api/auth/logout',
        ]);
      },
    );
  }
  test(
    'uncertain password response is not automatically repeated; issuance 429 is distinct',
    () async {
      var calls = 0;
      final lost = HttpLeadBackend(
        client: MockClient((r) async {
          calls++;
          expect(r.url.path, '/api/auth/login');
          throw http.ClientException('synthetic disconnected');
        }),
      );
      await expectLater(
        lost.login('qa@example.invalid', 'fixture'),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.message,
            'message',
            contains('senha não foi reenviada'),
          ),
        ),
      );
      expect(calls, 1);
      for (final code in ['session_limit_or_changed', 'rate_limited']) {
        final api = HttpLeadBackend(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({'success': false, 'error': code}),
              429,
            ),
          ),
        );
        await expectLater(
          api.login('qa@example.invalid', 'fixture'),
          throwsA(
            isA<ApiFailure>().having(
              (e) => e.message,
              'message',
              contains(
                code == 'session_limit_or_changed'
                    ? 'Confira as sessões'
                    : 'Muitas tentativas',
              ),
            ),
          ),
        );
      }
    },
  );

  for (final (online, existing) in [
    (true, false),
    (false, false),
    (true, true),
  ]) {
    testWidgets(
      'recovery storage failure preserves unrelated token and reports revocation: $online/$existing',
      (t) async {
        t.view.physicalSize = const Size(390, 844);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final oldToken = List.filled(64, 'a').join();
        final store = FailedWriteStore(partial: !existing);
        if (existing) store.value = oldToken;
        final calls = <String>[];
        final api = HttpLeadBackend(
          client: MockClient((r) async {
            calls.add(r.url.path);
            if (r.url.path == '/api/public/plans') {
              return http.Response('{"plans":[]}', 200);
            }
            if (r.url.path.endsWith('/login')) return issued();
            if (r.url.path == '/api/auth/me' &&
                r.headers['Authorization'] == 'Bearer $oldToken') {
              // Initially inaccessible unrelated saved session.
              return http.Response('{}', 503);
            }
            expect(r.headers['Authorization'], 'Bearer $recoveryToken');
            if (r.url.path.endsWith('/logout')) {
              return online
                  ? http.Response('{"success":true,"revoked":true}', 200)
                  : http.Response('{}', 503);
            }
            expect(r.url.path, '/api/auth/me');
            return verified();
          }),
        );
        await t.pumpWidget(
          LeadCaptureApp(
            backend: api,
            store: store,
            workspace: FakeWorkspace(),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Entrar').first);
        await t.pumpAndSettle();
        await t.enterText(
          find.byType(TextFormField).first,
          'qa@example.invalid',
        );
        await t.enterText(find.byType(TextFormField).last, 'fixture');
        await t.ensureVisible(find.text('Entrar na organização'));
        await t.tap(find.text('Entrar na organização'));
        await t.pumpAndSettle();
        expect(store.value, existing ? oldToken : isNull);
        expect(find.text('Entrar no painel'), findsOneWidget);
        expect(
          find.textContaining(
            online
                ? 'foi encerrada no servidor'
                : 'encerramento no servidor não foi confirmado',
          ),
          findsOneWidget,
        );
        expect(calls.where((p) => p == '/api/auth/login'), hasLength(1));
        expect(calls.where((p) => p == '/api/auth/logout'), hasLength(1));
        expect(t.takeException(), isNull);
      },
    );
  }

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
