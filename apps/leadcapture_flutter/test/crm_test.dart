import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/crm/api.dart';
import 'package:leadcapture_flutter/src/crm/controller.dart';
import 'package:leadcapture_flutter/src/crm/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'workspace_fixture.dart';
import 'entry_test.dart' show FakeBackend, MemoryStore;
import 'package:leadcapture_flutter/main.dart';

const session = Session('fixture-token', {'id': 'qa'});

class CrmWorkspace extends FakeWorkspace {
  bool blocked = false;
  bool chatEnabled = false;
  bool readOnly = false;
  @override
  Future<WorkspaceAccess> access(Session s, String id) async => WorkspaceAccess(
    brandActive: true,
    maintenance: false,
    agentEnabled: chatEnabled,
    crmWrite: !readOnly,
    modules: {
      'prospect_radar': !blocked,
      'whatsapp': true,
      if (readOnly) 'lead_import': true,
    },
  );
}

class FakeCrm implements CrmBackend {
  final List<String> calls = [];
  final data = <String, JsonMap>{
    '1': {
      'id': '1',
      'name': 'Café Aurora',
      'category': 'restaurant',
      'city': 'Fortaleza',
      'status': 'new',
      'phone': '(85) 0000-0001',
      'email': 'cafe@example.invalid',
      'notes': 'Exemplo de homologação',
      'tags': ['prioridade'],
      'google_rating': 4.8,
    },
    '2': {
      'id': '2',
      'name': 'Ateliê Brisa',
      'category': 'tattoo_shop',
      'city': 'Fortaleza',
      'status': 'negotiating',
    },
  };
  bool failWrite = false;
  Completer<LeadResult>? delay;
  @override
  Future<LeadResult> list(Session s, String b, LeadQuery q) async {
    calls.add('list:$b:${q.search}:${q.page}');
    if (q.search == 'atrasado' && delay != null) return delay!.future;
    if (b == 'brand-b') {
      return LeadResult(
        [
          Lead({'id': 'b', 'name': 'Outra marca'}),
        ],
        1,
        q.page,
      );
    }
    final list = data.values
        .where(
          (v) =>
              str(v['name']).toLowerCase().contains(q.search.toLowerCase()) &&
              (q.filters['status']?.contains(v['status']) ?? true),
        )
        .map(Lead.new)
        .toList();
    return LeadResult(list, list.length, q.page);
  }

  @override
  Future<LeadFacets> facets(Session s, String b) async => const LeadFacets({
    'total': 2,
    'statuses': [
      {'value': 'new', 'count': 1},
      {'value': 'negotiating', 'count': 1},
    ],
    'cities': [
      {'value': 'Fortaleza', 'count': 2},
    ],
    'tags': ['prioridade'],
  });
  @override
  Future<JsonMap> stats(Session s, String b) async => {'with_whatsapp': 1};
  @override
  Future<Lead> detail(Session s, String b, String id) async {
    calls.add('detail:$b:$id');
    return Lead(data[id]!);
  }

  @override
  Future<Lead> save(Session s, String b, String id, JsonMap patch) async {
    calls.add('save:$id');
    if (failWrite) throw const ApiFailure('Rede instável');
    data[id]!.addAll(patch);
    return Lead(data[id]!);
  }

  @override
  Future<void> remove(Session s, String b, String id) async {
    calls.add('delete:$id');
    data.remove(id);
  }

  @override
  Future<bool> validateWhatsApp(Session s, String b, String id) async {
    calls.add('validate:$id');
    data[id]!.addAll({
      'has_whatsapp': true,
      'whatsapp_checked_at': '2026-12-28',
    });
    return true;
  }

  @override
  Future<JsonMap> validateSelected(
    Session s,
    String b,
    List<String> ids,
  ) async {
    calls.add('validate-batch:${ids.join(',')}');
    return {
      'processed': 1,
      'valid': 1,
      'invalid': 0,
      'errors': 0,
      'skipped_no_phone': 0,
      'skipped_already_validated': ids.length - 1,
    };
  }

  @override
  Future<int> bulk(
    Session s,
    String b,
    List<String> ids, {
    JsonMap? patch,
  }) async {
    calls.add('bulk:${ids.join(',')}');
    for (final id in ids) {
      if (patch == null) {
        data.remove(id);
      } else {
        data[id]?.addAll(patch);
      }
    }
    return ids.length;
  }
}

void main() {
  test(
    'recovery CRM sends private terms only in POST body, legacy query unchanged',
    () async {
      const marker = 'synthetic-private-search@example.invalid';
      const q = LeadQuery(
        search: marker,
        page: 2,
        filters: {
          'tags': {'qa-only'},
          'status': {'converted'},
        },
        rating: 4.5,
        whatsapp: true,
      );
      final calls = <String>[];
      final api = HttpCrmBackend(
        origin: 'https://qa.invalid',
        client: MockClient((r) async {
          expect(r.followRedirects, false);
          expect(r.headers['Authorization'], 'Bearer fixture-token');
          expect(r.headers['x-brand-id'], 'brand-a');
          calls.add(r.method);
          if (r.method == 'POST') {
            expect(r.url.path, '/api/customers/search');
            expect(r.url.query, isEmpty);
            expect(r.url.toString(), isNot(contains(marker)));
            expect(jsonDecode(r.body), q.parameters);
          } else {
            expect(r.url.path, '/api/customers');
            expect(r.url.queryParameters, q.parameters);
            expect(r.body, isEmpty);
          }
          return http.Response(
            '{"success":true,"customers":[{"id":"qa","brand_id":"brand-a"}],"total":51,"page":2}',
            200,
          );
        }),
      );
      final recovery = Session(session.token, {
        'id': 'qa',
        'recovery_session': true,
      });
      final protected = await api.list(recovery, 'brand-a', q);
      final legacy = await api.list(session, 'brand-a', q);
      expect(protected.total, legacy.total);
      expect(protected.items.single.id, legacy.items.single.id);
      expect(protected.page, 2);
      expect(calls, ['POST', 'GET']);
    },
  );

  for (final online in [true, false]) {
    testWidgets(
      'CRM recovery logout is local and remote when available: $online',
      (t) async {
        t.view.physicalSize = const Size(390, 844);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        t.binding.platformDispatcher.defaultRouteNameTestValue = '/leads';
        addTearDown(
          t.binding.platformDispatcher.clearDefaultRouteNameTestValue,
        );
        final token = List.filled(64, 'a').join();
        final store = MemoryStore()..value = token;
        final calls = <String>[];
        final api = HttpLeadBackend(
          origin: 'https://qa.invalid',
          client: MockClient((r) async {
            calls.add(r.url.path);
            expect(r.headers['Authorization'], 'Bearer $token');
            expect(r.followRedirects, false);
            if (r.url.path == '/api/auth/logout') {
              expect(r.method, 'POST');
              expect(r.body, isEmpty);
              expect(r.headers['x-brand-id'], isNull);
              return http.Response(
                online
                    ? '{"success":true,"revoked":true}'
                    : '{"success":false}',
                online ? 200 : 503,
              );
            }
            expect(r.url.path, '/api/auth/me');
            return http.Response(
              '{"success":true,"user":{"id":"qa","recovery_session":true}}',
              200,
            );
          }),
        );
        final crm = FakeCrm();
        await t.pumpWidget(
          LeadCaptureApp(
            backend: api,
            store: store,
            workspace: CrmWorkspace()..readOnly = true,
            crm: crm,
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Somente consulta'), findsOneWidget);
        await t.tap(find.byTooltip('Sair da sessão'));
        await t.pumpAndSettle();
        expect(store.value, isNull);
        expect(find.text('Entrar no painel'), findsOneWidget);
        expect(calls.where((path) => path == '/api/auth/logout'), hasLength(1));
        expect(
          find.textContaining('Encerramento no servidor não confirmado'),
          online ? findsNothing : findsOneWidget,
        );
        expect(
          crm.calls.where(
            (c) => c.startsWith('save') || c.startsWith('remove'),
          ),
          isEmpty,
        );
        expect(t.takeException(), isNull);
      },
    );
  }

  test('query exact names, statuses, tags and legacy normalizations', () {
    final q = LeadQuery(
      search: '  Café ',
      page: 2,
      filters: {
        'status': {'new', 'replied'},
        'tags': {'prioridade'},
        'unexpected': {'x'},
      },
      rating: 4.5,
      whatsapp: false,
    );
    expect(q.parameters, {
      'page': '2',
      'limit': '50',
      'search': 'Café',
      'status': 'new,replied',
      'tags': 'prioridade',
      'minRating': '4.5',
      'hasWhatsapp': 'false',
    });
    expect(leadTags('"{\\"primeiro\\",\\"segundo\\"}"'), [
      'primeiro',
      'segundo',
    ]);
    expect(leadTags(['a', 'a', '{b,c}']), ['a', 'b', 'c']);
    expect(Lead({'id': 4, 'has_whatsapp': true}).whatsApp, isNull);
    expect(
      Lead({
        'id': 4,
        'has_whatsapp': false,
        'whatsapp_checked_at': 'x',
      }).whatsApp,
      isFalse,
    );
  });
  test(
    'HTTP list, detail, update, bulk and delete honor contract + tenant',
    () async {
      final calls = <String>[];
      final api = HttpCrmBackend(
        client: MockClient((r) async {
          expect(r.headers['Authorization'], 'Bearer fixture-token');
          expect(r.headers['x-brand-id'], 'brand-a');
          expect(r.followRedirects, isFalse);
          calls.add('${r.method} ${r.url.path}');
          if (r.url.path == '/api/customers' && r.method == 'GET') {
            expect(r.url.queryParameters['status'], 'new');
            return http.Response(
              jsonEncode({
                'success': true,
                'customers': [
                  {'id': 1, 'brand_id': 'brand-a', 'name': 'Café'},
                ],
                'total': 1,
                'page': 1,
              }),
              200,
            );
          }
          if (r.url.path.endsWith('bulk-update')) {
            expect(r.method, 'PATCH');
            expect(jsonDecode(r.body), {
              'ids': ['1'],
              'patch': {'status': 'contacted'},
            });
            return http.Response('{"success":true,"affected":1}', 200);
          }
          if (r.method == 'DELETE') {
            return http.Response(
              '{"success":true,"message":"Customer deleted"}',
              200,
            );
          }
          if (r.method == 'PUT') expect(jsonDecode(r.body), {'notes': 'QA'});
          return http.Response(
            '{"success":true,"customer":{"id":1,"brand_id":"brand-a","name":"Café","notes":"QA"}}',
            200,
          );
        }),
      );
      final list = await api.list(
        session,
        'brand-a',
        const LeadQuery(
          filters: {
            'status': {'new'},
          },
        ),
      );
      expect(list.items.single.id, '1');
      expect((await api.detail(session, 'brand-a', '1')).name, 'Café');
      expect(
        (await api.save(session, 'brand-a', '1', {
          'notes': 'QA',
        })).data['notes'],
        'QA',
      );
      expect(
        await api.bulk(
          session,
          'brand-a',
          ['1'],
          patch: {'status': 'contacted'},
        ),
        1,
      );
      await api.remove(session, 'brand-a', '1');
      expect(calls, [
        'GET /api/customers',
        'GET /api/customers/1',
        'PUT /api/customers/1',
        'PATCH /api/customers/bulk-update',
        'DELETE /api/customers/1',
      ]);
    },
  );
  test('reject mixed tenant and malformed list; no redirect', () async {
    final mixed = HttpCrmBackend(
      client: MockClient(
        (r) async => http.Response(
          '{"success":true,"customers":[{"id":"1","brand_id":"brand-b"}],"total":1,"page":1}',
          200,
        ),
      ),
    );
    await expectLater(
      mixed.list(session, 'brand-a', const LeadQuery()),
      throwsA(isA<ApiFailure>()),
    );
    final malformed = HttpCrmBackend(
      client: MockClient((r) async => http.Response('{"success":true}', 200)),
    );
    await expectLater(
      malformed.list(session, 'brand-a', const LeadQuery()),
      throwsA(isA<ApiFailure>()),
    );
    final redirect = HttpCrmBackend(
      client: MockClient(
        (r) async => http.Response(
          '',
          302,
          headers: {'location': 'https://other.invalid'},
        ),
      ),
    );
    await expectLater(
      redirect.detail(session, 'brand-a', '1'),
      throwsA(isA<ApiFailure>()),
    );
  });
  test(
    'WhatsApp validation uses existing API and requires explicit id selection',
    () async {
      final api = HttpCrmBackend(
        client: MockClient((r) async {
          expect(r.method, 'POST');
          expect(r.headers['x-brand-id'], 'brand-a');
          if (r.url.path.endsWith('validate-whatsapp-batch')) {
            expect(jsonDecode(r.body), {
              'leadIds': ['1', '2'],
              'limit': 2,
              'onlyUnvalidated': true,
            });
            return http.Response(
              '{"success":true,"brand_id":"brand-a","summary":{"processed":1,"valid":1,"invalid":0,"errors":0,"skipped_no_phone":0,"skipped_already_validated":1}}',
              200,
            );
          }
          expect(r.url.path, '/api/leads/1/validate-whatsapp');
          return http.Response(
            '{"success":true,"lead":{"id":1},"validation":{"has_whatsapp":true,"checked_at":"2026-12-28"}}',
            200,
          );
        }),
      );
      expect(await api.validateWhatsApp(session, 'brand-a', '1'), isTrue);
      expect(
        (await api.validateSelected(session, 'brand-a', [
          '1',
          '2',
        ]))['skipped_already_validated'],
        1,
      );
      await expectLater(
        api.validateSelected(session, 'brand-a', []),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  test(
    'validation updates only on explicit action and reports batch result',
    () async {
      final api = FakeCrm(), c = CrmController(session, CrmWorkspace(), api);
      await c.initialize();
      await c.open('1');
      expect(api.calls.where((x) => x.startsWith('validate')), isEmpty);
      expect(await c.validateWhatsApp(), isTrue);
      expect(c.detail!.whatsApp, isTrue);
      c.closeDetail();
      c.togglePage();
      expect(await c.validateSelected(), isTrue);
      expect(c.notice, contains('1 com WhatsApp'));
      expect(c.selected, isEmpty);
      c.dispose();
    },
  );
  test(
    'scope and out-of-order query responses; selection is cleared on brand change',
    () async {
      final api = FakeCrm(),
          w = CrmWorkspace(),
          c = CrmController(session, w, api);
      await c.initialize();
      expect(c.allowed, isTrue);
      expect(w.calls.where((v) => v.startsWith('active:')), isEmpty);
      c.toggle('1');
      api.delay = Completer<LeadResult>();
      final pending = c.load(const LeadQuery(search: 'atrasado'));
      await c.load(const LeadQuery(search: 'brisa'));
      expect(c.result!.items.single.name, 'Ateliê Brisa');
      api.delay!.complete(
        LeadResult(
          [
            Lead({'id': 'stale', 'name': 'Desatualizado'}),
          ],
          1,
          1,
        ),
      );
      await pending;
      expect(c.result!.items.single.id, '2');
      await c.initialize(c.brands.last);
      expect(c.selected, isEmpty);
      expect(c.result!.items.single.name, 'Outra marca');
      expect(c.detail, isNull);
      c.dispose();
    },
  );
  test(
    'explicit CRM write capability is backward compatible and fails closed when malformed',
    () {
      WorkspaceAccess parse(JsonMap features) => WorkspaceAccess.from({
        'entitlements': {
          'brand': {'active': true},
          'maintenance_mode': false,
          'modules': {'prospect_radar': true},
          'features': features,
        },
      });
      expect(parse({}).crmWrite, isTrue);
      expect(parse({'crm_write': true}).crmWrite, isTrue);
      expect(parse({'crm_write': false}).crmWrite, isFalse);
      expect(parse({'crm_write': 'true'}).crmWrite, isFalse);
      expect(parse({'crm_write': null}).crmWrite, isFalse);
    },
  );
  test('read-only CRM reads and filters but never selects or writes', () async {
    final api = FakeCrm(),
        c = CrmController(session, CrmWorkspace()..readOnly = true, api);
    await c.initialize();
    expect(c.allowed, isTrue);
    expect(c.readOnly, isTrue);
    expect(c.canWrite, isFalse);
    expect(c.canImport, isFalse);
    expect(c.canValidate, isFalse);
    expect(c.result!.total, 2);
    await c.load(const LeadQuery(search: 'Aurora'));
    expect(c.result!.items.single.id, '1');
    await c.open('1');
    expect(c.detail!.name, 'Café Aurora');
    c.toggle('1');
    c.togglePage();
    expect(c.selected, isEmpty);
    expect(await c.save({'notes': 'Blocked'}), isFalse);
    expect(await c.remove(), isFalse);
    expect(await c.validateWhatsApp(), isFalse);
    c.selected.add('1'); // stale selection cannot bypass the capability.
    expect(await c.bulk(patch: {'status': 'converted'}), isFalse);
    expect(await c.bulk(), isFalse);
    expect(await c.validateSelected(), isFalse);
    expect(
      api.calls.every((v) => v.startsWith('list:') || v.startsWith('detail:')),
      isTrue,
    );
    expect(api.data.length, 2);
    c.dispose();
  });
  test('blocked gate makes no CRM request', () async {
    final api = FakeCrm(),
        c = CrmController(session, CrmWorkspace()..blocked = true, api);
    await c.initialize();
    expect(c.allowed, isFalse);
    expect(api.calls, isEmpty);
    c.dispose();
  });
  test(
    'writes refresh confirmed data; ambiguous failure blocks retry',
    () async {
      final api = FakeCrm(), c = CrmController(session, CrmWorkspace(), api);
      await c.initialize();
      await c.open('1');
      expect(await c.save({'notes': 'Alteração QA'}), isTrue);
      expect(c.detail!.data['notes'], 'Alteração QA');
      api.failWrite = true;
      expect(await c.save({'notes': 'Outra alteração'}), isFalse);
      expect(c.uncertain, isTrue);
      expect(c.canWrite, isFalse);
      final writes = api.calls.where((v) => v.startsWith('save:')).length;
      expect(await c.save({'notes': 'Não repetir'}), isFalse);
      expect(api.calls.where((v) => v.startsWith('save:')).length, writes);
      await c.refresh();
      expect(c.canWrite, isTrue);
      c.closeDetail();
      c.togglePage();
      expect(c.selected.length, 2);
      expect(await c.bulk(patch: {'status': 'replied'}), isTrue);
      expect(c.selected, isEmpty);
      expect(c.result!.items.every((l) => l.status == 'replied'), isTrue);
      c.dispose();
    },
  );
  test('revoked active brand stops mutation before request', () async {
    final api = FakeCrm(),
        w = CrmWorkspace(),
        c = CrmController(session, w, api);
    await c.initialize();
    await c.open('1');
    w.brand = 'brand-b';
    expect(await c.save({'notes': 'Não gravar'}), isFalse);
    expect(api.calls.where((x) => x.startsWith('save:')), isEmpty);
    expect(c.result, isNull);
    c.dispose();
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('CRM read-only preview hides mutations across ${size.width}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = FakeCrm();
      await tester.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: CrmPage(
            session: session,
            workspace: CrmWorkspace()..readOnly = true,
            backend: api,
            onLogout: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Somente consulta'), findsOneWidget);
      expect(find.byKey(const Key('open-smart-import')), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      await tester.tap(find.text('Café Aurora'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Ficha do contato · Somente consulta'),
        findsOneWidget,
      );
      expect(find.text('Editar contato'), findsNothing);
      expect(find.text('Remover contato'), findsNothing);
      expect(find.text('Validar WhatsApp'), findsNothing);
      expect(find.text('Mais ações'), findsNothing);
      await tester.tap(find.byTooltip('Fechar ficha'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('crm-search')), 'Brisa');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('Ateliê Brisa'), findsOneWidget);
      expect(find.text('Café Aurora'), findsNothing);
      expect(
        api.calls.every(
          (v) => v.startsWith('list:') || v.startsWith('detail:'),
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
    testWidgets(
      'CRM list, filter, detail, edit and confirm across ${size.width}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final api = FakeCrm();
        await tester.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: CrmPage(
              session: session,
              workspace: CrmWorkspace(),
              backend: api,
              onLogout: () async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Café Aurora'), findsOneWidget);
        expect(find.text('Ateliê Brisa'), findsOneWidget);
        await tester.tap(find.text('Café Aurora'));
        await tester.pumpAndSettle();
        expect(find.text('Ficha do contato'), findsOneWidget);
        await tester.tap(find.text('Editar contato'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const Key('edit-name')),
          80,
          scrollable: find
              .descendant(
                of: find.byType(Dialog),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.enterText(
          find.byKey(const Key('edit-name')),
          'Café Aurora QA',
        );
        await tester.tap(find.text('Salvar'));
        await tester.pumpAndSettle();
        expect(api.data['1']!['name'], 'Café Aurora QA');
        expect(find.text('Ficha do contato'), findsOneWidget);
        await tester.tap(find.byTooltip('Fechar ficha'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('crm-search')), 'Brisa');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(find.text('Ateliê Brisa'), findsOneWidget);
        expect(find.text('Café Aurora QA'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'filters apply server parameters and deletion requires explicit confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = FakeCrm();
      await tester.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: CrmPage(
            session: session,
            workspace: CrmWorkspace(),
            backend: api,
            onLogout: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Filtros'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Status'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Negociando').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar filtros'));
      await tester.pumpAndSettle();
      expect(find.text('Café Aurora'), findsNothing);
      expect(find.text('Ateliê Brisa'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Selecionar Ateliê Brisa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remover'));
      await tester.pumpAndSettle();
      expect(api.calls.where((x) => x.startsWith('bulk:')), isEmpty);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(api.data['2'], isNotNull);
      await tester.tap(find.text('Remover'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remover'));
      await tester.pumpAndSettle();
      expect(api.data['2'], isNull);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('login -> Assistente -> Leads native -> Assistente route', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final w = CrmWorkspace()..chatEnabled = true;
    final api = FakeCrm();
    await tester.pumpWidget(
      LeadCaptureApp(
        backend: FakeBackend(),
        store: MemoryStore()..value = 'fixture-token',
        workspace: w,
        crm: api,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entrar').first);
    await tester.pumpAndSettle();
    expect(find.text('Olá, Organização QA'), findsOneWidget);
    await tester.tap(find.text('Leads').first);
    await tester.pumpAndSettle();
    expect(find.byType(CrmPage), findsOneWidget);
    expect(find.text('Café Aurora'), findsOneWidget);
    expect(w.chatCalls, 0);
    await tester.tap(find.byTooltip('Voltar ao Assistente'));
    await tester.pumpAndSettle();
    expect(find.text('Olá, Organização QA'), findsOneWidget);
  });
}
