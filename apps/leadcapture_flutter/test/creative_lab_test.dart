import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/creatives/api.dart';
import 'package:leadcapture_flutter/src/creatives/lab_api.dart';
import 'package:leadcapture_flutter/src/creatives/lab_results.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'creative_preview_test.dart' as b;

final draftId = List.filled(40, 'd').join(),
    jobId = List.filled(40, 'e').join(),
    fp = List.filled(64, 'a').join();
const models = [
  {
    'function_key': 'image.product.studio',
    'provider': 'atlas',
    'model': 'google/gemini-3.1-flash-image',
  },
  {
    'function_key': 'text.composition.director',
    'provider': 'atlas',
    'model': 'google/gemini-2.5-flash-lite',
  },
];
LabMap makeBalance(int reserved, int used) => {
  'period': '2026-12',
  'quota': 24,
  'reserved': reserved,
  'used': used,
  'available': 24 - reserved - used,
  'mode': 'synthetic',
  'charged_credits': 0,
};
final planned = [
  for (final f in ['1:1', '9:16'])
    for (final text in [true, false])
      {'format': f, 'variation': 1, 'with_text': text},
].asMap().entries.map((e) => {'ordinal': e.key + 1, ...e.value}).toList();

class LabFake extends b.Fake
    implements CreativeLabBackend, CreativeLabResultsBackend {
  LabFake() {
    saved = {
      'id': draftId,
      'revision': 1,
      'product': b.items[0],
      'brief': {
        ...map(b.previewMap('p1', 'promo')['brief']),
        'formats': ['1:1', '9:16'],
        'with_without_text': true,
      },
      'state': 'private_draft',
      'charged_credits': 0,
    };
  }
  String? status, operation;
  int reserved = 0, used = 0, prepareCalls = 0, runCalls = 0;
  bool losePrepare = false;
  LabMap get job => {
    'id': jobId,
    'operation_id': operation,
    'fingerprint': fp,
    'draft_id': draftId,
    'draft_revision': 1,
    'title': 'Kit Ritual Aurora',
    'period': '2026-12',
    'models': models,
    'status': status,
    'mode': 'synthetic',
    'charged_credits': 0,
    'outputs': planned
        .map(
          (x) => {
            ...x,
            'status': switch (status) {
              'queued' => 'reserved',
              'accepted' => 'accepted',
              'completed' => 'completed',
              'uncertain' => x['ordinal'] == 1 ? 'uncertain' : 'rejected',
              _ => 'rejected',
            },
            'receipt': status == 'accepted' || status == 'completed'
                ? 'qa-${(x['ordinal'] as int).toRadixString(16).padLeft(24, '0')}'
                : null,
            'reason': null,
            'attempts': status == 'queued' ? 0 : 1,
          },
        )
        .toList(),
  };
  int resultCalls = 0;
  LabMap resultMap(LabJob j, LabOutput o) {
    final fixture = [1, 2, 5, 6][o.ordinal - 1];
    final bytes = File(
      'test/fixtures/qa-result-$fixture.webp',
    ).readAsBytesSync();
    return {
      'job_id': j.id,
      'ordinal': o.ordinal,
      'receipt': o.receipt,
      'sha256': crypto.sha256.convert(bytes).toString(),
      'width': o.format == '1:1' ? 960 : 540,
      'height': 960,
      'mime': 'image/webp',
      'format': o.format,
      'size': bytes.length,
      'base64': base64Encode(bytes),
      'source': 'local_qa_fixture',
      'mode': 'synthetic',
      'charged_credits': 0,
    };
  }

  @override
  Future<LabResult> labResult(
    Session s,
    String brand,
    LabJob j,
    LabOutput o,
  ) async {
    resultCalls++;
    return LabResult.from(resultMap(j, o), j, o);
  }

  @override
  Future<LabSnapshot> labList(Session s, String brand) async =>
      LabSnapshot.from({
        'balance': makeBalance(reserved, used),
        'jobs': status == null ? [] : [job],
        'more': false,
        'mode': 'synthetic',
        'charged_credits': 0,
      });
  @override
  Future<LabQuote> labQuote(
    Session s,
    String brand,
    String draft,
    int revision,
  ) async => LabQuote.from({
    'fingerprint': fp,
    'draft_id': draft,
    'draft_revision': revision,
    'title': 'Kit Ritual Aurora',
    'period': '2026-12',
    'models': models,
    'outputs': planned,
    'units': 4,
    'balance': makeBalance(reserved, used),
    'mode': 'synthetic',
    'charged_credits': 0,
  });
  @override
  Future<LabJob> labPrepare(
    Session s,
    String brand,
    LabQuote q,
    String op,
  ) async {
    prepareCalls++;
    if (operation == null) {
      operation = op;
      status = 'queued';
      reserved = 4;
    } else {
      expect(op, operation);
    }
    if (losePrepare) {
      losePrepare = false;
      throw StateError('lost response');
    }
    return LabJob.from(job);
  }

  @override
  Future<LabJob> labRun(
    Session s,
    String brand,
    String id,
    String scenario,
  ) async {
    runCalls++;
    if (status == 'queued' && scenario == 'lost_ack') {
      status = 'accepted';
    } else if (status == 'accepted' && scenario == 'recover') {
      status = 'completed';
      used = 4;
      reserved = 0;
    } else if (status == 'queued' && scenario == 'unknown') {
      status = 'uncertain';
      reserved = 1;
    }
    return LabJob.from(job);
  }
}

class DelayedLabFake extends LabFake {
  final gate = Completer<LabResult>();
  @override
  Future<LabResult> labResult(
    Session s,
    String brand,
    LabJob job,
    LabOutput output,
  ) {
    if (output.ordinal == 1) return gate.future;
    return super.labResult(s, brand, job, output);
  }
}

Future<void> tap(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      260,
      scrollable: find.byType(Scrollable).last,
    );
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> waitImage(WidgetTester t) async {
  final f = find.byKey(const Key('lab-result-image'));
  final w = t.widget<Image>(f);
  await t.runAsync(() async {
    await precacheImage(w.image, t.element(f));
    await Future<void>.delayed(const Duration(milliseconds: 80));
  });
  await t.pumpAndSettle();
  final raw = find.descendant(of: f, matching: find.byType(RawImage));
  expect(t.widget<RawImage>(raw).image, isNotNull);
}

Future<void> choose(WidgetTester t) async {
  await tap(t, find.byKey(const Key('creative-lab-entry')));
  await tap(t, find.byKey(const Key('lab-draft')));
  await tap(t, find.text('Kit Ritual Aurora · v1').last);
  await tap(t, find.byKey(const Key('lab-quote')));
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final path = Platform.environment['LC_MATERIAL_ICONS'];
    if (path != null) {
      final bytes = await File(path).readAsBytes();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'generation studio quote and durable receipt recovery ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        if (size.width == 1440) {
          debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
        }
        final api = LabFake();
        await t.pumpWidget(b.app(api));
        await t.pumpAndSettle();
        await choose(t);
        expect(find.text('4 peças planejadas'), findsOneWidget);
        await b.cap(t, '${size.width.toInt()}-01-proposta');
        await tap(t, find.byKey(const Key('lab-prepare')));
        expect(find.text('Aprovar simulação?'), findsOneWidget);
        await b.cap(t, '${size.width.toInt()}-02-confirmacao');
        await tap(t, find.text('Confirmar simulação'));
        expect(api.reserved, 4);
        expect(api.used, 0);
        await t.pumpAndSettle();
        await b.cap(t, '${size.width.toInt()}-03-fila');
        final scenario = find.widgetWithText(
          DropdownButtonFormField<String>,
          'Cenário de teste',
        );
        await tap(t, scenario);
        await tap(t, find.text('Resposta perdida após aceite').last);
        await tap(t, find.byKey(const Key('lab-execute')));
        expect(api.status, 'accepted');
        expect(api.reserved, 4);
        await b.cap(t, '${size.width.toInt()}-04-aceite');
        await tap(t, find.byKey(const Key('lab-recover')));
        expect(api.used, 4);
        expect(api.reserved, 0);
        expect(api.status, 'completed');
        await b.cap(t, '${size.width.toInt()}-05-resultados');
        await tap(t, find.byKey(const Key('lab-open-results')));
        expect(find.text('Resultados'), findsOneWidget);
        expect(find.textContaining('Integridade conferida'), findsOneWidget);
        expect(api.resultCalls, 1);
        await waitImage(t);
        await b.cap(t, '${size.width.toInt()}-07-colecao');
        await tap(t, find.byKey(const ValueKey('result-piece-2')));
        expect(api.resultCalls, 2);
        await waitImage(t);
        await b.cap(t, '${size.width.toInt()}-08-sem-texto');
        await tap(t, find.byKey(const ValueKey('result-piece-3')));
        expect(api.resultCalls, 3);
        await waitImage(t);
        await b.cap(t, '${size.width.toInt()}-09-story');
        expect(api.runCalls, 2);
        final back = find.byKey(const Key('lab-results-back'));
        if (back.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            back,
            -220,
            scrollable: find
                .descendant(
                  of: find.byKey(const Key('lab-results-scroll')),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        }
        await tap(t, back);
        await tap(t, find.byKey(const Key('lab-open-results')));
        expect(api.resultCalls, 4);
        expect(api.runCalls, 2);
        expect(t.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
  testWidgets(
    'lost prepare retry uses same operation and uncertain remains reserved',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = LabFake()..losePrepare = true;
      await t.pumpWidget(b.app(api));
      await t.pumpAndSettle();
      await choose(t);
      await tap(t, find.byKey(const Key('lab-prepare')));
      await tap(t, find.text('Confirmar simulação'));
      final op = api.operation;
      expect(find.text('Recuperar reserva'), findsOneWidget);
      await tap(t, find.byKey(const Key('lab-prepare')));
      expect(api.operation, op);
      expect(api.prepareCalls, 2);
      expect(api.reserved, 4);
      await tap(
        t,
        find.widgetWithText(
          DropdownButtonFormField<String>,
          'Cenário de teste',
        ),
      );
      await tap(t, find.text('Aceite incerto').last);
      await tap(t, find.byKey(const Key('lab-execute')));
      expect(api.reserved, 1);
      expect(api.used, 0);
      expect(find.byKey(const Key('lab-recover')), findsNothing);
      await b.cap(t, '820-06-incerto');
    },
  );
  testWidgets('late image cannot overwrite newly selected piece', (t) async {
    final f = DelayedLabFake()
      ..operation = List.filled(32, 'a').join()
      ..status = 'completed';
    final j = LabJob.from(f.job);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CreativeResultGallery(
            api: f,
            session: b.session,
            brand: 'aurora',
            job: j,
            onBack: () {},
          ),
        ),
      ),
    );
    await t.pump();
    await t.tap(find.byKey(const ValueKey('result-piece-2')));
    await t.pump();
    expect(find.text('Recibo ${j.outputs[1].receipt}'), findsOneWidget);
    f.gate.complete(
      LabResult.from(f.resultMap(j, j.outputs.first), j, j.outputs.first),
    );
    await t.pump();
    expect(find.text('Recibo ${j.outputs[1].receipt}'), findsOneWidget);
    expect(find.text('Recibo ${j.outputs.first.receipt}'), findsNothing);
  });
  test(
    'result parser rejects incorrect receipt, altered bytes and dimensions',
    () {
      final f = LabFake()
        ..operation = List.filled(32, 'a').join()
        ..status = 'completed';
      final j = LabJob.from(f.job), o = j.outputs.first, r = f.resultMap(j, o);
      expect(LabResult.from(r, j, o).bytes, isNotEmpty);
      for (final mutation in [
        {'receipt': 'qa-other'},
        {'sha256': List.filled(64, 'b').join()},
        {'width': 540},
        {'charged_credits': 1},
        {'source': 'atlas'},
      ]) {
        expect(
          () => LabResult.from({...r, ...mutation}, j, o),
          throwsA(isA<ApiFailure>()),
        );
      }
    },
  );
  test(
    'rejects non-synthetic or altered quote and prevents foreign brand',
    () async {
      expect(
        () => LabBalance.from({...makeBalance(0, 0), 'charged_credits': 1}),
        throwsA(isA<ApiFailure>()),
      );
      final backend = HttpCreativeBackend(
        origin: 'https://qa.example.invalid',
        client: MockClient(
          (req) async => http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'other',
              'mode': 'synthetic',
              'charged_credits': 0,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
      );
      await expectLater(
        backend.labList(b.session, 'aurora'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
}
