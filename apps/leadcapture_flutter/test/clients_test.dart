import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/clients/api.dart';
import 'package:leadcapture_flutter/src/clients/controller.dart';
import 'package:leadcapture_flutter/src/clients/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});

class Ws extends FakeWorkspace {
  @override
  Future<WorkspaceAccess> access(Session s, String id) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {'whatsapp': true},
      );
}

final a = ClientRecord({
  'id': 'a',
  'name': 'Café Aurora',
  'phone': '+55 85 00000-0001',
  'status': 'converted',
  'city': 'Fortaleza',
  'client_type': 'VIP',
  'revision': 'r1',
  'tags': ['retorno'],
  'notes': 'Exemplo de nota',
});
final b = ClientRecord({
  'id': 'b',
  'name': 'Brisa QA',
  'status': 'new',
  'revision': 'r2',
});

class Api implements ClientsBackend {
  Completer<ClientList>? delay;
  Completer<ClientRecord>? detailDelay;
  bool deny = false;
  int saves = 0, archives = 0;
  List<String> calls = [];
  List<ClientRecord> data = [a];
  @override
  Future<ClientList> list(
    Session s,
    String brand, {
    String search = '',
    String status = '',
    String type = '',
    String city = '',
    String tag = '',
    int offset = 0,
  }) async {
    calls.add('list:$brand');
    if (delay != null) {
      final d = delay!;
      delay = null;
      return d.future;
    }
    return ClientList({
      'clients': (brand == 'brand-a' ? data : [b])
          .where((x) => x.name.toLowerCase().contains(search.toLowerCase()))
          .map((x) => x.raw)
          .toList(),
      'filtered': 1,
      'counts': {'total': 1, 'converted': 1, 'active': 0},
      'types': [
        {
          'id': 't',
          'name': 'VIP',
          'color': '#146b49',
          'description': 'Prioritário',
          'revision': 'type1',
        },
      ],
      'cities': [
        {'value': 'Fortaleza', 'count': 1},
      ],
    });
  }

  @override
  Future<ClientRecord> detail(Session s, String brand, String id) async {
    calls.add('detail:$brand:$id');
    if (detailDelay != null) {
      final d = detailDelay!;
      detailDelay = null;
      return d.future;
    }
    return brand == 'brand-a' ? data.firstWhere((x) => x.id == id) : b;
  }

  @override
  Future<List<JsonMap>> conversations(
    Session s,
    String brand,
    String id,
  ) async {
    calls.add('conversations:$brand:$id');
    return [
      {
        'id': 'qa-chat',
        'contact_phone': a.phone,
        'instance_name': 'Comercial',
        'last_message_at': '2026-12-28T21:00:00Z',
      },
    ];
  }

  @override
  Future<ClientRecord> save(
    Session s,
    String brand,
    JsonMap fields, {
    ClientRecord? existing,
    required String operation,
  }) async {
    saves++;
    if (deny) throw const ApiFailure('Confirmação indisponível.');
    final c = ClientRecord({
      ...fields,
      'id': existing?.id ?? 'new',
      'revision': 'r3',
    });
    data = [...data.where((x) => x.id != c.id), c];
    return c;
  }

  @override
  Future<void> archive(Session s, String brand, ClientRecord client) async {
    archives++;
    data.removeWhere((x) => x.id == client.id);
  }

  @override
  Future<void> saveType(
    Session s,
    String brand,
    JsonMap fields, {
    JsonMap? existing,
    required String operation,
  }) async {
    calls.add('type:$brand');
  }
}

void main() {
  test(
    'native route and HTTP scope; mismatched response never rendered',
    () async {
      expect(isNativeWorkspacePath('/clientes'), isTrue);
      final api = HttpClientsBackend(
        client: MockClient((r) async {
          expect(r.headers['x-brand-id'], 'brand-a');
          expect(r.headers['authorization'], 'Bearer fixture-token');
          expect(r.url.path, '/api/clients-native');
          expect(r.url.queryParameters['type'], 'VIP');
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'brand-b',
              'clients': [a.raw],
            }),
            200,
          );
        }),
      );
      await expectLater(
        api.list(session, 'brand-a', type: 'VIP'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  test('brand change discards old pending list and detail', () async {
    final api = Api(), ws = Ws(), c = ClientsController(session, ws, api);
    await c.initialize();
    expect(c.items.single.name, a.name);
    final pending = Completer<ClientRecord>();
    api.detailDelay = pending;
    final old = c.select(a);
    await c.initialize((await ws.brands(session)).items.last);
    pending.complete(a);
    await old;
    expect(c.selected, isNull);
    expect(c.items.single.name, b.name);
    expect(api.calls, isNot(contains('conversations:brand-a:a')));
    c.dispose();
  });
  test(
    'save sends one explicit call, failures retain selected data and no automatic retry',
    () async {
      final api = Api(), c = ClientsController(session, Ws(), api);
      await c.initialize();
      await c.select(a);
      api.deny = true;
      await expectLater(
        c.save({'name': 'Alterado'}, c.operation(), existing: a),
        throwsA(isA<ApiFailure>()),
      );
      expect(c.selected?.name, a.name);
      expect(api.saves, 1);
      expect(c.writing, isFalse);
      api.deny = false;
      await c.save({'name': 'Alterado'}, c.operation(), existing: a);
      expect(c.selected?.name, 'Alterado');
      expect(api.saves, 2);
      c.dispose();
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('client list and exact detail at ${size.width.toInt()}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = Api();
      await t.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: ClientsPage(
            session: session,
            workspace: Ws(),
            backend: api,
            onLogout: () async {},
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Café Aurora'), findsOneWidget);
      await t.tap(find.text('Café Aurora'));
      await t.pumpAndSettle();
      expect(find.text('Atendimento WhatsApp'), findsOneWidget);
      expect(find.text('Comercial'), findsOneWidget);
      expect(api.saves, 0);
      expect(api.archives, 0);
      expect(t.takeException(), isNull);
      await t.tap(find.byTooltip('Editar cliente'));
      await t.pumpAndSettle();
      expect(find.text('Editar cliente'), findsOneWidget);
      expect(find.text('Salvar cliente'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('Cancelar'));
      await t.pumpAndSettle();
      expect(api.saves, 0);
    });
  }
}
