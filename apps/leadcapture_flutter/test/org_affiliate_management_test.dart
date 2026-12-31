import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/org_affiliate_management/api.dart';
import 'package:leadcapture_flutter/src/org_affiliate_management/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'workspace_fixture.dart';

const session = Session('qa-fixture-local', {'id': 'qa'});
final revision = List.filled(64, 'a').join();
late JsonMap descriptors;

class AffiliateWorkspace extends FakeWorkspace {
  @override
  Future<WorkspaceAccess> access(Session s, String id) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {'affiliates': true},
        plan: 'QA',
      );
}

class MenuMemory implements DesktopMenuStore {
  @override
  Future<String?> read() async => 'icons';
  @override
  Future<void> write(String mode) async {}
}

class MarkerFake implements ManagementMarker {
  String? op;
  @override
  Future<String?> read(String brand) async => op;
  @override
  Future<void> write(String brand, String operation) async {
    op = operation;
  }

  @override
  Future<void> clear(String brand) async {
    op = null;
  }
}

const names = {
  'programs': 'Parceiros Aurora',
  'offers': 'Oferta de boas-vindas',
  'steps': 'Orientação inicial',
  'training': 'Treinamento de produto',
  'products': 'Kit Ritual Aurora',
  'materials': 'Coleção de lançamento',
  'learning': 'Conheça nosso catálogo',
  'messages': 'Modelo de abertura',
  'distribution': 'Cadência de oportunidades',
  'domains': 'Vitrine Aurora',
  'ranking': 'Desafio de metas',
  'push_events': 'Novas oportunidades',
  'push_campaigns': 'Campanha de novidades',
};
Map<String, String> values(String k) {
  final fields = objects(descriptors[k]);
  return {
    for (final f in fields)
      str(f['key']): str(f['initial']).isNotEmpty
          ? str(f['initial'])
          : switch (f['key']) {
              'name' || 'title' || 'label' => names[k]!,
              'description' =>
                'Proposta editorial para a nossa rede, com condições e orientações claras.',
              'program_id' => 'p1',
              'product_id' => 'prod1',
              'domain' => 'qa.example.invalid',
              'body' || 'body_template' =>
                'Conteúdo de demonstração para aprovação interna.',
              'event_key' => 'affiliate.challenge.available',
              'title_template' => 'Novidades da rede',
              _ => f['required'] == true ? 'Conteúdo QA' : '',
            },
  };
}

class ManagementFake implements AffiliateManagementBackend {
  final Map<String, JsonMap> records = {}, receipts = {};
  bool lose = false, enabled = true;
  int saves = 0, canonical = 0;
  JsonMap source(String kind) => {
    'id': 'src_$kind',
    'title': names[kind],
    'status': kind == 'programs' ? 'draft' : 'configured',
    'revision': revision,
    'updated_at': '2026-12-30T12:00:00Z',
    'values': values(kind),
  };
  @override
  Future<ManagementSnapshot> list(
    Session s,
    String b,
    String k,
    int offset,
  ) async => ManagementSnapshot({
    'kind': k,
    'fields': descriptors[k],
    'sources': [source(k)],
    'more': false,
    'drafts': records.values.where((r) => r['kind'] == k).toList(),
    'drafts_more': false,
    'source_available': true,
    'storage_available': true,
    'mutation_enabled': enabled,
    'canonical_enabled': enabled && ['programs', 'materials'].contains(k),
    'refs': {
      'programs': [
        {'id': 'p1', 'name': 'Parceiros Aurora'},
      ],
      'products': [
        {'id': 'prod1', 'name': 'Kit Ritual Aurora'},
      ],
    },
    'statistics': k == 'distribution'
        ? {
            'queue': [
              {'status': 'pending', 'total': 8},
              {'status': 'assigned', 'total': 14},
            ],
          }
        : k == 'ranking'
        ? {
            'ranking': [
              {'period': '2026-12', 'entries': 21, 'sales_count': 14},
            ],
          }
        : {},
    'private_only': true,
    'execution_enabled': false,
  });
  @override
  Future<ManagementReceipt> save(Session s, String b, JsonMap payload) async {
    final op = str(payload['operation_id']);
    if (receipts.containsKey(op)) return ManagementReceipt(receipts[op]!, op);
    saves++;
    final id = str(payload['id'], op), kind = str(payload['kind']);
    final d = {
      'id': id,
      'kind': kind,
      'source_id': payload['source_id'],
      'source_revision': payload['source_revision'],
      'values': payload['values'],
      'revision': (payload['revision'] as int) + 1,
      'status': payload['status'],
      'can_apply_metadata':
          payload['source_id'] != null &&
          ['programs', 'materials'].contains(kind),
      'updated_at': '2026-12-30T12:00:00Z',
    };
    records[id] = d;
    final receipt = {
      'operation_id': op,
      'draft': d,
      'private_only': true,
      'execution_enabled': false,
    };
    receipts[op] = receipt;
    if (lose) {
      lose = false;
      throw const ApiFailure('Resposta interrompida');
    }
    return ManagementReceipt(receipt, op);
  }

  @override
  Future<ManagementReceipt?> receipt(Session s, String b, String op) async =>
      receipts.containsKey(op) ? ManagementReceipt(receipts[op]!, op) : null;
  @override
  Future<ManagementReceipt> retire(Session s, String b, String op) async =>
      ManagementReceipt(
        receipts.putIfAbsent(
          op,
          () => {
            'operation_id': op,
            'retired': true,
            'private_only': true,
            'execution_enabled': false,
          },
        ),
        op,
      );
  @override
  Future<ManagementReceipt> applyMetadata(
    Session s,
    String b,
    JsonMap payload,
  ) async {
    final op = str(payload['operation_id']), id = str(payload['id']);
    canonical++;
    final d = records[id]!;
    d['revision'] = (d['revision'] as int) + 1;
    final receipt = {
      'operation_id': op,
      'draft': d,
      'canonical_applied': true,
      'private_only': false,
      'execution_enabled': false,
    };
    receipts[op] = receipt;
    return ManagementReceipt(receipt, op);
  }
}

final captureKey = GlobalKey();
Widget app(ManagementFake api, MarkerFake marker) => DesktopMenuHost(
  store: MenuMemory(),
  child: RepaintBoundary(
    key: captureKey,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: leadTheme(),
      home: OrgAffiliateManagementPage(
        session: session,
        workspace: AffiliateWorkspace(),
        toolPath: '/afiliados/gestao',
        onLogout: () {},
        api: api,
        marker: marker,
      ),
    ),
  ),
);
Future<void> capture(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_AFFILIATE_ADMIN_CAPTURE_DIR'];
  if (dir == null) return;
  await t.pumpAndSettle();
  await t.runAsync(() async {
    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> tapVisible(WidgetTester t, Finder f) async {
  await Scrollable.ensureVisible(t.element(f), alignment: .5);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    descriptors = object(
      jsonDecode(
        File(
          'test/fixtures/org_affiliate_management_fields.json',
        ).readAsStringSync(),
      ),
    );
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
    testWidgets('all 13 organization management tools at ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = ManagementFake();
      await t.pumpWidget(app(api, MarkerFake()));
      await t.pumpAndSettle();
      for (final group in managementGroups.values) {
        if (group.first != 'programs') {
          await tapVisible(t, find.byKey(ValueKey('group-${group.first}')));
        }
        for (final kind in group) {
          if (kind != group.first) {
            await tapVisible(t, find.byKey(ValueKey('tool-$kind')));
          }
          expect(find.text(names[kind]!), findsOneWidget, reason: kind);
          expect(t.takeException(), isNull, reason: kind);
          await capture(t, 'affiliate-${size.width.toInt()}-$kind');
        }
      }
      await tapVisible(t, find.byKey(const ValueKey('group-programs')));
      await tapVisible(t, find.text('Parceiros Aurora'));
      expect(find.text('Nova proposta'), findsWidgets);
      await capture(t, 'affiliate-${size.width.toInt()}-program-editor');
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'private draft requires confirmation, lost ACK recovered without duplicate, canonical metadata confirmation',
    (t) async {
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = ManagementFake()..lose = true, marker = MarkerFake();
      await t.pumpWidget(app(api, marker));
      await t.pumpAndSettle();
      await tapVisible(t, find.text('Parceiros Aurora'));
      await tapVisible(t, find.byKey(const Key('management-save')));
      expect(api.saves, 0);
      await t.tap(find.text('Salvar rascunho').last);
      await t.pumpAndSettle();
      expect(api.saves, 1);
      expect(marker.op, isNotNull);
      await tapVisible(t, find.text('Recuperar recibo'));
      expect(api.saves, 1);
      expect(marker.op, isNull);
      expect(
        find.text('Recibo confirmado. Rascunho privado salvo.'),
        findsOneWidget,
      );
      await tapVisible(t, find.byKey(const Key('management-apply-metadata')));
      expect(api.canonical, 0);
      await t.tap(find.text('Aplicar metadados').last);
      await t.pumpAndSettle();
      expect(api.canonical, 1);
      expect(
        find.text(
          'Metadados originais atualizados; nenhum programa publicado.',
        ),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'restart recovers durable marker and can retire missing operation',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = ManagementFake(),
          marker = MarkerFake()..op = List.filled(32, 'b').join();
      await t.pumpWidget(app(api, marker));
      await t.pumpAndSettle();
      await tapVisible(t, find.text('Recuperar recibo'));
      await t.tap(find.text('Encerrar operação'));
      await t.pumpAndSettle();
      expect(marker.op, isNull);
      expect(api.saves, 0);
      expect(find.text('Operação encerrada sem alteração.'), findsOneWidget);
    },
  );
  test('HTTP exact brand and no redirects including receipt', () async {
    final backend = HttpAffiliateManagementBackend(
      origin: 'https://qa.example.invalid',
      client: MockClient((r) async {
        expect(r.headers['x-brand-id'], 'brand-a');
        expect(r.followRedirects, false);
        return http.Response(
          jsonEncode({
            'success': true,
            'brand_id': 'other',
            'found': false,
            'storage_available': true,
          }),
          200,
        );
      }),
    );
    await expectLater(
      backend.receipt(session, 'brand-a', List.filled(32, 'a').join()),
      throwsA(isA<ApiFailure>()),
    );
  });
}
