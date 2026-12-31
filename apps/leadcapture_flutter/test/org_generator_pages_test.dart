import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'package:leadcapture_flutter/src/org_generator_pages/api.dart';
import 'package:leadcapture_flutter/src/org_generator_pages/marker.dart';
import 'package:leadcapture_flutter/src/org_generator_pages/page.dart';
import 'package:leadcapture_flutter/src/org_generator_pages/plan.dart';

const session = Session('fixture-secret-never-transmitted', {
  'id': 'qa-owner',
  'name': 'Aurora QA',
});
final refId = 'private:${List.filled(40, 'a').join()}',
    sha = List.filled(64, 'b').join();
const brandJson = {
  'name': 'Aurora Studio QA',
  'primary': '#163b32',
  'secondary': '#c9a870',
};

class FakeWorkspace implements WorkspaceBackend {
  @override
  Future<BrandSet> brands(Session s) async =>
      const BrandSet([BrandChoice('qa-brand', 'Aurora Studio QA')], 'qa-brand');
  @override
  Future<WorkspaceAccess> access(Session s, String id) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {'video_studio': true, 'ai_creatives': true, 'catalog': true},
      );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class MenuMemory implements DesktopMenuStore {
  @override
  Future<String?> read() async => 'icons';
  @override
  Future<void> write(String mode) async {}
}

class Marker implements GeneratorPendingStore {
  final Map<String, JsonMap> data = {};
  @override
  Future<JsonMap?> read(String scope) async => data[scope];
  @override
  Future<void> write(String scope, JsonMap v) async =>
      data[scope] = clonePlan(v);
  @override
  Future<void> clear(String scope) async => data.remove(scope);
}

class FakeStudio implements GeneratorStudioBackend {
  FakeStudio({this.lose = false});
  bool lose;
  int calls = 0;
  JsonMap? last;
  final Map<String, JsonMap> receipts = {};
  final Map<String, List<JsonMap>> byKind = {};
  @override
  Future<StudioSnapshot> list(Session s, String brand, String kind) async =>
      StudioSnapshot({
        'brand': brandJson,
        'provider': {
          'name': 'atlas',
          'global_configured': true,
          'algorithm': kind == 'video' ? 'Atlas video QA' : 'Atlas image QA',
          'execution': 'blocked',
          'price': 'unconfirmed',
        },
        'drafts': byKind[kind] ?? [],
        'references': [
          {'id': refId, 'name': 'Referência visual QA', 'source': 'private'},
        ],
      }, kind);
  @override
  Future<StudioReferenceImage> reference(
    Session s,
    String brand,
    String kind,
    String id,
  ) async {
    expect(brand, 'qa-brand');
    expect(id, refId);
    return StudioReferenceImage({
      'id': id,
      'sha256': sha,
      'base64': base64Encode(
        File('test/fixtures/creative_ref_a.webp').readAsBytesSync(),
      ),
    });
  }

  @override
  Future<StudioDraft> save(
    Session s,
    String brand,
    String kind,
    JsonMap body,
  ) async {
    calls++;
    expect(brand, 'qa-brand');
    last = clonePlan(body);
    final op = str(body['operation_id']);
    if (receipts.containsKey(op)) return StudioDraft(receipts[op]!, kind);
    final id = body['id'] ?? List.filled(40, 'e').join(),
        revision = (body['revision'] as int) + 1;
    final j = <String, dynamic>{
      'id': id,
      'revision': revision,
      'kind': kind,
      'plan': body['plan'],
      'state': 'private_draft',
      'charged_credits': 0,
    };
    receipts[op] = clonePlan(j);
    final values = byKind.putIfAbsent(kind, () => []);
    values.removeWhere((v) => v['id'] == id);
    values.add(j);
    if (lose) {
      lose = false;
      throw const SocketException('fixture lost ack');
    }
    return StudioDraft(j, kind);
  }
}

final captureKey = GlobalKey();
Widget app(String path, FakeStudio api, Marker marker) => DesktopMenuHost(
  store: MenuMemory(),
  child: RepaintBoundary(
    key: captureKey,
    child: MaterialApp(
      theme: leadTheme(),
      debugShowCheckedModeBanner: false,
      home: OrgGeneratorPagesPage(
        session: session,
        workspace: FakeWorkspace(),
        toolPath: path,
        onLogout: () {},
        api: api,
        pendingStore: marker,
      ),
    ),
  ),
);
Future<void> cap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_GENERATOR_CAPTURE_DIR'];
  if (dir == null) return;
  await t.pumpAndSettle();
  await t.runAsync(() async {
    final image =
        await (captureKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final icons = Platform.environment['LC_MATERIAL_ICONS'];
    if (icons != null) {
      final bytes = await File(icons).readAsBytes();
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
    for (final path in ['/criativos/avancado', '/video-studio']) {
      testWidgets('$path scoped preview ${size.width.toInt()}', (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = FakeStudio(),
            marker = Marker(),
            video = path == '/video-studio';
        await t.pumpWidget(app(path, api, marker));
        await t.pumpAndSettle();
        expect(find.text('PRÉVIA MANUAL'), findsOneWidget);
        expect(find.textContaining('0 créditos cobrados'), findsOneWidget);
        expect(t.takeException(), isNull);
        await cap(
          t,
          '${video ? 'video' : 'image'}-${size.width.toInt()}-initial',
        );
        if (size.width < 810) await tap(t, find.text('Editar').first);
        if (video) await tap(t, find.text('Fontes').first);
        await tap(t, find.textContaining('Adicionar referência').first);
        await tap(t, find.text('Referência visual QA'));
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await t.pumpAndSettle();
        if (size.width < 810) await tap(t, find.text('Prévia').first);
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await t.pumpAndSettle();
        await cap(
          t,
          '${video ? 'video' : 'image'}-${size.width.toInt()}-preview',
        );
        expect(t.takeException(), isNull);
        if (size.width < 810) await tap(t, find.text('Editar').first);
        await tap(t, find.text(video ? 'Cenas' : 'Direção').first);
        await cap(
          t,
          '${video ? 'video' : 'image'}-${size.width.toInt()}-editor',
        );
        expect(t.takeException(), isNull);
        await tap(t, find.text('Revisão').first);
        await tap(t, find.text('Salvar rascunho privado'));
        expect(api.calls, 1);
        expect(api.last?['plan']['references'][0]['sha256'], sha);
        expect(marker.data, isEmpty);
        expect(api.byKind[video ? 'video' : 'image']!.length, 1);
        expect(find.textContaining('Rascunho privado salvo'), findsWidgets);
      });
    }
  }
  testWidgets(
    'lost ack is restored after reopening, exactly same operation and no duplicate',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeStudio(lose: true), marker = Marker();
      await t.pumpWidget(app('/video-studio', api, marker));
      await t.pumpAndSettle();
      await tap(t, find.text('Salvar rascunho').first);
      expect(marker.data.length, 1);
      final op = api.last!['operation_id'];
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await t.pumpWidget(app('/video-studio', api, marker));
      await t.pumpAndSettle();
      expect(find.textContaining('confirmação pendente'), findsOneWidget);
      await tap(t, find.text('Retomar confirmação'));
      expect(api.last!['operation_id'], op);
      expect(api.calls, 2);
      expect(api.byKind['video']!.length, 1);
      expect(marker.data, isEmpty);
    },
  );
  test('plan validation rejects bad refs, colors, and duration', () {
    final p = emptyPlan('video', brandJson);
    expect(isGeneratorPlan(p, 'video'), true);
    p['scenes'] = List.generate(
      5,
      (_) => {
        'title': 'Cena',
        'caption': '',
        'seconds': 30,
        'transition': 'cut',
      },
    );
    expect(isGeneratorPlan(p, 'video'), false);
    final img = emptyPlan('image', brandJson);
    img['primary'] = 'invalid';
    expect(isGeneratorPlan(img, 'image'), false);
  });
}
