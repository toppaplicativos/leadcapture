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
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'package:leadcapture_flutter/src/org_account_management/api.dart';
import 'package:leadcapture_flutter/src/org_account_management/page.dart';

const session = Session('fixture', {'id': 'owner-a', 'name': 'Aurora'});

class FakeWorkspace implements WorkspaceBackend {
  @override
  Future<BrandSet> brands(Session s) async => const BrandSet([
    BrandChoice('brand-a', 'Aurora Studio'),
    BrandChoice('brand-a2', 'Aurora Outlet'),
  ], 'brand-a');
  @override
  Future<WorkspaceAccess> access(Session s, String b) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {},
      );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeMenu implements DesktopMenuStore {
  @override
  Future<String?> read() async => 'icons';
  @override
  Future<void> write(String mode) async {}
}

class FakeOrg implements OrgAccountManagementBackend, OrgClientTypeQaBackend {
  bool qaEnabled = false, loseApply = false;
  int applyCalls = 0, effects = 0;
  JsonMap? appliedResult;
  final saved = <JsonMap>[];
  int calls = 0;
  @override
  Future<JsonMap> snapshot(Session s, String b) async => {
    'brand_id': b,
    'mode': 'private_proposal',
    'execution_enabled': false,
    'active_brand_id': 'brand-a',
    'type_mutation_enabled': qaEnabled,
    'brands': [
      {
        'id': 'brand-a',
        'name': 'Aurora Studio',
        'slug': 'aurora',
        'status': 'active',
        'is_default': true,
        'can_archive': false,
        'revision': 'a' * 64,
        'created_at': '2026-01-10T00:00:00Z',
      },
      {
        'id': 'brand-a2',
        'name': 'Aurora Outlet',
        'slug': 'aurora-outlet',
        'status': 'active',
        'is_default': false,
        'can_archive': true,
        'revision': 'b' * 64,
        'created_at': '2026-05-15T00:00:00Z',
      },
      {
        'id': 'brand-a3',
        'name': 'Operação anterior',
        'slug': 'anterior',
        'status': 'archived',
        'is_default': false,
        'can_archive': false,
        'revision': 'c' * 64,
        'created_at': '2025-01-01T00:00:00Z',
      },
    ],
    'types': {
      'available': true,
      'legacy_unscoped_count': 1,
      'items': [
        {
          'id': 'client-premium',
          'name': 'Premium',
          'color': '#116a48',
          'description': 'Clientes de atendimento consultivo',
          'revision': 'd' * 64,
        },
        {
          'id': 'client-revenda',
          'name': 'Revendedor',
          'color': '#3b82f6',
          'description': 'Compras para revenda',
          'revision': 'e' * 64,
        },
      ],
    },
    'team': {
      'available': true,
      'counts_available': true,
      'permissions': [
        {
          'id': 'permission-1',
          'resource': 'clients',
          'action': 'read',
          'description': 'Consultar clientes',
        },
        {
          'id': 'permission-2',
          'resource': 'inbox',
          'action': 'write',
          'description': 'Responder mensagens',
        },
      ],
      'roles': [
        {
          'id': 'role-admin',
          'name': 'Administrador',
          'slug': 'admin',
          'description': 'Perfil de sistema',
          'is_system': true,
          'is_active': true,
          'permission_ids': ['permission-1', 'permission-2'],
          'active_members': 1,
          'blocked_members': 0,
          'revision': 'f' * 64,
        },
        {
          'id': 'role-atendimento',
          'name': 'Atendimento',
          'slug': 'atendimento',
          'description': 'Equipe comercial',
          'is_system': false,
          'is_active': true,
          'permission_ids': ['permission-1'],
          'active_members': 2,
          'blocked_members': 1,
          'revision': '0' * 64,
        },
      ],
    },
    'plan': {'limit': 5, 'used': 3, 'multi_brand': true},
    'proposals': [...saved],
    'proposals_truncated': false,
  };
  @override
  Future<JsonMap> save(Session s, String b, JsonMap proposal) async {
    calls++;
    final p = {
      ...proposal,
      'revision': (proposal['revision'] as int) + 1,
      'receipt': 'a' * 32,
      'scope_brand_id': b,
    };
    saved.removeWhere((x) => x['id'] == p['id']);
    saved.add(p);
    return p;
  }

  @override
  Future<JsonMap> applyType(
    Session s,
    String b,
    String id,
    int rev,
    String receipt,
  ) async {
    applyCalls++;
    final p = saved.singleWhere((v) => v['id'] == id);
    expect(p['revision'], rev);
    expect(p['receipt'], receipt);
    if (appliedResult == null) {
      effects++;
      appliedResult = {
        'proposal_id': id,
        'proposal_revision': rev,
        'receipt': 'b' * 32,
        'type_mutation': 'qa_only',
        'result': {
          'id': p['target_id'] ?? 'type-qa',
          ...object(p['document']),
          'revision': '1' * 64,
        },
      };
      saved[saved.indexOf(p)] = {...p, 'applied': appliedResult};
    }
    if (loseApply && applyCalls == 1) {
      throw const ApiFailure('Resposta interrompida.');
    }
    return appliedResult!;
  }
}

final boundary = GlobalKey();
Widget app(FakeOrg api) => RepaintBoundary(
  key: boundary,
  child: MaterialApp(
    theme: leadTheme(),
    debugShowCheckedModeBanner: false,
    home: DesktopMenuHost(
      store: FakeMenu(),
      child: OrgAccountManagementPage(
        session: session,
        workspace: FakeWorkspace(),
        toolPath: '/configuracoes/organizacao',
        onLogout: () async {},
        api: api,
      ),
    ),
  ),
);
Future<void> cap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_ORG_MANAGEMENT_CAPTURE_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    final image =
        await (boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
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
    testWidgets('organization management four tabs responsive ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeOrg();
      await t.pumpWidget(app(api));
      await t.pumpAndSettle();
      expect(find.text('Gestão da organização'), findsOneWidget);
      expect(find.text('Planejar arquivo'), findsOneWidget);
      await cap(t, 'org-management-marcas-${size.width.toInt()}');
      await tap(t, find.text('Planejar nova marca'));
      await t.enterText(find.byType(TextFormField).first, 'Nova Operação');
      await t.pumpAndSettle();
      expect(find.textContaining('nova-operacao'), findsOneWidget);
      await cap(t, 'org-management-brand-create-${size.width.toInt()}');
      await tap(t, find.byKey(const Key('org-management-save')));
      await tap(t, find.text('Confirmar proposta'));
      expect(api.calls, 1);
      expect(api.saved.single['kind'], 'brand_create');
      expect(
        find.text('Proposta privada salva. Nenhuma alteração aplicada.'),
        findsOneWidget,
      );
      for (final tab in ['Tipos de cliente', 'Equipe', 'Propostas']) {
        await tap(t, find.text(tab).first);
        await cap(
          t,
          'org-management-${tab.replaceAll(' ', '-').toLowerCase()}-${size.width.toInt()}',
        );
        expect(t.takeException(), isNull);
      }
      expect(api.calls, 1);
      expect(find.text('Nova marca'), findsOneWidget);
      expect(find.text('Nova Operação'), findsOneWidget);
    });
  }
  testWidgets(
    'protected archive and role proposal only, permission list not grant',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeOrg();
      await t.pumpWidget(app(api));
      await t.pumpAndSettle();
      expect(find.text('Planejar arquivo'), findsOneWidget);
      await tap(t, find.text('Planejar arquivo'));
      await t.enterText(
        find.byType(TextFormField).first,
        'Preparar encerramento após auditoria',
      );
      await t.pumpAndSettle();
      await tap(t, find.byKey(const Key('org-management-save')));
      await tap(t, find.text('Confirmar proposta'));
      expect(api.saved.single['target_id'], 'brand-a2');
      expect(api.saved.single['kind'], 'brand_archive');
      await tap(t, find.text('Equipe').first);
      expect(find.text('Perfil do sistema protegido.'), findsOneWidget);
      await tap(t, find.text('Planejar revisão'));
      await tap(
        t,
        find.widgetWithText(CheckboxListTile, 'Responder mensagens · Editar'),
      );
      await tap(t, find.byKey(const Key('org-management-save')));
      await tap(t, find.text('Confirmar proposta'));
      expect(api.calls, 2);
      expect(api.saved.last['kind'], 'role_edit');
      expect(
        object(api.saved.last['document'])['permission_ids'],
        containsAll(['permission-1', 'permission-2']),
      );
    },
  );
  testWidgets(
    'QA type application recovers the exact receipt without a second effect',
    (t) async {
      t.view.physicalSize = const Size(820, 1180);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeOrg()
        ..qaEnabled = true
        ..loseApply = true;
      await t.pumpWidget(app(api));
      await t.pumpAndSettle();
      await tap(t, find.text('Tipos de cliente').first);
      await tap(t, find.text('Planejar novo tipo'));
      await t.enterText(find.byType(TextFormField).first, 'Cliente QA');
      await t.pumpAndSettle();
      await tap(t, find.byKey(const Key('org-management-save')));
      await tap(t, find.text('Confirmar proposta'));
      await tap(t, find.byKey(const Key('org-management-apply-type')));
      await tap(t, find.text('Confirmar aplicação QA'));
      expect(api.effects, 1);
      expect(find.text('Recuperar aplicação QA'), findsOneWidget);
      await tap(t, find.byKey(const Key('org-management-apply-type')));
      expect(api.applyCalls, 2);
      expect(api.effects, 1);
      expect(find.textContaining('Tipo aplicado no QA.'), findsOneWidget);
      await cap(t, 'org-management-type-applied-820');
      await tap(t, find.text('Tipos de cliente').first);
      expect(find.text('Cliente QA'), findsOneWidget);
    },
  );
  test(
    'HTTP refuses foreign response and mismatched draft receipt, slug indicative',
    () async {
      expect(proposedSlug('Nova Operação Ágil'), 'nova-operacao-agil');
      final api = HttpOrgAccountManagementBackend(
        origin: 'https://fixture.invalid',
        client: MockClient((r) async {
          expect(r.url.path, '/api/org-account-management-native');
          expect(r.method, 'GET');
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'other',
              'mode': 'private_proposal',
              'execution_enabled': false,
            }),
            200,
          );
        }),
      );
      await expectLater(
        api.snapshot(session, 'brand-a'),
        throwsA(isA<ApiFailure>()),
      );
      final altered = HttpOrgAccountManagementBackend(
        origin: 'https://fixture.invalid',
        client: MockClient((r) async {
          final raw = object(jsonDecode(r.body));
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'brand-a',
              'mode': 'private_proposal',
              'execution_enabled': false,
              'proposal': {
                ...raw,
                'revision': 1,
                'receipt': 'a' * 32,
                'document': {'name': 'altered'},
              },
            }),
            200,
          );
        }),
      );
      await expectLater(
        altered.save(session, 'brand-a', {
          'id': 'p',
          'kind': 'brand_create',
          'target_id': null,
          'base_revision': null,
          'revision': 0,
          'document': {'name': 'original'},
        }),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
}
