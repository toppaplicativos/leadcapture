import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/notifications/page.dart';
import 'package:leadcapture_flutter/src/notifications/bell.dart';
import 'package:leadcapture_flutter/src/notification_preferences/api.dart';
import 'package:leadcapture_flutter/src/notification_preferences/controller.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'notifications_test.dart' as notices;
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});
JsonMap channel({
  bool supported = true,
  bool mandatory = false,
  bool value = true,
}) => {
  'supported': supported,
  'mandatory': supported && mandatory,
  'value': supported && value,
  'editable': supported && !mandatory,
};
JsonMap event(
  String key,
  String title,
  String category, {
  bool critical = false,
  bool only = false,
}) => {
  'event_key': key,
  'title': title,
  'description': 'Configuração QA',
  'category': category,
  'priority': critical ? 'critical' : 'high',
  'critical': critical,
  'inherited': true,
  'revision': 'a' * 64,
  'channels': {
    'in_app_enabled': channel(mandatory: critical),
    'push_enabled': channel(supported: !only, mandatory: critical),
    'sound_enabled': channel(supported: !only, mandatory: critical),
  },
};

class Api implements NotificationPreferencesBackend {
  final data = [
    event('new_lead', 'Novo lead', 'leads'),
    event('critical', 'WhatsApp crítico', 'whatsapp', critical: true),
    event('report', 'Resumo diário', 'reports', only: true),
  ];
  int writes = 0;
  bool lost = false;
  List<JsonMap>? last;
  JsonMap snapshot() => {
    'scope': 'account_admin',
    'mutation_enabled': true,
    'registered_admin_devices': 2,
    'native_device_registration': 'pending_brand_isolation',
    'native_push_enabled': false,
    'events': data,
  };
  @override
  Future<PreferenceSnapshot> load(Session s, String brand) async =>
      PreferenceSnapshot(snapshot());
  @override
  Future<PreferenceSnapshot> save(
    Session s,
    String brand,
    List<JsonMap> changes,
  ) async {
    writes++;
    last = changes;
    expect(brand, 'brand-a');
    for (final c in changes) {
      final n = data.firstWhere((x) => x['event_key'] == c['event_key']);
      for (final e in (c['patch'] as Map).entries) {
        final ch = (n['channels'] as Map)[e.key] as Map;
        expect(ch['mandatory'], false);
        ch['value'] = e.value;
      }
      n['revision'] = 'b' * 64;
      n['inherited'] = false;
    }
    if (lost) {
      lost = false;
      throw const ApiFailure('Resposta perdida.');
    }
    return PreferenceSnapshot(snapshot());
  }
}

Future<void> tap(WidgetTester t, String label) async {
  final f = find.text(label).first;
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  test(
    'mandatory and unsupported channels cannot be disabled; ambiguous response read back without resend',
    () async {
      final api = Api()..lost = true,
          c = PreferenceController(session, 'brand-a', api);
      await c.load();
      final lead = c.snapshot!.events.first,
          critical = c.snapshot!.events[1],
          only = c.snapshot!.events[2];
      c.set(critical, 'push_enabled', false);
      c.set(only, 'push_enabled', true);
      expect(c.dirtyCount, 0);
      c.set(lead, 'push_enabled', false);
      expect(c.dirtyCount, 1);
      expect(await c.save(), true);
      expect(api.writes, 1);
      expect(c.dirtyCount, 0);
      expect(c.snapshot!.events.first.channels['push_enabled']!.value, false);
      c.dispose();
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'account scope, draft, locked events and explicit save at ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = Api();
        await t.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: NotificationsPage(
              session: session,
              workspace: FakeWorkspace(),
              backend: notices.Api(),
              preferencesBackend: api,
              onLogout: () async {},
            ),
          ),
        );
        await t.pumpAndSettle();
        await tap(t, 'Preferências');
        expect(
          find.textContaining('todas as suas organizações'),
          findsOneWidget,
        );
        expect(find.textContaining('2 dispositivo(s)'), findsOneWidget);
        final p = find.byKey(
          const ValueKey('preference-new_lead-push_enabled'),
        );
        if (p.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            p,
            260,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await t.ensureVisible(p);
        await t.pumpAndSettle();
        await t.tap(p);
        await t.pumpAndSettle();
        expect(api.writes, 0);
        expect(t.widget<Switch>(p).value, false);
        await tap(t, 'Avisos');
        expect(find.text('Descartar alterações não salvas?'), findsOneWidget);
        await tap(t, 'Continuar editando');
        expect(t.widget<Switch>(p).value, false);
        await tap(t, 'Salvar');
        expect(find.text('Salvar preferências da conta?'), findsOneWidget);
        expect(api.writes, 0);
        await tap(t, 'Salvar para toda a conta');
        expect(api.writes, 1);
        expect(api.last!.single['patch'], {'push_enabled': false});
        final locked = find.byKey(
          const ValueKey('preference-critical-push_enabled'),
        );
        if (locked.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            locked,
            260,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await t.ensureVisible(locked);
        expect(t.widget<Switch>(locked).onChanged, isNull);
        final unsupported = find.byKey(
          const ValueKey('preference-report-push_enabled'),
        );
        if (unsupported.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            unsupported,
            260,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await t.ensureVisible(unsupported);
        expect(t.widget<Switch>(unsupported).onChanged, isNull);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  test('HTTP preferences explicit account scope and confirmation', () async {
    final api = Api();
    final backend = HttpNotificationPreferencesBackend(
      origin: 'https://test.invalid',
      client: MockClient((r) async {
        expect(r.method, 'POST');
        expect(r.url.path, '/api/notification-preferences-native/save');
        expect(r.url.query, isEmpty);
        expect(r.headers['x-brand-id'], 'brand-a');
        final body = jsonDecode(r.body) as Map;
        expect(body['scope'], 'account_admin');
        expect(body['confirm'], true);
        return http.Response(
          jsonEncode({
            'success': true,
            'brand_id': 'brand-a',
            ...api.snapshot(),
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final s = await backend.save(session, 'brand-a', [
      {
        'event_key': 'new_lead',
        'revision': 'a' * 64,
        'patch': {'push_enabled': false},
      },
    ]);
    expect(s.events.length, 3);
  });
  testWidgets(
    'notification badge scopes counts and drops late previous brand response',
    (t) async {
      final api = BadgeApi();
      Widget bell(String brand) => MaterialApp(
        home: Scaffold(
          body: NotificationBell(
            session: session,
            brand: brand,
            backend: api,
            enabled: true,
            onTap: () {},
          ),
        ),
      );
      await t.pumpWidget(bell('brand-a'));
      await t.pump();
      await t.pumpWidget(bell('brand-b'));
      await t.pumpAndSettle();
      expect(find.text('5'), findsOneWidget);
      api.first.complete((unread: 9, partial: false));
      await t.pumpAndSettle();
      expect(find.text('5'), findsOneWidget);
      expect(find.text('9'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
}

class BadgeApi implements NotificationSummaryBackend {
  final first = Completer<NotificationCount>();
  @override
  Future<NotificationCount> summary(Session s, String b) async =>
      b == 'brand-a' ? first.future : (unread: 5, partial: false);
}
