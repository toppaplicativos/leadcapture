import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/radar/api.dart';
import 'package:leadcapture_flutter/src/radar/controller.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});
const point = LatLng(-3.73, -38.52);
final lead = RadarProspect({
  'id': 'p1',
  'placeId': 'p1',
  'name': 'Empresa QA',
  'captureStatus': 'new',
  'location': {'latitude': point.latitude, 'longitude': point.longitude},
});

class Ws extends FakeWorkspace {
  bool blocked = false;
  @override
  Future<WorkspaceAccess> access(Session s, String id) async => WorkspaceAccess(
    brandActive: true,
    maintenance: false,
    agentEnabled: true,
    modules: {'prospect_radar': !blocked, 'whatsapp': true},
  );
}

class UnavailableWorkspace extends FakeWorkspace {
  @override
  Future<BrandSet> brands(Session s) => throw StateError('VPS desligada');
  @override
  Future<WorkspaceAccess> access(Session s, String id) =>
      throw StateError('VPS desligada');
  @override
  Future<void> activateBrand(Session s, String id) =>
      throw StateError('VPS desligada');
}

class Preferences implements RadarPreferenceStore {
  final saved = <String, JsonMap>{};
  @override
  Future<JsonMap?> read(Session s, String b) async => saved[b];
  @override
  Future<void> write(Session s, String b, JsonMap state) async {
    saved[b] = state;
  }
}

class MemoryOperations implements RadarOperationStore {
  final saved = <String, String>{};
  bool failWrite = false;
  String key(Session s, String b) => '${s.user['id']}:$b';
  @override
  Future<String?> read(Session s, String b) async => saved[key(s, b)];
  @override
  Future<void> put(Session s, String b, String id) async {
    if (failWrite) throw StateError('Storage unavailable');
    saved[key(s, b)] = id;
  }

  @override
  Future<void> clear(Session s, String b) async {
    saved.remove(key(s, b));
  }
}

const opId = '1234567890abcdef1234567890abcdef';

class Backend implements RadarBackend {
  final calls = <String>[];
  Completer<RadarResult>? pending;
  bool failCapture = false,
      failReceipt = false,
      dropAfterCommit = false,
      failStatus = false;
  List<RadarProspect> results = [lead];
  final ledger = <String, RadarOperation>{};
  final policies = <RadarAutoPolicy?>[];
  final sizes = <int>[];
  String key(Session s, String b, String id) => '${s.user['id']}:$b:$id';
  @override
  Future<RadarOperationsSnapshot> operations(
    Session s,
    String b, {
    String? operationId,
  }) async {
    if (failStatus) throw const ApiFailure('Sem recibos');
    final prefix = '${s.user['id']}:$b:';
    final blocks = ledger.entries
        .where((e) => e.key.startsWith(prefix) && e.value.blocking)
        .toList();
    return RadarOperationsSnapshot(
      operationId == null ? null : ledger[key(s, b, operationId)],
      blocks.isEmpty ? null : blocks.first.value,
      recent: ledger.entries
          .where((e) => e.key.startsWith(prefix) && e.value.receipt != null)
          .map((e) => e.value)
          .toList(),
    );
  }

  @override
  Future<RadarOperation> closeOperation(
    Session s,
    String b,
    String id, {
    required bool acknowledge,
  }) async {
    final old = ledger[key(s, b, id)];
    if (old?.status == 'running') return old!;
    final next = old == null
        ? RadarOperation(id, 'cancelled', {}, null)
        : old.status == 'review' && acknowledge
        ? RadarOperation(id, 'acknowledged', old.placeIds, old.receipt)
        : old;
    ledger[key(s, b, id)] = next;
    return next;
  }

  @override
  Future<JsonMap> restore(Session s, String b) async {
    calls.add('restore:$b');
    return b == 'brand-a'
        ? {
            'query': 'Café',
            'location': 'Fortaleza',
            'placeLat': point.latitude,
            'placeLng': point.longitude,
            'radius': 3,
            'autoCapture': true,
            'automate': true,
          }
        : {
            'query': 'Academia',
            'location': 'Caucaia',
            'placeLat': null,
            'placeLng': null,
            'autoCapture': true,
            'automate': true,
          };
  }

  @override
  Future<List<RadarPlace>> locations(Session s, String b, String q) async {
    calls.add('location:$b');
    return [const RadarPlace('Caucaia', point)];
  }

  @override
  Future<RadarResult> explore(
    Session s,
    String b,
    String q,
    LatLng p,
    RadarFilters f,
  ) async {
    calls.add('explore:$b');
    if (pending != null) return pending!.future;
    return RadarResult(results, 0, false);
  }

  @override
  Future<RadarOperation> capture(
    Session s,
    String b,
    String q,
    String l,
    RadarFilters f,
    List<RadarProspect> selected, {
    required bool validate,
    required String operationId,
    RadarAutoPolicy? auto,
    String? draftTemplate,
  }) async {
    calls.add('capture:$b:$validate');
    policies.add(auto);
    sizes.add(selected.length);
    if (failCapture) throw const ApiFailure('Tempo excedido');
    final ids = selected.map((p) => p.id).toSet();
    final receipt = failReceipt
        ? CaptureReceipt(0, 0, ids.length, 0, {})
        : CaptureReceipt(ids.length, 0, 0, validate ? ids.length : 0, ids);
    final op = RadarOperation(
      operationId,
      failReceipt ? 'review' : 'completed',
      ids,
      receipt,
    );
    ledger[key(s, b, operationId)] = op;
    if (dropAfterCommit) throw const ApiFailure('Resposta perdida');
    return op;
  }
}

void main() {
  test('piloto retoma sessão e captura sem consultar a API VPS', () async {
    const pilot = 'https://qa123.supabase.co/functions/v1/radar-pilot';
    final calls = <String>[];
    final api = HttpRadarBackend(
      pilotUrl: pilot,
      client: MockClient((r) async {
        expect(r.url.host, 'qa123.supabase.co');
        expect(r.headers['Authorization'], 'Bearer fixture-token');
        final suffix = r.url.path.split('/').last;
        calls.add(suffix);
        final base = {'success': true, 'brand_id': 'brand-a'};
        final Map<String, dynamic> data = switch (suffix) {
          'radar-context' => {
            ...base,
            'user': {'id': 'qa', 'account_kind': 'org'},
            'brand': {'id': 'brand-a', 'name': 'Marca QA', 'status': 'active'},
            'entitlements': {
              'brand': {'active': true},
              'maintenance_mode': false,
              'modules': {'prospect_radar': true, 'whatsapp': false},
            },
          },
          'radar-state' => {...base, 'state': {}},
          'radar-operations' => {
            ...base,
            'operation': null,
            'unresolved': null,
          },
          'radar-location' => {
            ...base,
            'locations': [
              {
                'label': 'Fortaleza',
                'latitude': point.latitude,
                'longitude': point.longitude,
              },
            ],
          },
          'radar-explore' => {
            ...base,
            'radius': 3000,
            'center': {
              'latitude': point.latitude,
              'longitude': point.longitude,
            },
            'leads': [
              {...lead.data, 'pilotTicket': 'fixture-ticket'},
            ],
          },
          'radar-capture-v2' => {
            ...base,
            'operation': {
              'operation_id': jsonDecode(r.body)['operationId'],
              'status': 'completed',
              'place_ids': ['p1'],
              'receipt': {
                ...base,
                'operation_id': jsonDecode(r.body)['operationId'],
                'mode': 'crm_only',
                'total': 1,
                'created': 1,
                'validation_queued': 0,
                'distribution_queued': 0,
                'automation': {'enabled': false, 'queued_jobs': 0},
                'results': [
                  {'place_id': 'p1', 'status': 'created'},
                ],
              },
            },
          },
          _ => throw StateError('Solicitação não esperada: $suffix'),
        };
        if (suffix == 'radar-capture-v2') {
          final body = jsonDecode(r.body);
          expect(body['validateWhatsApp'], false);
          expect(body['leads'][0]['pilotTicket'], 'fixture-ticket');
        }
        return http.Response(jsonEncode(data), 200);
      }),
    );
    final verified = await api.verifyPilot(session.token);
    expect(verified.user['id'], 'qa');
    final controller = RadarController(
      verified,
      UnavailableWorkspace(),
      api,
      Preferences(),
      operationStore: MemoryOperations(),
    );
    await controller.initialize();
    expect(controller.allowed, true);
    expect(controller.access?.modules['whatsapp'], false);
    controller.updateQuery('Café');
    await controller.lookup('Fortaleza');
    controller.choose(controller.choices.single);
    await controller.search();
    controller.toggle(controller.items.single);
    await controller.capture(validate: false);
    expect(controller.receipt?.created, 1);
    expect(
      calls,
      containsAllInOrder([
        'radar-context',
        'radar-context',
        'radar-state',
        'radar-operations',
        'radar-location',
        'radar-explore',
        'radar-context',
        'radar-capture-v2',
      ]),
    );
    controller.dispose();
  });
  test('piloto falha sem fallback e jamais reenvia captura para VPS', () async {
    var tried = 0;
    final api = HttpRadarBackend(
      pilotUrl: 'https://qa123.supabase.co/functions/v1/radar-pilot',
      client: MockClient((r) async {
        tried++;
        expect(r.url.host, 'qa123.supabase.co');
        return http.Response(
          '{"success":false,"error":"radar_pilot_unavailable"}',
          503,
        );
      }),
    );
    await expectLater(
      api.explore(session, 'brand-a', 'Café', point, const RadarFilters()),
      throwsA(isA<ApiFailure>()),
    );
    expect(tried, 1);
    expect(
      () => HttpRadarBackend(
        pilotUrl: 'https://evil.test/functions/v1/radar-pilot',
      ),
      throwsArgumentError,
    );
    await expectLater(
      api.capture(
        session,
        'brand-a',
        'Café',
        'Fortaleza',
        const RadarFilters(),
        [lead],
        validate: true,
        operationId: opId,
      ),
      throwsA(isA<ApiFailure>()),
    );
    expect(tried, 1);
  });

  test('coords invalidas não viram zero; zero real é permitido', () {
    expect(coordinates(null, null), isNull);
    expect(coordinates('', 0), isNull);
    expect(coordinates(double.nan, 2), isNull);
    expect(coordinates(91, 1), isNull);
    expect(coordinates(0, 0), const LatLng(0, 0));
  });
  test('restauro de duas marcas e pan não pesquisam nem capturam', () async {
    final w = Ws(),
        a = Backend(),
        p = Preferences(),
        c = RadarController(
          session,
          w,
          a,
          p,
          operationStore: MemoryOperations(),
        );
    await c.initialize();
    expect(c.center, point);
    expect(c.query, 'Café');
    expect(a.calls, ['restore:brand-a']);
    c.move(const LatLng(-3.74, -38.52));
    expect(a.calls.length, 1);
    await c.initialize(
      w.items.isEmpty ? null : const BrandChoice('brand-b', 'B'),
    );
    expect(c.center, isNull);
    expect(c.canSearch, isFalse);
    expect(c.query, 'Academia');
    expect(a.calls, ['restore:brand-a', 'restore:brand-b']);
    await c.lookup('Caucaia');
    expect(c.choices.single.label, 'Caucaia');
    expect(c.center, isNull);
    c.choose(c.choices.single);
    await c.search();
    expect(a.calls.last, 'explore:brand-b');
    expect(c.items.length, 1);
    expect(c.canCapture, isFalse);
    c.dispose();
  });
  test('resposta atrasada de A não aparece em B', () async {
    final w = Ws(),
        a = Backend(),
        c = RadarController(
          session,
          w,
          a,
          Preferences(),
          operationStore: MemoryOperations(),
        );
    await c.initialize();
    a.pending = Completer();
    final searching = c.search();
    await c.initialize(const BrandChoice('brand-b', 'B'));
    a.pending!.complete(RadarResult([lead], 0, false));
    await searching;
    expect(c.items, isEmpty);
    expect(c.brand!.id, 'brand-b');
    expect(c.center, isNull);
    expect(a.calls.where((v) => v.startsWith('capture')), isEmpty);
    c.dispose();
  });
  test('captura explícita, revalidação e recibo sem automação', () async {
    final w = Ws(),
        a = Backend(),
        c = RadarController(
          session,
          w,
          a,
          Preferences(),
          operationStore: MemoryOperations(),
        );
    await c.initialize();
    await c.search();
    await c.capture(validate: false);
    expect(a.calls.where((v) => v.startsWith('capture')), isEmpty);
    c.toggle(c.items.first);
    expect(c.canCapture, isTrue);
    await c.capture(validate: false);
    expect(a.calls.last, 'capture:brand-a:false');
    expect(c.items.single.captured, isTrue);
    expect(c.receipt!.created, 1);
    expect(c.selection, isEmpty);
    c.dispose();
  });
  test('mudança de área invalida seleção e bloqueia envio', () async {
    final a = Backend(),
        c = RadarController(
          session,
          Ws(),
          a,
          Preferences(),
          operationStore: MemoryOperations(),
        );
    await c.initialize();
    await c.search();
    c.selectAll();
    c.move(const LatLng(-3.74, -38.52));
    expect(c.canCapture, isFalse);
    await c.capture(validate: false);
    expect(a.calls.where((x) => x.startsWith('capture')), isEmpty);
    c.dispose();
  });
  test('permissão revogada após seleção impede POST', () async {
    final w = Ws(),
        a = Backend(),
        c = RadarController(
          session,
          w,
          a,
          Preferences(),
          operationStore: MemoryOperations(),
        );
    await c.initialize();
    await c.search();
    c.selectAll();
    w.blocked = true;
    await c.capture(validate: false);
    expect(a.calls.where((x) => x.startsWith('capture')), isEmpty);
    expect(c.allowed, isFalse);
    c.dispose();
  });
  test(
    'resposta perdida não permite repetir, atualização e revisão explícita',
    () async {
      final a = Backend()..failCapture = true,
          c = RadarController(
            session,
            Ws(),
            a,
            Preferences(),
            operationStore: MemoryOperations(),
          );
      await c.initialize();
      await c.search();
      c.selectAll();
      await c.capture(validate: false);
      expect(c.uncertain, isTrue);
      await c.capture(validate: false);
      expect(a.calls.where((x) => x.startsWith('capture')).length, 1);
      await c.search();
      expect(c.uncertain, isTrue);
      await c.recover();
      await c.closePending(acknowledge: false);
      expect(c.uncertain, isFalse);
      c.dispose();
    },
  );
  test('API separa exploração de captura e exige recibo com marca', () async {
    final calls = <http.Request>[];
    final api = HttpRadarBackend(
      client: MockClient((r) async {
        calls.add(r);
        expect(r.headers['x-brand-id'], 'brand-a');
        if (r.url.path.endsWith('radar-explore')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'brand-a',
              'radius': 3000,
              'center': {
                'latitude': point.latitude,
                'longitude': point.longitude,
              },
              'leads': [lead.data],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'brand_id': 'brand-a',
            'operation': {
              'operation_id': opId,
              'status': 'completed',
              'place_ids': ['p1'],
              'receipt': {
                'success': true,
                'brand_id': 'brand-a',
                'operation_id': opId,
                'mode': 'crm_only',
                'total': 1,
                'created': 1,
                'validation_queued': 0,
                'distribution_queued': 0,
                'automation': {'enabled': false, 'queued_jobs': 0},
                'results': [
                  {'place_id': 'p1', 'status': 'created'},
                ],
              },
            },
          }),
          200,
        );
      }),
    );
    final r = await api.explore(
      session,
      'brand-a',
      'Café',
      point,
      const RadarFilters(),
    );
    expect(r.items.single.id, 'p1');
    expect(calls.single.url.path, '/api/leads/radar-explore');
    final receipt = await api.capture(
      session,
      'brand-a',
      'Café',
      'Fortaleza',
      const RadarFilters(),
      [lead],
      validate: false,
      operationId: opId,
    );
    expect(receipt.receipt!.created, 1);
    final b = jsonDecode(calls.last.body);
    expect(b['mode'], 'crm_only');
    expect(b['validateWhatsApp'], false);
    expect(b.containsKey('executeAutomation'), false);
    expect(calls.last.url.path, '/api/leads/radar-capture-v2');
  });
  test('API rejeita escopo divergente e recibo legado', () async {
    final api = HttpRadarBackend(
      client: MockClient(
        (r) async => http.Response(
          '{"success":true,"brand_id":"brand-b","leads":[]}',
          200,
        ),
      ),
    );
    await expectLater(
      api.explore(session, 'brand-a', 'Café', point, const RadarFilters()),
      throwsA(isA<ApiFailure>()),
    );
    final legacy = HttpRadarBackend(
      client: MockClient(
        (r) async =>
            http.Response('{"success":true,"created":1,"total":1}', 200),
      ),
    );
    await expectLater(
      legacy.capture(
        session,
        'brand-a',
        'Café',
        'Fortaleza',
        const RadarFilters(),
        [lead],
        validate: false,
        operationId: opId,
      ),
      throwsA(isA<ApiFailure>()),
    );
  });

  test(
    'committed capture with lost reply is recovered after full controller restart, no repeat',
    () async {
      final backend = Backend()..dropAfterCommit = true,
          store = MemoryOperations(),
          prefs = Preferences(),
          ws = Ws();
      var c = RadarController(
        session,
        ws,
        backend,
        prefs,
        operationStore: store,
      );
      await c.initialize();
      await c.search();
      c.selectAll();
      await c.capture(validate: false);
      expect(c.uncertain, true);
      expect(store.saved.length, 1);
      expect(backend.sizes, [1]);
      c.dispose();
      c = RadarController(session, ws, backend, prefs, operationStore: store);
      await c.initialize();
      expect(c.uncertain, false);
      expect(c.receipt?.created, 1);
      expect(store.saved, isEmpty);
      expect(c.autoArmed, false);
      expect(backend.sizes, [1]);
      c.dispose();
    },
  );
  test(
    'auto session caps attempted contacts and deduplicates areas; no restore re-arm',
    () async {
      RadarProspect make(int i) => RadarProspect({
        'id': 'p$i',
        'name': 'QA $i',
        'location': {'latitude': point.latitude, 'longitude': point.longitude},
      });
      final a = Backend()..results = List.generate(8, make);
      final w = Ws(),
          p = Preferences(),
          m = MemoryOperations(),
          c = RadarController(session, w, a, p, operationStore: m);
      await c.initialize();
      expect(a.sizes, isEmpty);
      await c.armAuto(10, validate: false);
      expect(c.autoArmed, true);
      expect(c.autoProcessed, 8);
      await c.search();
      expect(a.sizes, [8]);
      a.results = List.generate(8, (i) => make(8 + i));
      c.move(const LatLng(-3.731, -38.52));
      await c.search();
      expect(a.sizes, [8, 2]);
      expect(c.autoProcessed, 10);
      expect(c.autoCreated, 10);
      expect(c.autoArmed, false);
      expect(a.policies.map((x) => x?.runId).toSet().length, 1);
      c.dispose();
      final restarted = RadarController(session, w, a, p, operationStore: m);
      await restarted.initialize();
      expect(restarted.autoArmed, false);
      expect(a.sizes, [8, 2]);
      restarted.dispose();
    },
  );
  test('pause during delayed browse prevents capture', () async {
    final a = Backend(),
        c = RadarController(
          session,
          Ws(),
          a,
          Preferences(),
          operationStore: MemoryOperations(),
        );
    await c.initialize();
    a.pending = Completer();
    final arming = c.armAuto(10, validate: false);
    c.pauseAuto();
    a.pending!.complete(RadarResult([lead], 0, false));
    await arming;
    expect(a.sizes, isEmpty);
    expect(c.autoArmed, false);
    c.dispose();
  });
  test(
    'durable pending server operation blocks even without local marker; independent brand',
    () async {
      final a = Backend(), w = Ws(), store = MemoryOperations();
      a.ledger[a.key(session, 'brand-a', opId)] = const RadarOperation(
        opId,
        'running',
        {'p1'},
        null,
      );
      final c = RadarController(
        session,
        w,
        a,
        Preferences(),
        operationStore: store,
      );
      await c.initialize();
      expect(c.uncertain, true);
      expect(c.canArm, false);
      expect(c.pendingId, opId);
      await c.closePending(acknowledge: true);
      expect(c.uncertain, true);
      await c.initialize(const BrandChoice('brand-b', 'B'));
      expect(c.uncertain, false);
      expect(c.pendingId, isNull);
      await c.initialize(const BrandChoice('brand-a', 'A'));
      expect(c.uncertain, true);
      expect(c.pendingId, opId);
      expect(a.sizes, isEmpty);
      c.dispose();
    },
  );
  test(
    'failed local reservation does not dispatch; status failure blocks auto',
    () async {
      final a = Backend(),
          m = MemoryOperations(),
          c = RadarController(
            session,
            Ws(),
            a,
            Preferences(),
            operationStore: m,
          );
      await c.initialize();
      await c.search();
      c.selectAll();
      m.failWrite = true;
      await c.capture(validate: false);
      expect(a.sizes, isEmpty);
      expect(c.uncertain, true);
      c.dispose();
      a.failStatus = true;
      final next = RadarController(
        session,
        Ws(),
        a,
        Preferences(),
        operationStore: MemoryOperations(),
      );
      await next.initialize();
      expect(next.canArm, false);
      expect(next.operationsReady, false);
      next.dispose();
    },
  );
  test(
    'recent draft receipts restore on reload only for the verified brand',
    () async {
      final a = Backend(), w = Ws(), m = MemoryOperations();
      final draft = const RadarDraft('p1', 'Empresa QA', 'Olá, Empresa QA.');
      a.ledger[a.key(session, 'brand-a', opId)] = RadarOperation(
        opId,
        'completed',
        {'p1'},
        CaptureReceipt(1, 0, 0, 0, {'p1'}, drafts: [draft]),
      );
      final c = RadarController(
        session,
        w,
        a,
        Preferences(),
        operationStore: m,
      );
      await c.initialize();
      expect(c.drafts['p1']?.text, draft.text);
      expect(c.autoArmed, false);
      await c.initialize(const BrandChoice('brand-b', 'B'));
      expect(c.drafts, isEmpty);
      expect(a.sizes, isEmpty);
      c.dispose();
    },
  );
}
