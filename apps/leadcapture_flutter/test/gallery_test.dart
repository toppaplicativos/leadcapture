import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/gallery/api.dart';
import 'package:leadcapture_flutter/src/gallery/controller.dart';
import 'package:leadcapture_flutter/src/gallery/page.dart';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});
const aid = 'private:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a88sAAAAASUVORK5CYII=',
);

class Marker implements GalleryMarker {
  final values = <String, String>{};
  bool fail = false;
  @override
  Future<String?> read(String u, String b) async => values['$u:$b'];
  @override
  Future<void> write(String u, String b, String op) async {
    if (fail) throw Exception('storage');
    values['$u:$b'] = op;
  }

  @override
  Future<void> clear(String u, String b) async {
    values.remove('$u:$b');
  }
}

class Picker implements GalleryPicker {
  @override
  Future<GalleryPicked?> choose() async => GalleryPicked('arte-qa.png', png);
}

class Fixture implements GalleryBackend {
  String? name;
  List<String> tags = [];
  String folder = 'uploads';
  int writes = 0, revision = 0;
  bool lost = false, archived = false;
  final receipts = <String, GalleryReceipt>{};
  final calls = <String>[];
  JsonMap private() => {
    'id': aid,
    'name': name,
    'folder': folder,
    'tags': tags,
    'kind': 'image',
    'source': 'private',
    'size': 80,
    'created_at': '2026-12-29T10:00:00Z',
    'preview': true,
    'editable': true,
    'archived': archived,
    'revision': revision,
    'width': 1,
    'height': 1,
  };
  JsonMap legacy() => {
    'id': 'media:old',
    'name': 'Foto de referência QA',
    'folder': 'uploads',
    'tags': ['referência'],
    'kind': 'image',
    'source': 'media',
    'size': 80,
    'created_at': '2026-12-28T10:00:00Z',
    'preview': true,
    'editable': false,
    'archived': false,
    'revision': null,
    'width': null,
    'height': null,
  };
  @override
  Future<GalleryList> list(Session s, String b, JsonMap filter) async {
    calls.add('list:$b');
    final all = <JsonMap>[
      if (b == 'brand-a') legacy(),
      if (b == 'brand-a' && name != null) private(),
    ];
    final view = all
        .where(
          (i) =>
              i['archived'] == filter['archived'] &&
              (filter['folder'] == 'all' || i['folder'] == filter['folder']) &&
              (filter['source'] == 'all' || i['source'] == filter['source']) &&
              (filter['kind'] == 'all' || i['kind'] == filter['kind']) &&
              (filter['tag'] == '' ||
                  (i['tags'] as List).contains(filter['tag'])) &&
              (filter['search'] == '' ||
                  str(i['name']).toLowerCase().contains(
                    str(filter['search']).toLowerCase(),
                  )),
        )
        .toList();
    return GalleryList({
      'items': view,
      'folders': [
        {
          'slug': 'all',
          'name': 'Todos',
          'private_destination': false,
          'count': all.length,
        },
        {
          'slug': 'uploads',
          'name': 'Uploads',
          'private_destination': true,
          'count': all.length,
        },
        {
          'slug': 'campanhas',
          'name': 'Campanhas',
          'private_destination': true,
          'count': 0,
        },
      ],
      'tags': ['referência', 'editorial'],
      'source_states': {for (final s in gallerySources.keys) s: 'available'},
      'more': false,
      'matched': view.length,
      'limited': false,
      'mutation_enabled': true,
      'private_only_upload': true,
    });
  }

  @override
  Future<Uint8List> preview(
    Session s,
    String b,
    GalleryItem item, {
    bool full = false,
  }) async {
    calls.add('preview:$b:${item.id}');
    return png;
  }

  @override
  Future<GalleryReceipt> write(
    Session s,
    String b,
    String action,
    JsonMap data,
  ) async {
    writes++;
    expect(b, 'brand-a');
    expect(data['confirm'], true);
    if (action == 'upload') {
      expect(data['base64'], base64Encode(png));
    } else {
      expect(data['id'], aid);
      expect(data['revision'], revision);
      archived = data['archived'] == true;
    }
    name = data['name'] as String;
    folder = data['folder'] as String;
    tags = (data['tags'] as List).cast<String>();
    revision++;
    final op = str(data['operation_id']),
        result = GalleryReceipt({
          'operation_id': op,
          'outcome': 'committed',
          'item_id': aid,
          'revision': revision,
        });
    receipts[op] = result;
    if (lost) {
      lost = false;
      throw const ApiFailure('Rede interrompida');
    }
    return result;
  }

  @override
  Future<GalleryReceipt> receipt(
    Session s,
    String b,
    String op, {
    required bool retire,
  }) async =>
      receipts[op] ??
      GalleryReceipt({
        'operation_id': op,
        'outcome': retire ? 'retired' : 'unconfirmed',
        'item_id': null,
        'revision': null,
      });
}

Future<void> tap(WidgetTester t, String text) async {
  final x = find.text(text).last;
  await t.ensureVisible(x);
  await t.tap(x);
  await t.pumpAndSettle();
}

void main() {
  test(
    'lost ACK persisted scoped marker, reload checks without duplicate upload',
    () async {
      final api = Fixture()..lost = true,
          ws = FakeWorkspace(),
          marker = Marker(),
          c = GalleryController(session, ws, api, marker);
      await c.initialize();
      expect(c.writable, true);
      expect(
        await c.upload(GalleryPicked('arte.png', png), 'Arte QA', 'uploads', [
          'editorial',
        ]),
        false,
      );
      expect(c.pending, isNotNull);
      expect(api.writes, 1);
      expect(galleryOp(marker.values['qa:brand-a']), true);
      expect(marker.values['qa:brand-b'], isNull);
      c.dispose();
      final resumed = GalleryController(session, ws, api, marker);
      await resumed.initialize();
      expect(resumed.writable, false);
      await resumed.check();
      expect(api.writes, 1);
      expect(resumed.pending, isNull);
      expect(resumed.items.any((i) => i.id == aid), true);
      await resumed.initialize(
        const BrandChoice('brand-b', 'Outra organização QA'),
      );
      expect(resumed.items, isEmpty);
      expect(resumed.thumbs, isEmpty);
      resumed.dispose();
    },
  );
  test(
    'marker storage failure prevents write; invalid gallery response cannot expose other source',
    () async {
      final api = Fixture(),
          marker = Marker()..fail = true,
          c = GalleryController(session, FakeWorkspace(), api, marker);
      await c.initialize();
      expect(
        await c.upload(GalleryPicked('a.png', png), 'Arte QA', 'uploads', []),
        false,
      );
      expect(api.writes, 0);
      c.dispose();
      expect(
        () => GalleryItem({...Fixture().legacy(), 'id': 'private:foreign'}),
        throwsA(isA<ApiFailure>()),
      );
      expect(
        () => GalleryItem({...Fixture().legacy(), 'editable': true}),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'gallery filters, private upload and archive/restore ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = Fixture()..lost = true, marker = Marker();
        await t.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: GalleryPage(
              session: session,
              workspace: FakeWorkspace(),
              api: api,
              onLogout: () async {},
              marker: marker,
              picker: Picker(),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Foto de referência QA'), findsOneWidget);
        await tap(t, 'Vídeos');
        expect(find.text('Nenhum arquivo neste filtro'), findsOneWidget);
        await tap(t, 'Tudo');
        final upload = find.text(
          size.width < 650 ? 'Upload' : 'Adicionar imagem',
        );
        await t.tap(upload);
        await t.pumpAndSettle();
        final field = find.widgetWithText(TextField, 'Nome da imagem');
        await t.enterText(field, 'Arte editorial QA');
        await t.pumpAndSettle();
        await tap(t, 'Revisar');
        expect(api.writes, 0);
        await tap(t, 'Confirmar upload');
        expect(api.writes, 1);
        expect(find.text('Operação pendente'), findsOneWidget);
        await tap(t, 'Verificar recibo');
        expect(api.writes, 1);
        expect(find.text('Arte editorial QA'), findsOneWidget);
        await tap(t, 'Arte editorial QA');
        expect(find.text('Organizar imagem'), findsOneWidget);
        await tap(t, 'Organizar imagem');
        await t.enterText(
          find.widgetWithText(TextField, 'Nome da imagem'),
          'Arte revisada QA',
        );
        await t.pumpAndSettle();
        await tap(t, 'Revisar');
        await tap(t, 'Confirmar alteração');
        expect(api.writes, 2);
        await tap(t, 'Arte revisada QA');
        await tap(t, 'Arquivar');
        await tap(t, 'Confirmar');
        expect(api.archived, true);
        expect(find.text('Arte revisada QA'), findsNothing);
        await tap(t, 'Arquivados');
        await tap(t, 'Arte revisada QA');
        await tap(t, 'Restaurar');
        await tap(t, 'Confirmar');
        expect(api.archived, false);
        await tap(t, 'Arquivados');
        expect(find.text('Arte revisada QA'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
}
