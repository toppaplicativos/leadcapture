import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/main.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/radar/api.dart';
import 'package:leadcapture_flutter/src/radar/login.dart';
import 'package:leadcapture_flutter/src/radar/page.dart';
import 'package:leadcapture_flutter/src/login.dart';
import 'entry_test.dart' show MemoryStore;
import 'radar_test.dart' show UnavailableWorkspace;

const token = 'fixture.header.signature';
const user = {
  'id': 'qa',
  'name': 'Marca QA',
  'account_kind': 'org',
  'radar_only': true,
  'brand_id': 'brand-a',
};

class LegacyProbe implements LeadBackend {
  int loginCalls = 0;
  List<String> tokens = [];
  int plansCalls = 0;
  @override
  Future<List<PublicPlan>> plans() async {
    plansCalls++;
    return [];
  }

  @override
  Future<Session> login(String email, String password) async {
    loginCalls++;
    throw const ApiFailure('VPS indisponível');
  }

  @override
  Future<Session> verify(String t) async {
    tokens.add(t);
    throw const ApiFailure('VPS indisponível');
  }
}

class PilotFixture {
  final calls = <String>[];
  bool failLogin = false, wrongScope = false, failLogout = false;
  HttpRadarBackend api() => HttpRadarBackend(
    pilotUrl: 'https://qa123.supabase.co/functions/v1/radar-pilot',
    pilotLogin: true,
    client: MockClient((r) async {
      expect(r.url.host, 'qa123.supabase.co');
      expect(r.followRedirects, false);
      final suffix = r.url.path.split('/').last;
      calls.add(suffix);
      final base = {'success': true, 'brand_id': 'brand-a'};
      if (suffix == 'radar-login') {
        expect(r.method, 'POST');
        expect(r.headers['Authorization'], isNull);
        expect(r.headers['x-brand-id'], isNull);
        expect(jsonDecode(r.body), {
          'email': 'qa@example.invalid',
          'password': 'fixture-pass',
          'confirm': true,
        });
        if (failLogin) {
          return http.Response(
            '{"success":false,"error":"radar_login_rate"}',
            429,
          );
        }
        return http.Response(
          jsonEncode({
            ...base,
            'token': token,
            'scope': wrongScope ? 'full' : 'radar_only',
            'expires_at': '2026-12-29T18:00:00Z',
            'user': user,
          }),
          200,
        );
      }
      expect(r.headers['Authorization'], 'Bearer $token');
      final data = switch (suffix) {
        'radar-context' => {
          ...base,
          'user': user,
          'brand': {'id': 'brand-a', 'name': 'Marca QA', 'status': 'active'},
          'jobs_enabled': false,
          'entitlements': {
            'brand': {'active': true},
            'maintenance_mode': false,
            'modules': {
              'prospect_radar': true,
              'whatsapp': false,
              'agent_workspace': false,
            },
            'features': {'agent_workspace': false},
          },
        },
        'radar-state' => {...base, 'state': {}},
        'radar-operations' => {
          ...base,
          'operation': null,
          'unresolved': null,
          'recent': [],
        },
        'radar-logout' => {...base, 'revoked': !failLogout},
        _ => throw StateError('Unexpected $suffix'),
      };
      return http.Response(jsonEncode(data), 200);
    }),
  );
}

Future<void> enter(WidgetTester t) async {
  await t.enterText(
    find.widgetWithText(TextFormField, 'E-mail'),
    'qa@example.invalid',
  );
  await t.enterText(
    find.widgetWithText(TextFormField, 'Senha'),
    'fixture-pass',
  );
  final button = find.widgetWithText(FilledButton, 'Entrar no Radar');
  await t.ensureVisible(button);
  await t.tap(button);
  await t.pumpAndSettle();
}

void main() {
  test(
    'restricted Edge login contract, no fallback, context verification and logout',
    () async {
      final f = PilotFixture(), api = f.api();
      final s = await api.loginPilot(' QA@example.invalid ', 'fixture-pass');
      expect(s.user['radar_only'], true);
      expect(s.token, token);
      expect(f.calls, ['radar-login', 'radar-context']);
      await api.logoutPilot(s);
      expect(f.calls.last, 'radar-logout');
      f.wrongScope = true;
      await expectLater(
        api.loginPilot('qa@example.invalid', 'fixture-pass'),
        throwsA(isA<ApiFailure>()),
      );
      f.wrongScope = false;
      f.failLogin = true;
      await expectLater(
        api.loginPilot('qa@example.invalid', 'fixture-pass'),
        throwsA(isA<ApiFailure>()),
      );
      expect(f.calls.last, 'radar-login');
    },
  );
  test(
    'disabled fresh login never uses transport; login bearer never stored in legacy store',
    () async {
      var calls = 0;
      final api = HttpRadarBackend(
        pilotUrl: 'https://qa123.supabase.co/functions/v1/radar-pilot',
        pilotLogin: false,
        client: MockClient((_) async {
          calls++;
          return http.Response('', 500);
        }),
      );
      await expectLater(
        api.loginPilot('qa@example.invalid', 'fixture-pass'),
        throwsA(isA<ApiFailure>()),
      );
      expect(calls, 0);
    },
  );
  testWidgets('restricted session cannot open organization workspace', (
    t,
  ) async {
    final legacy = LegacyProbe(), fixture = PilotFixture();
    await t.pumpWidget(
      LeadCaptureApp(
        backend: legacy,
        store: MemoryStore(),
        workspace: UnavailableWorkspace(),
        radar: fixture.api(),
        radarStore: MemoryStore(),
      ),
    );
    await t.pumpAndSettle();
    final navigator = t.state<NavigatorState>(find.byType(Navigator).first);
    navigator.pushNamed('/assistente', arguments: const Session(token, user));
    await t.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
    expect(legacy.tokens, isNot(contains(token)));
    expect(legacy.loginCalls, 0);
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'fresh Radar-only route and session isolation at ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        FlutterSecureStorage.setMockInitialValues({});
        t.binding.platformDispatcher.defaultRouteNameTestValue = '/busca';
        addTearDown(
          t.binding.platformDispatcher.clearDefaultRouteNameTestValue,
        );
        final fixture = PilotFixture(),
            legacy = LegacyProbe(),
            general = MemoryStore()..value = 'general-fixture-token',
            radarStore = MemoryStore();
        await t.pumpWidget(
          LeadCaptureApp(
            backend: legacy,
            store: general,
            workspace: UnavailableWorkspace(),
            radar: fixture.api(),
            radarStore: radarStore,
          ),
        );
        await t.pumpAndSettle();
        expect(find.byType(RadarPilotLoginPage), findsOneWidget);
        expect(legacy.loginCalls, 0);
        expect(legacy.tokens, isEmpty);
        expect(legacy.plansCalls, 0);
        expect(t.takeException(), isNull);
        await enter(t);
        expect(t.takeException(), isNull);
        expect(find.byType(RadarPage), findsOneWidget);
        expect(radarStore.value, token);
        expect(general.value, 'general-fixture-token');
        expect(legacy.tokens, isEmpty);
        expect(legacy.loginCalls, 0);
        expect(find.byTooltip('Assistente'), findsNothing);
        await t.tap(find.byTooltip('Sair do Radar'));
        await t.pumpAndSettle();
        expect(find.byType(RadarPilotLoginPage), findsOneWidget);
        expect(radarStore.value, isNull);
        expect(general.value, 'general-fixture-token');
        expect(fixture.calls.where((x) => x == 'radar-logout').length, 1);
        expect(t.takeException(), isNull);
      },
    );
  }
}
