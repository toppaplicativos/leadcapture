import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/inbox/api.dart';
import 'package:leadcapture_flutter/src/inbox/controller.dart';
import 'package:leadcapture_flutter/src/inbox/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa-user'});

class Ws extends FakeWorkspace {
  bool allowed = true;
  @override
  Future<WorkspaceAccess> access(Session s, String id) async => WorkspaceAccess(
    brandActive: true,
    maintenance: false,
    agentEnabled: true,
    modules: {'whatsapp': allowed},
  );
}

class Markers implements ReplyMarkerStore {
  final data = <String, String>{};
  bool fail = false;
  @override
  Future<String?> read(String scope) async => data[scope];
  @override
  Future<void> write(String scope, String op) async {
    if (fail) throw StateError('storage');
    data[scope] = op;
  }

  @override
  Future<void> clear(String scope) async {
    data.remove(scope);
  }
}

JsonMap thread(String brand, String id) => {
  'id': id,
  'contact_name': brand == 'brand-a' ? 'Café Aurora' : 'Outra marca',
  'contact_phone': '5585000000000',
  'remote_jid': '5585000000000@s.whatsapp.net',
  'last_message_text': 'Gostaria de saber mais',
  'status': 'open',
  'instance_name': 'Seção QA',
  'instance_status': 'connected',
  'unread_count': 2,
};

class Backend implements InboxBackend {
  final calls = <String>[];
  final ledger = <String, ReplyReceipt>{};
  int sends = 0;
  bool drop = false, uncertain = false, failHistory = false, failBefore = false;
  Completer<InboxHistory>? delayed;
  String key(String b, String id, String op) => '$b/$id/$op';
  @override
  Future<InboxList> list(
    Session s,
    String b, {
    String search = '',
    String filter = 'all',
    int offset = 0,
  }) async {
    calls.add('list:$b:$search:$filter:$offset');
    return InboxList({
      'conversations': [thread(b, 't1'), thread(b, 't2')],
      'counts': {'total': 2, 'unread': 2},
      'more': false,
    });
  }

  @override
  Future<InboxHistory> history(
    Session s,
    String b,
    String id, {
    JsonMap? cursor,
  }) async {
    calls.add('history:$b:$id');
    if (delayed != null) {
      final d = delayed!;
      delayed = null;
      return d.future;
    }
    if (failHistory) throw const ApiFailure('Rede indisponível');
    final receipts = ledger.values
        .where((r) => r.thread == id && ledger.containsKey(key(b, id, r.id)))
        .toList();
    return InboxHistory({
      'messages': [
        {
          'id': '$b-$id-m',
          'body': 'Mensagem $b $id',
          'from_me': false,
          'message_type': 'text',
          'message_timestamp': 1700000000,
        },
      ],
      'can_reply': true,
      'receipts': receipts.map((r) => r.raw).toList(),
      'pending': receipts.where((r) => r.unresolved).firstOrNull?.raw,
    });
  }

  @override
  Future<void> patch(Session s, String b, String id, JsonMap data) async {
    calls.add('patch:$b:$id:${data.keys.first}');
  }

  @override
  Future<ReplyReceipt> reply(
    Session s,
    String b,
    String id,
    String op,
    String text,
  ) async {
    calls.add('reply:$b:$id:$op');
    if (failBefore) throw const ApiFailure('Timeout');
    sends++;
    final r = ReplyReceipt({
      'operation_id': op,
      'conversation_id': id,
      'state': uncertain ? 'uncertain' : 'confirmed',
      'remote_id': uncertain ? null : 'remote',
    });
    ledger[key(b, id, op)] = r;
    if (drop) throw const ApiFailure('Resposta perdida');
    return r;
  }

  @override
  Future<ReplyReceipt?> receipt(
    Session s,
    String b,
    String id,
    String op,
  ) async => ledger[key(b, id, op)];
  @override
  Future<ReplyReceipt> close(Session s, String b, String id, String op) async {
    final before = ledger[key(b, id, op)];
    final r = ReplyReceipt({
      'operation_id': op,
      'conversation_id': id,
      'state': before == null
          ? 'cancelled'
          : before.state == 'uncertain'
          ? 'reviewed'
          : before.state,
    });
    ledger[key(b, id, op)] = r;
    return r;
  }
}

Future<InboxController> create(Backend b, Markers m, {Ws? ws}) async {
  final c = InboxController(session, ws ?? Ws(), b, m);
  await c.initialize();
  if (c.threads.isNotEmpty) await c.select(c.threads.first);
  return c;
}

void main() {
  test(
    'client verifies org, encoded endpoint and exact receipt, no redirects',
    () async {
      final api = HttpInboxBackend(
        client: MockClient((r) async {
          expect(r.headers['x-brand-id'], 'brand-a');
          expect(r.headers['Authorization'], 'Bearer fixture-token');
          expect(r.followRedirects, false);
          expect(r.url.path, '/api/inbox-native/conversations/t1/reply');
          expect(jsonDecode(r.body)['message'], 'Olá');
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'other',
              'receipt': {
                'operation_id': 'op',
                'conversation_id': 't1',
                'state': 'confirmed',
              },
            }),
            200,
          );
        }),
      );
      await expectLater(
        api.reply(session, 'brand-a', 't1', 'op', 'Olá'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  test('no access, no data load or send', () async {
    final b = Backend(), m = Markers(), ws = Ws()..allowed = false;
    final c = await create(b, m, ws: ws);
    expect(c.ready, false);
    expect(b.calls, isEmpty);
    expect(await c.send('Olá'), false);
    c.dispose();
  });
  test(
    'late conversation does not overwrite selected thread, brand clears previous history',
    () async {
      final b = Backend(), m = Markers(), c = await create(b, m);
      b.delayed = Completer<InboxHistory>();
      final completer = b.delayed!;
      final first = c.select(c.threads.first);
      await c.select(c.threads.last);
      completer.complete(
        InboxHistory({
          'messages': [
            {'id': 'wrong', 'body': 'old'},
          ],
          'can_reply': true,
        }),
      );
      await first;
      expect(c.selected!.id, 't2');
      expect(c.messages.single.id, 'brand-a-t2-m');
      await c.initialize(const BrandChoice('brand-b', 'Outra organização'));
      expect(c.selected, isNull);
      expect(c.messages, isEmpty);
      expect(c.threads.first.name, 'Outra marca');
      c.dispose();
    },
  );
  test(
    'confirmed reply requires marker, clears after receipt; no auto sending on selection',
    () async {
      final b = Backend(), m = Markers(), c = await create(b, m);
      expect(b.sends, 0);
      expect(c.canSend, true);
      expect(await c.send('Olá'), true);
      expect(b.sends, 1);
      expect(m.data, isEmpty);
      expect(c.lastReceipt!.state, 'confirmed');
      c.dispose();
    },
  );
  test('lost response is recovered by receipt without another POST', () async {
    final b = Backend()..drop = true, m = Markers(), c = await create(b, m);
    c.drafts[c.draftKey] = 'Mensagem';
    expect(await c.send('Mensagem'), false);
    expect(b.sends, 1);
    expect(c.lastReceipt!.state, 'confirmed');
    expect(m.data, isEmpty);
    expect(c.drafts[c.draftKey], isNull);
    c.dispose();
    final reopened = await create(b, m);
    expect(b.sends, 1);
    expect(reopened.receipts.single.state, 'confirmed');
    reopened.dispose();
  });
  test(
    'uncertain receipt survives reload and must be reviewed, no duplicate',
    () async {
      final b = Backend()..uncertain = true,
          m = Markers(),
          c = await create(b, m);
      expect(await c.send('Olá'), false);
      expect(c.canSend, false);
      expect(m.data.length, 1);
      expect(await c.send('Olá'), false);
      c.dispose();
      final reopened = await create(b, m);
      expect(reopened.pending!.state, 'uncertain');
      expect(reopened.canSend, false);
      await reopened.review();
      expect(reopened.lastReceipt!.state, 'reviewed');
      expect(reopened.canSend, true);
      expect(b.sends, 1);
      expect(m.data, isEmpty);
      reopened.dispose();
    },
  );
  test(
    'no receipt can be atomically withdrawn without dispatch; storage fail prevents request',
    () async {
      final b = Backend()..failBefore = true,
          m = Markers(),
          c = await create(b, m);
      expect(await c.send('Olá'), false);
      expect(c.marker, isNotNull);
      expect(c.canSend, false);
      await c.review();
      expect(c.lastReceipt!.state, 'cancelled');
      expect(c.canSend, true);
      expect(b.sends, 0);
      final before = b.calls.where((x) => x.startsWith('reply')).length;
      m.fail = true;
      expect(await c.send('Outro'), false);
      expect(b.calls.where((x) => x.startsWith('reply')).length, before);
      c.dispose();
    },
  );
  testWidgets(
    'mobile list, reply review, no automatic dispatch; tablet and desktop stay in width',
    (tester) async {
      final b = Backend(), m = Markers(), ws = Ws();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: InboxPage(
            session: session,
            workspace: ws,
            backend: b,
            markers: m,
            onLogout: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Caixa de entrada'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('thread-t1')));
      await tester.pumpAndSettle();
      expect(find.text('Mensagem brand-a t1'), findsOneWidget);
      expect(b.sends, 0);
      await tester.enterText(
        find.byKey(const Key('inbox-compose')),
        'Resposta de exemplo',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Revisar e enviar'));
      await tester.pumpAndSettle();
      expect(find.text('Confirmar resposta'), findsOneWidget);
      expect(b.sends, 0);
      await tester.tap(find.text('Continuar editando'));
      await tester.pumpAndSettle();
      expect(b.sends, 0);
      for (final size in const [Size(820, 1180), Size(1440, 900)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.text('Caixa de entrada'), findsOneWidget);
        expect(find.text('Mensagem brand-a t1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
