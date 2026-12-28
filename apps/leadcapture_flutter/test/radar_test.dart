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

class Preferences implements RadarPreferenceStore {
  final saved = <String, JsonMap>{};
  @override
  Future<JsonMap?> read(Session s, String b) async => saved[b];
  @override
  Future<void> write(Session s, String b, JsonMap state) async {
    saved[b] = state;
  }
}

class Backend implements RadarBackend {
  final calls = <String>[];
  Completer<RadarResult>? pending;
  bool failCapture = false, failReceipt = false;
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
    return RadarResult([lead], 0, false);
  }

  @override
  Future<CaptureReceipt> capture(
    Session s,
    String b,
    String q,
    String l,
    RadarFilters f,
    List<RadarProspect> selected, {
    required bool validate,
  }) async {
    calls.add('capture:$b:$validate');
    if (failCapture) throw const ApiFailure('Tempo excedido');
    return failReceipt
        ? const CaptureReceipt(0, 0, 1, 0, {})
        : const CaptureReceipt(1, 0, 0, 0, {'p1'});
  }
}

void main() {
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
        c = RadarController(session, w, a, p);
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
        c = RadarController(session, w, a, Preferences());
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
        c = RadarController(session, w, a, Preferences());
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
    final a = Backend(), c = RadarController(session, Ws(), a, Preferences());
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
        c = RadarController(session, w, a, Preferences());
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
          c = RadarController(session, Ws(), a, Preferences());
      await c.initialize();
      await c.search();
      c.selectAll();
      await c.capture(validate: false);
      expect(c.uncertain, isTrue);
      await c.capture(validate: false);
      expect(a.calls.where((x) => x.startsWith('capture')).length, 1);
      await c.search();
      expect(c.uncertain, isTrue);
      c.reconciled();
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
            'mode': 'crm_only',
            'total': 1,
            'created': 1,
            'validation_queued': 0,
            'distribution_queued': 0,
            'automation': {'enabled': false},
            'results': [
              {'place_id': 'p1', 'status': 'created'},
            ],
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
    );
    expect(receipt.created, 1);
    final b = jsonDecode(calls.last.body);
    expect(b['mode'], 'crm_only');
    expect(b['validateWhatsApp'], false);
    expect(b.containsKey('executeAutomation'), false);
    expect(calls.last.url.path, '/api/leads/radar-capture');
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
      ),
      throwsA(isA<ApiFailure>()),
    );
  });
}
