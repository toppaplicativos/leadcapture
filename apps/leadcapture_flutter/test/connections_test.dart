import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/connections/api.dart';
import 'package:leadcapture_flutter/src/connections/controller.dart';
import 'package:leadcapture_flutter/src/connections/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa-user'});
const pixel =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/G/QAAAAASUVORK5CYII=';

class Ws extends FakeWorkspace {
  bool enabled = true;
  @override
  Future<WorkspaceAccess> access(Session s, String id) async => WorkspaceAccess(
    brandActive: true,
    maintenance: false,
    agentEnabled: true,
    modules: {'whatsapp': enabled},
  );
}

WhatsAppConnection section(
  String id,
  String name,
  String status, {
  bool prior = false,
}) => WhatsAppConnection({
  'id': id,
  'name': name,
  'status': status,
  'phone': status == 'connected' ? '5585999990000' : null,
  'lastConnectedAt': prior ? '2026-12-28T10:00:00Z' : null,
});

class Backend implements ConnectionsBackend {
  int connects = 0, pairs = 0, creates = 0, stops = 0, polls = 0;
  bool fail = false;
  List<String> calls = [];
  Completer<List<WhatsAppConnection>>? delayed;
  Completer<LinkConnectionResult>? delayedLink;
  final data = <String, List<WhatsAppConnection>>{
    'brand-a': [
      section('live', 'Comercial', 'connected', prior: true),
      section('offline', 'Suporte', 'disconnected'),
    ],
    'brand-b': [section('other', 'Outra marca', 'disconnected')],
  };
  @override
  Future<List<WhatsAppConnection>> list(Session s, String b) async {
    calls.add('list:$b');
    if (delayed != null) {
      final c = delayed!;
      delayed = null;
      return c.future;
    }
    return [...data[b]!];
  }

  void replace(String b, WhatsAppConnection x) {
    data[b] = [
      for (final i in data[b]!)
        if (i.id == x.id) x else i,
    ];
  }

  @override
  Future<WhatsAppConnection> create(
    Session s,
    String b,
    String name,
    String op,
  ) async {
    calls.add('create:$b');
    creates++;
    final x = section('new-$creates', name, 'disconnected');
    data[b]!.add(x);
    return x;
  }

  @override
  Future<LinkConnectionResult> connect(Session s, String b, String id) async {
    connects++;
    calls.add('connect:$b:$id');
    if (delayedLink != null) {
      final d = delayedLink!;
      delayedLink = null;
      return d.future;
    }
    if (fail) throw const ApiFailure('Sem confirmação');
    final old = data[b]!.singleWhere((i) => i.id == id),
        x = section(id, old.name, 'qr_ready');
    replace(b, x);
    return LinkConnectionResult({'instance': x.raw, 'qr': pixel});
  }

  @override
  Future<LinkConnectionResult> pairing(
    Session s,
    String b,
    String id,
    String phone,
  ) async {
    pairs++;
    calls.add('pair:$b:$id');
    final x = section(
      id,
      data[b]!.singleWhere((i) => i.id == id).name,
      'pairing',
    );
    replace(b, x);
    return LinkConnectionResult({'instance': x.raw, 'code': 'QA00TEST'});
  }

  @override
  Future<LinkConnectionResult> qr(Session s, String b, String id) async {
    polls++;
    final x = data[b]!.singleWhere((i) => i.id == id);
    return LinkConnectionResult({
      'instance': x.raw,
      'qr': x.status == 'qr_ready' ? pixel : null,
    });
  }

  @override
  Future<WhatsAppConnection> disconnect(Session s, String b, String id) async {
    stops++;
    calls.add('stop:$b:$id');
    final x = WhatsAppConnection({
      ...section(
        id,
        data[b]!.singleWhere((i) => i.id == id).name,
        'disconnected',
        prior: true,
      ).raw,
      'manuallyStopped': true,
      'localStopped': true,
      'remoteLogoutConfirmed': false,
    });
    replace(b, x);
    return x;
  }
}

void main() {
  test(
    'HTTP confirms exact organization and validates provider QR/code',
    () async {
      final client = MockClient((req) async {
        expect(req.headers['x-brand-id'], 'brand-a');
        expect(req.headers['authorization'], 'Bearer fixture-token');
        expect(req.followRedirects, false);
        expect(req.url.path, '/api/whatsapp-native/offline/connect');
        expect(jsonDecode(req.body), {'confirm': true});
        return http.Response(
          jsonEncode({
            'success': true,
            'brand_id': 'brand-b',
            'instance': {'id': 'offline'},
          }),
          200,
        );
      });
      await expectLater(
        HttpConnectionsBackend(
          client: client,
        ).connect(session, 'brand-a', 'offline'),
        throwsA(isA<ApiFailure>()),
      );
      expect(decodeConnectionQr(pixel), isNotNull);
      expect(decodeConnectionQr('https://example.com'), isNull);
      expect(decodeConnectionQr('data:image/png;base64,AAAA'), isNull);
      expect(
        LinkConnectionResult({'instance': {}, 'code': 'code wrong'}).code,
        isNull,
      );
    },
  );
  test(
    'organization switch drops stale lists and invalidating mode denies all operations',
    () async {
      final b = Backend(),
          w = Ws(),
          state = ConnectionsController(session, w, b);
      addTearDown(state.dispose);
      await state.initialize();
      expect(state.items.map((i) => i.id), ['live', 'offline']);
      final delayed = Completer<List<WhatsAppConnection>>();
      b.delayed = delayed;
      final old = state.load();
      await state.initialize(
        const BrandChoice('brand-b', 'Outra organização QA'),
      );
      delayed.complete([section('stale', 'Antigo', 'connected')]);
      await old;
      expect(state.items.map((i) => i.id), ['other']);
      w.enabled = false;
      await state.initialize();
      expect(state.ready, false);
      await state.create('New', state.newOperation());
      expect(b.creates, 0);
    },
  );
  test(
    'creation disconnected, only explicit connect, QR clears on background/close/success',
    () async {
      final b = Backend(), state = ConnectionsController(session, Ws(), b);
      addTearDown(state.dispose);
      await state.initialize();
      final x = await state.create('Nova', state.newOperation());
      expect(x!.status, 'disconnected');
      expect(b.connects, 0);
      state.openLink(x);
      expect(b.connects, 0);
      await state.requestLink();
      expect(b.connects, 1);
      expect(state.qr, isNotNull);
      state.suspendLink();
      expect(state.qr, isNull);
      expect(state.code, isNull);
      await state.pollLink();
      expect(state.qr, isNotNull);
      b.replace('brand-a', section(x.id, 'Nova', 'connected'));
      await state.pollLink();
      expect(state.qr, isNull);
      expect(state.selected!.connected, true);
      state.hideLink();
      expect(state.selected, isNull);
    },
  );
  test(
    'late read and action cannot reveal credentials after dialog closed',
    () async {
      final b = Backend(), state = ConnectionsController(session, Ws(), b);
      addTearDown(state.dispose);
      await state.initialize();
      state.openLink(state.items.last);
      final d = Completer<LinkConnectionResult>();
      b.delayedLink = d;
      final work = state.requestLink();
      state.suspendLink();
      d.complete(
        LinkConnectionResult({
          'instance': section('offline', 'Suporte', 'qr_ready').raw,
          'qr': pixel,
        }),
      );
      await work;
      expect(state.qr, null);
      expect(state.selected!.status, 'qr_ready');
      state.hideLink();
      expect(state.selected, null);
    },
  );
  test(
    'pairing restricted and no retry after failure, uncertain remote unlink warns',
    () async {
      final b = Backend(), state = ConnectionsController(session, Ws(), b);
      addTearDown(state.dispose);
      await state.initialize();
      state.openLink(state.items.last);
      b.fail = true;
      await state.requestLink();
      expect(b.connects, 1);
      expect(state.actionError, isNotNull);
      await state.pollLink();
      expect(b.connects, 1);
      expect(state.actionError, isNotNull);
      await state.requestLink(phone: '+55 85 99999-0000');
      expect(b.pairs, 1);
      expect(state.code, 'QA00TEST');
      await state.requestLink(phone: '+55 85 99999-0000');
      expect(b.pairs, 1);
      state.hideLink();
      expect(state.code, isNull);
      await state.disconnect(state.items.first);
      expect(b.stops, 1);
      expect(state.unlinkWarning, isNotNull);
      await state.load(quiet: true);
      expect(state.unlinkWarning, isNotNull);
    },
  );
  testWidgets(
    'responsive connections screen no overflow, explicit QR and disconnect confirmation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final b = Backend(), w = Ws();
      for (final size in [
        const Size(390, 844),
        const Size(820, 1180),
        const Size(1440, 900),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: ConnectionsPage(
              session: session,
              workspace: w,
              backend: b,
              onLogout: () async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Central do WhatsApp'), findsOneWidget);
        expect(find.text('Comercial'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.text('Conectar'));
      await tester.pumpAndSettle();
      expect(find.text('Vincular Suporte'), findsOneWidget);
      expect(b.connects, 0);
      await tester.tap(find.text('Gerar QR code'));
      await tester.pumpAndSettle();
      expect(b.connects, 1);
      expect(find.text('Fechar'), findsOneWidget);
      await tester.tap(find.text('Interromper tentativa'));
      await tester.pumpAndSettle();
      expect(find.text('Interromper tentativa?'), findsOneWidget);
      expect(b.stops, 0);
      await tester.tap(find.widgetWithText(FilledButton, 'Interromper'));
      await tester.pumpAndSettle();
      expect(b.stops, 1);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Desconectar'));
      await tester.pumpAndSettle();
      expect(find.text('Desconectar número?'), findsOneWidget);
      expect(b.stops, 1);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(b.stops, 1);
      await tester.tap(find.text('Desconectar'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Desconectar'));
      await tester.pumpAndSettle();
      expect(b.stops, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
