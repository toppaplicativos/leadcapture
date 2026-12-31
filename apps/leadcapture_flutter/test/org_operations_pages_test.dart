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
import 'package:leadcapture_flutter/src/org_operations_pages/api.dart';
import 'package:leadcapture_flutter/src/org_operations_pages/page.dart';
import 'package:leadcapture_flutter/src/org_operations_pages/settings_editor.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';

const _session = Session('qa-token', {'id': 'owner-a', 'name': 'Operador QA'});
final revision = 'a' * 64;

class _Workspace implements WorkspaceBackend {
  @override
  Future<BrandSet> brands(Session s) async => const BrandSet([
    BrandChoice('brand-a', 'Aurora Studio • QA'),
    BrandChoice('brand-b', 'Brisa Demo • QA'),
  ], 'brand-a');
  @override
  Future<void> activateBrand(Session s, String brand) async {}
  @override
  Future<WorkspaceAccess> access(Session s, String b) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {'catalog': true},
      );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Menu implements DesktopMenuStore {
  @override
  Future<String?> read() async => 'icons';
  @override
  Future<void> write(String mode) async {}
}

class _Api implements OrgOperationsBackend, OrgOperationsSettingsBackend {
  bool blocked = false, allowWrites = false, lose = false;
  int changes = 0, saves = 0, quotes = 0;
  final List<String> operations = [];
  List<JsonMap> get items => [
    {
      'id': 'staff-a',
      'name': 'Mariana QA',
      'email': 'mariana@exemplo.invalid',
      'role_name': 'Financeiro',
      'blocked': blocked,
      'manageable': true,
      'revision': revision,
      'updated_at': '2026-12-31T05:00:00Z',
    },
    {
      'id': 'staff-b',
      'name': 'Carlos QA',
      'email': 'carlos@exemplo.invalid',
      'role_name': 'Gestor',
      'blocked': false,
      'manageable': true,
      'revision': revision,
      'updated_at': '2026-12-30T10:00:00Z',
    },
    {
      'id': 'owner',
      'name': 'Proprietário QA',
      'email': 'owner@exemplo.invalid',
      'role_name': 'Administrador',
      'blocked': false,
      'manageable': false,
      'revision': revision,
      'updated_at': '2026-12-01T05:00:00Z',
    },
  ];
  final cfg = <String, dynamic>{
    'enabled': true,
    'operation_name': 'Aurora Express QA',
    'logistics_manager_name': 'Mariana QA',
    'contact_phone': '00 00000-0000',
    'default_origin_address': 'Rua de exemplo, 10',
    'prep_time_minutes': 25,
    'max_radius_km': 12,
    'distribution_mode': 'manual',
    'max_concurrent_per_courier': 3,
    'pricing_model': 'per_km',
    'pricing': {'base_fee': 5, 'per_km': 2, 'free_km': 1, 'free_above': 150},
    'own': true,
    'pickup': true,
    'third_party': false,
    'proof_mode': 'pin',
    'default_sla_minutes': 25,
    'pin_max_attempts': 5,
    'require_signature': false,
    'require_otp': true,
    'show_courier_location_to_customer': true,
    'geo_fraud_mode': 'warn',
    'gps_retention_days': 30,
    'require_shift_checkin': true,
    'require_package_scan': false,
    'geofence_auto_status': true,
    'geofence_pickup_m': 120,
    'geofence_dropoff_m': 80,
    'revision': revision,
  };
  final deliveries = <JsonMap>[
    {
      'id': 'delivery-1',
      'order_id': 'pedido-101',
      'customer_name': 'Cliente QA • 101',
      'status': 'ready_for_dispatch',
      'modality': 'own',
      'distance_km': 3.6,
      'delivery_fee': '12.20',
      'eta_minutes': 34,
      'created_at': '2026-12-31T06:00:00Z',
      'assigned': false,
    },
    {
      'id': 'delivery-2',
      'order_id': 'pedido-102',
      'customer_name': 'Cliente QA • 102',
      'status': 'en_route',
      'modality': 'own',
      'distance_km': 4.4,
      'delivery_fee': '14.00',
      'courier_name': 'Lucas QA',
      'created_at': '2026-12-31T06:10:00Z',
      'assigned': true,
      'is_late': true,
      'sla_deadline_at': '2026-12-31T06:30:00Z',
    },
    {
      'id': 'delivery-3',
      'order_id': 'pedido-103',
      'customer_name': 'Cliente QA • 103',
      'status': 'delivered',
      'modality': 'own',
      'delivery_fee': '10.00',
      'courier_name': 'Julia QA',
      'created_at': '2026-12-31T04:00:00Z',
      'assigned': true,
    },
  ];
  final couriers = <JsonMap>[
    {
      'id': 'courier-1',
      'full_name': 'Julia QA',
      'status': 'approved',
      'cadastro_status': 'approved',
      'ops_status': 'available',
      'active_load': 1,
      'vehicle_type': 'moto',
      'rating_avg': 4.8,
    },
    {
      'id': 'courier-2',
      'full_name': 'Lucas QA',
      'status': 'approved',
      'cadastro_status': 'under_review',
      'ops_status': 'busy',
      'active_load': 2,
      'vehicle_type': 'bike',
      'rating_avg': 4.9,
    },
  ];
  @override
  Future<JsonMap> read(
    Session s,
    String brand,
    String area, {
    String tab = 'overview',
    int page = 1,
    int days = 14,
  }) async {
    if (area != 'mob') {
      return {
        'brand_id': brand,
        'area': area,
        'items': items,
        'summary': {'total': items.length, 'blocked': blocked ? 1 : 0},
        'roles': area == 'administrative'
            ? [
                {
                  'name': 'Financeiro',
                  'description': 'Acompanha lançamentos e aprovações.',
                },
                {
                  'name': 'Gestor administrativo',
                  'description': 'Financeiro e Pessoas.',
                },
              ]
            : [],
        'brand_slug': 'aurora-demo',
        'mutation_enabled': allowWrites,
      };
    }
    final base = <String, dynamic>{'brand_id': brand, 'tab': tab, 'page': page};
    final sum = {
      'active': 12,
      'ready': 5,
      'unassigned': 3,
      'late': 2,
      'delivered': 48,
      'total': 60,
    };
    if (tab == 'overview' || tab == 'dispatch') {
      return {
        ...base,
        'summary': sum,
        'courier_summary': {'approved': 7, 'available': 3, 'pending': 1},
        'settings': cfg,
        'deliveries': tab == 'dispatch' ? [deliveries[0]] : deliveries,
        'couriers': [couriers[0]],
      };
    }
    if (tab == 'settings') {
      return {
        ...base,
        'settings': cfg,
        'settings_mutation_enabled': allowWrites,
      };
    }
    if (tab == 'couriers') return {...base, 'couriers': couriers};
    if (tab == 'deliveries') return {...base, 'deliveries': deliveries};
    if (tab == 'fleet') {
      return {
        ...base,
        'summary': {'total': 3, 'available': 2, 'non_available': 1},
        'vehicles': [
          {
            'id': 'v1',
            'label': 'Moto 01 • QA',
            'type_name': 'Moto',
            'status': 'available',
            'capacity_kg': 20,
            'capacity_m3': .2,
          },
          {
            'id': 'v2',
            'label': 'Bike 02 • QA',
            'type_name': 'Bike',
            'status': 'maintenance',
            'capacity_kg': 10,
            'capacity_m3': .1,
          },
        ],
        'maintenances': [
          {
            'vehicle_name': 'Bike 02 • QA',
            'kind': 'Preventiva',
            'status': 'scheduled',
            'scheduled_at': '2026-12-31T06:00:00Z',
          },
        ],
      };
    }
    if (tab == 'map') {
      return {
        ...base,
        'points': [
          {
            'full_name': 'Julia QA',
            'lat': -3.72,
            'lng': -38.51,
            'recorded_at': '2026-12-31T06:55:00Z',
          },
          {
            'full_name': 'Lucas QA',
            'lat': -3.75,
            'lng': -38.55,
            'recorded_at': '2026-12-31T06:52:00Z',
          },
        ],
        'routes': [
          {
            'id': 'route-001',
            'status': 'active',
            'total_stops': 3,
            'total_distance_km': 8.6,
          },
        ],
      };
    }
    return {
      ...base,
      'summary': {
        'delivered': 48,
        'fees_recorded': 814.90,
        'payouts_recorded': 435.50,
        'payouts_unknown': 4,
      },
      'daily': [
        {
          'day': '2026-12-31',
          'delivered': 14,
          'cancelled': 2,
          'payouts_unknown': 1,
          'fees_recorded': 123.5,
        },
        {
          'day': '2026-12-30',
          'delivered': 34,
          'cancelled': 1,
          'payouts_unknown': 3,
          'fees_recorded': 691.4,
        },
      ],
    };
  }

  @override
  Future<JsonMap> quote(
    Session s,
    String b,
    double distance,
    double total,
  ) async {
    quotes++;
    return {'available': true, 'delivery_fee': 9.0, 'eta_minutes': 33};
  }

  @override
  Future<JsonMap> changeAccess(
    Session s,
    String b,
    String area,
    AccessChange change,
  ) async {
    changes++;
    operations.add(change.operation);
    blocked = change.blocked;
    if (lose) {
      lose = false;
      throw const ApiFailure('Resposta perdida');
    }
    return {'id': change.id, 'blocked': change.blocked};
  }

  @override
  Future<JsonMap> saveSettings(Session s, String b, JsonMap op) async {
    saves++;
    final d = object(op['draft']);
    cfg['operation_name'] = d['operation_name'];
    return cfg;
  }
}

final capture = GlobalKey();
Widget _app(String path, _Api api) => MaterialApp(
  theme: ThemeData(
    useMaterial3: true,
    fontFamily: 'Inter',
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff174b39)),
  ),
  home: DesktopMenuHost(
    store: _Menu(),
    child: RepaintBoundary(
      key: capture,
      child: OrgOperationsPagesPage(
        session: _session,
        workspace: _Workspace(),
        toolPath: path,
        onLogout: () async {},
        backend: api,
      ),
    ),
  ),
);
Future<void> snap(WidgetTester tester, String name) async {
  final dir = Platform.environment['LC_ORG_OPERATIONS_CAPTURE_DIR'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final img =
        await (capture.currentContext!.findRenderObject()
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 1.5);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    img.dispose();
  });
}

Future<void> size(WidgetTester t, double w, double h) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(w, h);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

Future<void> tapVisible(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    final font = FontLoader('MaterialIcons');
    final path = Platform.environment['LC_MATERIAL_ICONS'];
    if (path != null && File(path).existsSync()) {
      font.addFont(
        Future.value(ByteData.sublistView(await File(path).readAsBytes())),
      );
      await font.load();
    }
    final inter = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
    await inter.load();
  });
  for (final spec in [
    (390.0, 844.0, 'mobile'),
    (820.0, 1180.0, 'tablet'),
    (1440.0, 900.0, 'desktop'),
  ]) {
    for (final route in ['/administrativo', '/estoque/acessos', '/entregas']) {
      testWidgets('responsive ${spec.$3} $route', (t) async {
        await size(t, spec.$1, spec.$2);
        await t.pumpWidget(_app(route, _Api()));
        await t.pumpAndSettle();
        expect(
          find.text(
            route == '/administrativo'
                ? 'Acessos administrativos'
                : route == '/estoque/acessos'
                ? 'Gestores de estoque'
                : 'Entregas • Mob',
          ),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
        await snap(t, '${spec.$3}-${route.split('/').last}');
      });
    }
  }
  testWidgets('eight Mob sections navigable and QA screenshots', (t) async {
    await size(t, 1440, 900);
    final api = _Api();
    await t.pumpWidget(_app('/entregas', api));
    await t.pumpAndSettle();
    for (final v in [
      'Despacho',
      'Configuração',
      'Entregadores',
      'Frota',
      'Corridas',
      'Mapa',
      'Financeiro',
    ]) {
      await tapVisible(t, find.widgetWithText(ChoiceChip, v));
      expect(t.takeException(), isNull);
      await snap(t, 'desktop-mob-${v.replaceAll(' ', '_')}');
    }
    expect(find.text('Visão financeira operacional'), findsOneWidget);
  });
  for (final display in [(390.0, 844.0, 'mobile'), (820.0, 1180.0, 'tablet')]) {
    testWidgets('all Mob tabs responsive ${display.$3}', (t) async {
      await size(t, display.$1, display.$2);
      await t.pumpWidget(_app('/entregas', _Api()));
      await t.pumpAndSettle();
      for (final entry in mobTabs.entries.where((e) => e.key != 'overview')) {
        if (display.$3 == 'mobile') {
          if (entry.key == 'dispatch' || entry.key == 'deliveries') {
            await t.tap(
              find.text(entry.key == 'dispatch' ? 'Despacho' : 'Corridas').last,
            );
            await t.pumpAndSettle();
          } else {
            await t.tap(find.text('Mais'));
            await t.pumpAndSettle();
            await t.tap(find.text(entry.value).last);
            await t.pumpAndSettle();
          }
        } else {
          final chip = find.widgetWithText(ChoiceChip, entry.value);
          if (chip.evaluate().isEmpty) {
            final scroll = find
                .byWidgetPredicate(
                  (w) =>
                      w is Scrollable && w.axisDirection == AxisDirection.right,
                )
                .first;
            await t.scrollUntilVisible(chip, 160, scrollable: scroll);
          }
          await tapVisible(t, chip);
        }
        expect(t.takeException(), isNull, reason: '${display.$3} ${entry.key}');
        await snap(t, '${display.$3}-mob-${entry.key}');
      }
    });
  }
  testWidgets('mobile More menu and map with scoped points', (t) async {
    await size(t, 390, 844);
    await t.pumpWidget(_app('/entregas', _Api()));
    await t.pumpAndSettle();
    await t.tap(find.text('Mais'));
    await t.pumpAndSettle();
    await t.tap(find.text('Mapa'));
    await t.pumpAndSettle();
    expect(find.text('Posições recentes'), findsOneWidget);
    expect(t.takeException(), isNull);
    await snap(t, 'mobile-mob-map');
  });
  testWidgets(
    'access confirmation recovers same operation after lost response',
    (t) async {
      await size(t, 820, 1180);
      final api = _Api()
        ..allowWrites = true
        ..lose = true;
      await t.pumpWidget(_app('/administrativo', api));
      await t.pumpAndSettle();
      await tapVisible(t, find.text('Mariana QA'));
      await tapVisible(t, find.text('Bloquear acesso'));
      await t.tap(find.text('Bloquear'));
      await t.pumpAndSettle();
      expect(api.changes, 1);
      expect(find.text('Recuperar operação'), findsOneWidget);
      await tapVisible(t, find.text('Recuperar operação'));
      expect(api.changes, 2);
      expect(api.operations.toSet().length, 1);
      expect(api.blocked, true);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('settings editor explicit confirm and exact draft', (t) async {
    await size(t, 820, 1180);
    final fake = _Api();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobSettingsEditor(
            current: fake.cfg,
            session: _session,
            brand: 'brand-a',
            api: fake,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final name = find.widgetWithText(TextFormField, 'Nome da operação');
    await t.enterText(name, 'Aurora Revisada QA');
    await t.pumpAndSettle();
    await tapVisible(t, find.text('Revisar e aplicar'));
    await t.tap(find.text('Aplicar'));
    await t.pumpAndSettle();
    expect(fake.saves, 1);
    expect(fake.cfg['operation_name'], 'Aurora Revisada QA');
    expect(t.takeException(), isNull);
  });
  test(
    'http adapter rejects foreign brand and paths, confirms exact receipt',
    () async {
      final bad = HttpOrgOperationsBackend(
        origin: 'https://qa.invalid',
        client: MockClient((r) async {
          expect(r.headers['x-brand-id'], 'brand-a');
          expect(r.url.path, '/api/org-operations-native/mob/overview');
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'brand-b',
              'tab': 'overview',
            }),
            200,
          );
        }),
      );
      await expectLater(
        bad.read(_session, 'brand-a', 'mob'),
        throwsA(isA<ApiFailure>()),
      );
      expect(
        () => bad.read(_session, 'brand-a', 'mob', tab: 'unknown'),
        throwsArgumentError,
      );
      final good = HttpOrgOperationsBackend(
        origin: 'https://qa.invalid',
        client: MockClient((r) async {
          final d = object(jsonDecode(r.body));
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'brand-a',
              'result': {
                'area': 'stock',
                'operation_id': d['operation_id'],
                'item': {'id': 'target', 'blocked': true},
              },
            }),
            200,
          );
        }),
      );
      expect(
        (await good.changeAccess(
          _session,
          'brand-a',
          'stock',
          AccessChange('target', revision, true, 'a' * 32),
        ))['blocked'],
        true,
      );
    },
  );
}
