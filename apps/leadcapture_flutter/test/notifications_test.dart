import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/main.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/notifications/api.dart';
import 'package:leadcapture_flutter/src/notifications/controller.dart';
import 'package:leadcapture_flutter/src/notifications/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'entry_test.dart' show FakeBackend, MemoryStore;
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});
JsonMap item(
  String id,
  String title,
  String category, {
  String source = 'legacy',
  String priority = 'medium',
  String? route,
  bool read = false,
  bool archived = false,
  bool action = false,
}) => {
  'id': id,
  'source': source,
  'title': title,
  'message': 'Descrição QA de $title',
  'category': category,
  'event': 'x',
  'priority': priority,
  'route': route,
  'created_at': '2026-12-29T08:00:00.123456Z',
  'read': read,
  'archived': archived,
  'action_required': action,
};

class Api implements NotificationsBackend {
  List<JsonMap> data = [
    item(
      'n1',
      'WhatsApp desconectado',
      'whatsapp',
      priority: 'critical',
      route: '/whatsapp',
      action: true,
    ),
    item(
      'o1',
      'Pedido recebido',
      'orders',
      source: 'order',
      priority: 'high',
      route: '/pedidos',
      action: true,
    ),
    item(
      'n2',
      'Cliente respondeu',
      'leads',
      priority: 'high',
      route: '/mensagens',
    ),
    item('n3', 'Resumo diário', 'reports', read: true),
  ];
  Completer<NoticeSnapshot>? delay;
  bool partial = false, enabled = true;
  int writes = 0, reads = 0;
  List<JsonMap> other = [item('b1', 'Outra marca exclusiva', 'system')];
  List<String> calls = [];
  NoticeSnapshot snapshot(
    String brand,
    String filter,
    String search,
    String category,
  ) {
    final rows = brand == 'brand-a' ? data : other;
    final active = rows.where((x) => x['archived'] != true).toList();
    final list = rows.where((x) {
      if (category.isNotEmpty && x['category'] != category) return false;
      if (search.isNotEmpty &&
          !str(x['title']).toLowerCase().contains(search.toLowerCase())) {
        return false;
      }
      if (filter == 'archived') return x['archived'] == true;
      if (x['archived'] == true) return false;
      return filter == 'all' ||
          filter == 'unread' && x['read'] == false ||
          filter == 'critical' && x['priority'] == 'critical' ||
          filter == 'action' && x['action_required'] == true;
    }).toList();
    return NoticeSnapshot(
      {
        'filter': filter,
        'category': category,
        'items': list,
        'counts': {
          'all': active.length,
          'unread': active.where((x) => x['read'] == false).length,
          'critical': active.where((x) => x['priority'] == 'critical').length,
          'action': active.where((x) => x['action_required'] == true).length,
          'archived': rows.length - active.length,
        },
        'sources': {
          'legacy': 'available',
          'order': partial ? 'unavailable' : 'available',
        },
        'as_of': '2026-12-29T08:00:00.123456Z',
        'mutation_enabled': enabled,
        'next_cursor': null,
      },
      filter,
      category,
    );
  }

  @override
  Future<NoticeSnapshot> list(
    Session s,
    String brand, {
    required String filter,
    required String search,
    String category = '',
    String? cursor,
  }) async {
    calls.add('list:$brand:$filter:$category');
    reads++;
    if (delay != null) {
      final d = delay!;
      delay = null;
      return d.future;
    }
    return snapshot(brand, filter, search, category);
  }

  @override
  Future<void> change(
    Session s,
    String brand,
    Notice notice,
    String action,
  ) async {
    expect(brand, 'brand-a');
    writes++;
    final n = data.firstWhere(
      (n) => n['id'] == notice.id && n['source'] == notice.source,
    );
    switch (action) {
      case 'read':
        n['read'] = true;
      case 'unread':
        n['read'] = false;
      case 'archive':
        n['archived'] = true;
      case 'restore':
        n['archived'] = false;
    }
  }

  @override
  Future<int> readAll(Session s, String brand, String before) async {
    expect(brand, 'brand-a');
    expect(before, '2026-12-29T08:00:00.123456Z');
    writes++;
    var count = 0;
    for (final n in data) {
      if (n['archived'] == false && n['read'] == false) {
        n['read'] = true;
        count++;
      }
    }
    return count;
  }
}

Future<void> tap(WidgetTester t, String text) async {
  final f = find.text(text).first;
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'central read, archive, restore and confirm bulk at ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = Api(), ws = FakeWorkspace();
        await t.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: NotificationsPage(
              session: session,
              workspace: ws,
              backend: api,
              onLogout: () async {},
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('WhatsApp desconectado'), findsOneWidget);
        await tap(t, 'WhatsApp desconectado');
        expect(find.text('Abrir WhatsApp'), findsOneWidget);
        expect(api.writes, 0);
        await tap(t, 'Marcar lida');
        expect(api.writes, 1);
        expect(find.text('Marcar não lida'), findsOneWidget);
        await tap(t, 'Arquivar');
        expect(api.writes, 2);
        await tap(t, 'Arquivadas');
        await tap(t, 'WhatsApp desconectado');
        await tap(t, 'Restaurar');
        expect(api.writes, 3);
        await tap(t, 'Todas');
        final all = find.byTooltip('Marcar todas como lidas');
        await t.ensureVisible(all);
        await t.pumpAndSettle();
        await t.tap(all);
        await t.pumpAndSettle();
        expect(find.text('Marcar todas como lidas?'), findsOneWidget);
        expect(api.writes, 3);
        await tap(t, 'Confirmar leitura');
        expect(api.writes, 4);
        expect(api.data.every((n) => n['read'] == true), isTrue);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets('category filter and partial source, read-only mode', (t) async {
    t.view.physicalSize = const Size(820, 1180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = Api()
      ..partial = true
      ..enabled = false;
    await t.pumpWidget(
      MaterialApp(
        theme: leadTheme(),
        home: NotificationsPage(
          session: session,
          workspace: FakeWorkspace(),
          backend: api,
          onLogout: () async {},
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Dados parciais'), findsOneWidget);
    expect(find.text('Modo consulta'), findsOneWidget);
    await tap(t, 'Todas as categorias');
    final option = find.text('WhatsApp').last;
    await t.ensureVisible(option);
    await t.pumpAndSettle();
    await t.tap(option);
    await t.pumpAndSettle();
    expect(api.calls.last.endsWith(':whatsapp'), isTrue);
    expect(find.text('Pedido recebido'), findsNothing);
    await tap(t, 'WhatsApp desconectado');
    final read = t.widget<OutlinedButton>(
      find
          .ancestor(
            of: find.text('Marcar lida'),
            matching: find.byWidgetPredicate((w) => w is OutlinedButton),
          )
          .first,
    );
    expect(read.onPressed, isNull);
    await t.pumpWidget(const SizedBox());
  });
  test(
    'late response cannot cross organization, foreign deeplink discarded',
    () async {
      final api = Api(),
          ws = FakeWorkspace(),
          c = NotificationsController(session, ws, api);
      final wait = Completer<NoticeSnapshot>();
      api.delay = wait;
      final first = c.initialize();
      await Future<void>.delayed(Duration.zero);
      await c.initialize(const BrandChoice('brand-b', 'Outra organização QA'));
      expect(c.items.single.title, 'Outra marca exclusiva');
      wait.complete(api.snapshot('brand-a', 'all', '', ''));
      await first;
      expect(c.brand?.id, 'brand-b');
      expect(c.items.single.title, 'Outra marca exclusiva');
      expect(
        Notice(
          item('n4', 'URL', 'system', route: 'https://evil.invalid'),
        ).route,
        isNull,
      );
      c.dispose();
    },
  );
  testWidgets('unauthed notification deep link returns there after login', (
    t,
  ) async {
    t.view.physicalSize = const Size(820, 1180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    t.binding.platformDispatcher.defaultRouteNameTestValue = '/notificacoes';
    addTearDown(t.binding.platformDispatcher.clearDefaultRouteNameTestValue);
    final api = Api();
    await t.pumpWidget(
      LeadCaptureApp(
        backend: FakeBackend(),
        store: MemoryStore(),
        workspace: FakeWorkspace(),
        notifications: api,
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(
      find.widgetWithText(TextField, 'E-mail'),
      'qa@example.invalid',
    );
    await t.enterText(
      find.widgetWithText(TextField, 'Senha'),
      'fixture-password',
    );
    await tap(t, 'Entrar na organização');
    expect(find.text('WhatsApp desconectado'), findsOneWidget);
    expect(api.calls.first, 'list:brand-a:all:');
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('native notification deep link resumes verified session', (
    t,
  ) async {
    t.view.physicalSize = const Size(820, 1180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    t.binding.platformDispatcher.defaultRouteNameTestValue = '/notificacoes';
    addTearDown(t.binding.platformDispatcher.clearDefaultRouteNameTestValue);
    final api = Api();
    await t.pumpWidget(
      LeadCaptureApp(
        backend: FakeBackend(),
        store: MemoryStore()..value = 'fixture-token',
        workspace: FakeWorkspace(),
        notifications: api,
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('WhatsApp desconectado'), findsOneWidget);
    expect(api.calls.first, 'list:brand-a:all:');
    await t.pumpWidget(const SizedBox());
  });
  test(
    'HTTP uses POST no query, exact scope and sanitizes destination',
    () async {
      final fixture = Api();
      final backend = HttpNotificationsBackend(
        origin: 'https://test.invalid',
        client: MockClient((r) async {
          expect(r.method, 'POST');
          expect(r.url.query, isEmpty);
          expect(r.headers['x-brand-id'], 'brand-a');
          expect(
            r.headers.entries
                .firstWhere((e) => e.key.toLowerCase() == 'authorization')
                .value,
            'Bearer fixture-token',
          );
          final body = jsonDecode(r.body) as Map;
          expect(body['category'], 'whatsapp');
          expect(body['search'], 'QA');
          final s = fixture.snapshot('brand-a', 'all', '', '');
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'brand-a',
              'filter': 'all',
              'category': 'whatsapp',
              'as_of': s.asOf,
              'sources': s.sources,
              'counts': s.counts,
              'mutation_enabled': true,
              'items': [
                item(
                  'n4',
                  'Aviso',
                  'whatsapp',
                  route: 'https://evil.invalid/secret',
                ),
              ],
              'next_cursor': null,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final result = await backend.list(
        session,
        'brand-a',
        filter: 'all',
        search: 'QA',
        category: 'whatsapp',
      );
      expect(result.items.single.route, isNull);
    },
  );
}
