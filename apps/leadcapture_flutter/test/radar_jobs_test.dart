import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/radar/api.dart';
import 'package:leadcapture_flutter/src/radar/jobs_page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';

class Drafts implements RadarJobDraftStore {
  JsonMap? pending;
  bool block = false;
  @override
  Future<JsonMap?> read(Session s, String b) async => pending;
  @override
  Future<void> write(Session s, String b, JsonMap j) async {
    if (block) throw StateError('storage blocked');
    pending = Map.of(j);
  }

  @override
  Future<void> clear(Session s, String b) async {
    pending = null;
  }
}

class Fixture {
  final jobs = <JsonMap>[];
  final creates = <JsonMap>[];
  bool loseReply = false;
  late final HttpRadarBackend backend = HttpRadarBackend(
    pilotUrl: 'https://qa123.supabase.co/functions/v1/radar-pilot',
    client: MockClient((r) async {
      expect(r.url.host, 'qa123.supabase.co');
      expect(r.headers['x-brand-id'], 'brand-a');
      final route = r.url.path.split('/').last;
      final base = {'success': true, 'brand_id': 'brand-a'};
      if (route == 'radar-jobs') {
        return http.Response(jsonEncode({...base, 'jobs': jobs}), 200);
      }
      final body = object(jsonDecode(r.body));
      if (route == 'radar-jobs-create') {
        creates.add(body);
        expect(body['confirm'], true);
        expect(body['validateWhatsApp'], false);
        final job = {
          'job_id': body['jobId'],
          'status': 'scheduled',
          'query': body['query'],
          'location_label': body['location'],
          'run_at': body['runAt'],
          'max_results': body['maxResults'],
        };
        if (!jobs.any((j) => j['job_id'] == job['job_id'])) jobs.add(job);
        if (loseReply) {
          loseReply = false;
          return http.Response('{"success":false}', 503);
        }
        return http.Response(jsonEncode({...base, 'job': job}), 200);
      }
      if (route == 'radar-jobs-cancel') {
        final j = jobs.firstWhere((x) => x['job_id'] == body['jobId']);
        j['status'] = 'cancelled';
        return http.Response(jsonEncode({...base, 'job': j}), 200);
      }
      throw StateError('not allowed: $route');
    }),
  );
}

Widget screen(Fixture f, Drafts d) => MaterialApp(
  theme: leadTheme(),
  home: RadarJobsPage(
    backend: f.backend,
    session: const Session('fixture-token', {'id': 'qa'}),
    brand: const BrandChoice('brand-a', 'Aurora Studio QA'),
    initialQuery: 'Restaurante',
    location: 'Fortaleza, CE',
    point: const LatLng(-3.73, -38.52),
    radius: 3000,
    drafts: d,
  ),
);

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('agendar e cancelar em ${size.width}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final f = Fixture(), d = Drafts();
      await t.pumpWidget(screen(f, d));
      await t.pumpAndSettle();
      expect(find.text('Captação agendada'), findsOneWidget);
      final button = find.text('Confirmar agendamento');
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pumpAndSettle();
      expect(f.creates.length, 1);
      expect(d.pending, isNull);
      expect(find.text('Agendada'), findsOneWidget);
      await t.ensureVisible(find.text('Cancelar'));
      await t.tap(find.text('Cancelar'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancelar tarefa'));
      await t.pumpAndSettle();
      expect(find.text('Cancelada'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('perda da resposta mantém marcador e restaura sem duplicar', (
    t,
  ) async {
    t.view.physicalSize = const Size(820, 1180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final f = Fixture()..loseReply = true, d = Drafts();
    await t.pumpWidget(screen(f, d));
    await t.pumpAndSettle();
    await t.tap(find.text('Confirmar agendamento'));
    await t.pumpAndSettle();
    expect(d.pending, isNotNull);
    expect(f.creates.length, 1);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.pumpWidget(screen(f, d));
    await t.pumpAndSettle();
    expect(d.pending, isNull);
    expect(find.text('Agendamento recuperado da fila.'), findsOneWidget);
    expect(f.creates.length, 1);
    expect(f.jobs.length, 1);
  });
  testWidgets('sem marcador local não despacha', (t) async {
    final f = Fixture(), d = Drafts()..block = true;
    await t.pumpWidget(screen(f, d));
    await t.pumpAndSettle();
    final b = find.text('Confirmar agendamento');
    await t.ensureVisible(b);
    await t.tap(b);
    await t.pumpAndSettle();
    expect(f.creates, isEmpty);
  });
}
