import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/dashboard/api.dart';
import 'package:leadcapture_flutter/src/dashboard/controller.dart';
import 'package:leadcapture_flutter/src/dashboard/page.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'package:leadcapture_flutter/src/inbox/api.dart';
import 'workspace_fixture.dart';
import 'entry_test.dart' show FakeBackend, MemoryStore;
import 'desktop_navigation_test.dart' show MemoryDesktopMenuStore;
import 'package:leadcapture_flutter/main.dart';

const session = Session('fixture-token', {'id': 'qa'});

class Ws extends FakeWorkspace {
  @override
  Future<WorkspaceAccess> access(Session s, String id) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {
          'whatsapp': true,
          'catalog': true,
          'prospect_radar': true,
          'campaigns': true,
          'affiliates': true,
        },
      );
}

DashboardSnapshot snap(
  String b,
  int d,
  String z, {
  int captured = 12,
  bool partial = false,
}) => DashboardSnapshot({
  'brand_id': b,
  'period': {'days': d, 'zone': z, 'start': '2026-12-22', 'end': '2026-12-28'},
  'as_of': '2026-12-28T20:00:00Z',
  'modules': {
    'leads': {
      'state': 'available',
      'data': {'captured': captured, 'engaged': 5, 'converted': 1},
    },
    'clients': {
      'state': 'available',
      'data': {'registered': 4, 'active_now': 30, 'converted_now': 8},
    },
    'whatsapp': {
      'state': 'available',
      'data': {
        'inbound_conversations': 16,
        'inbound_messages': 32,
        'recorded_outbound': 22,
        'unread_now': 2,
      },
    },
    'orders': {
      'state': 'available',
      'data': {
        'placed_cents': 52000,
        'marked_paid_cents': 10000,
        'orders': 4,
        'pending': 1,
        'uncertain_payments': 0,
        'daily': [
          {
            'date': '2026-12-28',
            'placed_cents': 52000,
            'marked_paid_cents': 10000,
            'orders': 4,
          },
        ],
        'statuses': [
          {'key': 'pago', 'count': 1},
          {'key': 'aguardando_pagamento', 'count': 1},
          {'key': 'estornado', 'count': 1},
          {'key': 'cancelado', 'count': 1},
        ],
        'channels': [
          {'key': 'Site', 'count': 3},
          {'key': 'whatsapp', 'count': 1},
        ],
      },
    },
    'campaigns': {
      'state': 'available',
      'data': {'active_now': 0, 'created': 1},
    },
    'stock': {
      'state': 'available',
      'data': {'units': 25, 'empty': 0, 'low': 1},
    },
    'catalog': {
      'state': 'available',
      'data': {'products': 7},
    },
    'affiliates': partial
        ? {'state': 'unavailable'}
        : {
            'state': 'available',
            'data': {'total': 0, 'active_now': 0},
          },
  },
});

class Api implements DashboardBackend {
  int captured = 12;
  bool fail = false, partial = false;
  Completer<DashboardSnapshot>? delay;
  List<String> calls = [];
  @override
  Future<DashboardSnapshot> snapshot(
    Session s,
    String b,
    int days,
    String z,
  ) async {
    calls.add('$b/$days/$z');
    if (delay != null) {
      final p = delay!;
      delay = null;
      return p.future;
    }
    if (fail) throw const ApiFailure('Falha de rede');
    return snap(b, days, z, captured: captured, partial: partial);
  }
}

void main() {
  test('safe HTTP explicit brand; reject mismatched brand or period', () async {
    expect(isNativeWorkspacePath('/dashboard'), isTrue);
    final api = HttpDashboardBackend(
      client: MockClient((req) async {
        expect(req.headers['x-brand-id'], 'brand-a');
        expect(req.method, 'GET');
        expect(req.url.queryParameters['days'], '7');
        return http.Response(
          jsonEncode({
            'success': true,
            'brand_id': 'brand-b',
            'period': {'days': 7, 'zone': 'UTC'},
          }),
          200,
        );
      }),
    );
    await expectLater(
      api.snapshot(session, 'brand-a', 7, 'UTC'),
      throwsA(isA<ApiFailure>()),
    );
  });
  test(
    'replace counts, preserve genuine zero, unavailable and stale separately',
    () async {
      final api = Api(), c = DashboardController(session, Ws(), api);
      await c.initialize();
      expect(c.snapshot!.module('leads').count('captured'), 12);
      api.captured = 3;
      api.partial = true;
      await c.load();
      expect(c.snapshot!.module('leads').count('captured'), 3);
      expect(c.snapshot!.module('campaigns').count('active_now'), 0);
      expect(c.snapshot!.module('affiliates').count('total'), isNull);
      expect(c.snapshot!.partial, isTrue);
      api.fail = true;
      await c.load();
      expect(c.stale, isTrue);
      expect(c.snapshot!.module('leads').count('captured'), 3);
      await c.changePeriod(days: 7);
      expect(c.snapshot, isNull);
      expect(c.stale, isFalse);
      c.dispose();
    },
  );
  test(
    'late response after brand switch and period change cannot replace active results',
    () async {
      final api = Api(), ws = Ws(), c = DashboardController(session, ws, api);
      await c.initialize();
      final wait = Completer<DashboardSnapshot>();
      api.delay = wait;
      final old = c.load();
      await c.initialize((await ws.brands(session)).items.last);
      wait.complete(snap('brand-a', 30, 'America/Sao_Paulo', captured: 99));
      await old;
      expect(c.snapshot!.brand, 'brand-b');
      expect(c.snapshot!.module('leads').count('captured'), 12);
      final later = Completer<DashboardSnapshot>();
      api.delay = later;
      final pending = c.load();
      await c.changePeriod(days: 7);
      later.complete(snap('brand-b', 30, 'America/Sao_Paulo', captured: 99));
      await pending;
      expect(c.snapshot!.period['days'], 7);
      c.dispose();
    },
  );
  test(
    'unmapped WhatsApp LID remains readable but is never a callable phone',
    () {
      final lid = InboxThread({
        'id': 'lid',
        'remote_jid': '1234567890123@lid',
        'contact_phone': '1234567890123',
        'contact_name': '1234567890123',
        'last_message_text': 'Olá',
      });
      expect(lid.phone, isEmpty);
      expect(lid.name, 'Contato sem número verificado');
      expect(lid.preview, 'Olá');
      final direct = InboxThread({
        'remote_jid': '5585000000000@s.whatsapp.net',
        'contact_phone': '+55 85 00000-0000',
        'contact_name': 'Contato',
      });
      expect(direct.phone, '+55 85 00000-0000');
      expect(
        InboxThread({
          'remote_jid': '5585000000000@s.whatsapp.net',
          'contact_phone': '5585000000001',
        }).phone,
        isEmpty,
      );
    },
  );
  testWidgets(
    'desktop mode shares dashboard snapshot, guided AI only opens a draft',
    (t) async {
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final ws = Ws(), api = Api();
      await t.pumpWidget(
        LeadCaptureApp(
          backend: FakeBackend(),
          store: MemoryStore()..value = 'fixture-token',
          workspace: ws,
          dashboard: api,
          desktopMenuStore: MemoryDesktopMenuStore('icons'),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Entrar').first);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Abrir Painel'));
      await t.pumpAndSettle();
      expect(find.text('Painel geral'), findsOneWidget);
      final reads = api.calls.length;
      await t.tap(find.byKey(const ValueKey('desktop-menu-agentic')));
      await t.pumpAndSettle();
      expect(api.calls.length, reads);
      await t.tap(find.text('Analisar com IA'));
      await t.pumpAndSettle();
      expect(ws.chatCalls, 0);
      final fields = t.widgetList<TextField>(find.byType(TextField));
      expect(
        fields.any(
          (f) =>
              f.controller?.text.contains(
                'Receita líquida exige conciliação',
              ) ??
              false,
        ),
        isTrue,
      );
      expect(t.takeException(), isNull);
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'dashboard responsive, accurate amounts and period control at ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = Api();
        await t.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: DashboardPage(
              session: session,
              workspace: Ws(),
              backend: api,
              onLogout: () async {},
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Painel geral'), findsOneWidget);
        expect(find.text('R\$ 520,00'), findsWidgets);
        expect(find.text('R\$ 100,00'), findsOneWidget);
        await t.tap(find.text('7 dias'));
        await t.pumpAndSettle();
        expect(api.calls.last, contains('/7/'));
        expect(t.takeException(), isNull);
        await t.scrollUntilVisible(
          find.text('Conversão entre etapas: não disponível'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        expect(
          find.text('Conversão entre etapas: não disponível'),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
      },
    );
  }
}
